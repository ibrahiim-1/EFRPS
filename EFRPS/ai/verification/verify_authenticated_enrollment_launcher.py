"""Offline boundaries for the real-Auth enrollment launcher.

SDK token verification is mocked; storage is in memory; HTTP uses an in-memory
socket. No real key, Google request, listening port, or emulator is used.
"""

from __future__ import annotations

import io
import json
import os
import socket
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

import firebase_admin
from google.auth.credentials import Credentials

from ai.runtime.records.fcm_enrollment_challenge_delivery import FcmEnrollmentChallengeDelivery
from ai.runtime.records.caretaker_emergency_alert_push import (
    deactivate_android_device_registration, upsert_android_device_registration,
)
from ai.runtime.records.production_auth_verifier import (
    PRODUCTION_AUTH_APP_NAME, ProductionFirebaseIdTokenVerifier,
)
from ai.runtime.records.production_registration_confirmation import (
    FakeChallengeDelivery, enrollment_challenge_path,
)
from ai.runtime.records.storage import InMemoryRecordStorage, PreconditionFailed, WriteOp
from ai.verification import inspect_authenticated_enrollment as inspector
from ai.verification import serve_authenticated_enrollment as launcher
from ai.verification import setup_authenticated_enrollment_profile as setup
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, FIRESTORE_HOST, PORT, AuthenticatedEnrollmentRefused,
    create_missing_emulator_profile, require_active_emulator_profile,
)

_UID = 'real-caretaker-test'
_OTHER_UID = 'another-real-caretaker-test'
_TOKEN = 'synthetic-id-token-SECRET'
_DEVICE_TOKEN = 'synthetic-device-token-SECRET'
_AUTH_PATH = Path('C:/outside-enrollment-test/auth-not-read.json')
_FCM_PATH = Path('C:/outside-enrollment-test/fcm-not-read.json')
_ENV = {'FIRESTORE_EMULATOR_HOST': FIRESTORE_HOST}
_MODULE = 'ai.verification.serve_authenticated_enrollment.'
_COMPOSE = launcher.compose_authenticated_service
_BUILD_DELIVERY = launcher.build_delivery


def _argv() -> list[str]:
    return [
        '--real-auth', '--real-delivery', '--auth-credentials', str(_AUTH_PATH),
        '--fcm-credentials', str(_FCM_PATH), '--caretaker-uid', _UID,
        '--policy', 'proposed_default',
    ]


def _plan() -> launcher.AuthenticatedEnrollmentPlan:
    return launcher.parse_authenticated_args(_argv())


def _info(email: str) -> dict:
    return {
        'type': 'service_account', 'project_id': 'efrps-development-35b58',
        'client_email': email, 'private_key': 'synthetic-not-a-real-key-SECRET',
        'token_uri': 'https://oauth2.googleapis.com/token',
    }


def _claims(uid: str = _UID, **extra) -> dict:
    return {
        'uid': uid, 'sub': uid, 'aud': 'efrps-development-35b58',
        'iss': 'https://securetoken.google.com/efrps-development-35b58', **extra,
    }


def _body(**extra) -> dict:
    return {
        'ownerUid': _UID, 'projectId': 'efrps-development-35b58',
        'androidAppId': 'com.example.efrps_mobile', 'installationId': 'inst-real-auth',
        'registrationToken': _DEVICE_TOKEN, 'enrollmentRequestId': 'enroll-real-auth',
        **extra,
    }


class _Credential(Credentials):
    def __init__(self, project: str = 'efrps-development-35b58') -> None:
        super().__init__()
        self.project_id = project
        self.token = 'synthetic-access-token-not-refreshed'
        self.expiry = datetime.now(timezone.utc) + timedelta(hours=1)

    def refresh(self, request) -> None:
        raise AssertionError('credential refresh must never run')


class _Base(unittest.TestCase):
    def setUp(self) -> None:
        self.enterContext(mock.patch.dict(os.environ, {'FIREBASE_AUTH_EMULATOR_HOST': ''}))

    def assert_refused(self, code: str, function, *args, **kwargs) -> None:
        with self.assertRaises(AuthenticatedEnrollmentRefused) as caught:
            function(*args, **kwargs)
        self.assertEqual(caught.exception.code, code)


class ArgumentAndCredentialTests(_Base):
    def test_explicit_parse_opens_nothing(self) -> None:
        with mock.patch(_MODULE + 'load_service_account_info', side_effect=AssertionError('read')):
            with mock.patch(_MODULE + 'AuthenticatedEnrollmentServer', side_effect=AssertionError('bind')):
                plan = _plan()
        self.assertEqual(plan.caretaker_uid, _UID)
        self.assertEqual(plan.auth_credential_path, _AUTH_PATH.resolve())
        self.assertNotIn(str(_AUTH_PATH), repr(plan))

    def test_every_option_is_required_and_unknown_or_duplicate_options_rejected(self) -> None:
        for key in ('--real-auth', '--real-delivery', '--auth-credentials',
                    '--fcm-credentials', '--caretaker-uid', '--policy'):
            args = _argv()
            index = args.index(key)
            del args[index:index + (1 if key in ('--real-auth', '--real-delivery') else 2)]
            with self.subTest(missing=key):
                self.assert_refused('invalid_arguments', launcher.parse_authenticated_args, args)
        for args in (_argv() + ['--port', '18271'], _argv() + ['--real-auth'], [],
                     _argv() + ['--fcm-credentials', str(_FCM_PATH)]):
            self.assert_refused('invalid_arguments', launcher.parse_authenticated_args, args)

    def test_relative_and_entire_checkout_paths_rejected(self) -> None:
        root = Path(__file__).resolve().parents[3]
        for path in ('secrets/key.json', str(root / 'outside-app.json'),
                     str(root / 'EFRPS' / 'inside-app.json')):
            args = _argv()
            args[args.index('--auth-credentials') + 1] = path
            self.assert_refused('external_credential_path_required', launcher.parse_authenticated_args, args)

    def test_uid_and_policy_cannot_select_mock_demo_or_implicit_policy(self) -> None:
        for value, code in (('careDemoA', 'reserved_demo_uid'), ('../other', 'invalid_caretaker_uid'),
                            (' uid ', 'invalid_caretaker_uid')):
            args = _argv()
            args[args.index('--caretaker-uid') + 1] = value
            self.assert_refused(code, launcher.parse_authenticated_args, args)
        args = _argv()
        args[-1] = 'test'
        self.assert_refused('policy_required', launcher.parse_authenticated_args, args)

    def test_same_or_normalized_credential_path_rejected_without_read(self) -> None:
        for path in (_AUTH_PATH, _AUTH_PATH.parent / 'nested' / '..' / _AUTH_PATH.name):
            args = _argv()
            args[args.index('--fcm-credentials') + 1] = str(path)
            with mock.patch(_MODULE + 'load_service_account_info', side_effect=AssertionError('read')):
                self.assert_refused('separate_credentials_required', launcher.parse_authenticated_args, args)

    def test_same_file_alias_rejected_before_loading(self) -> None:
        with mock.patch.object(Path, 'exists', return_value=True), \
             mock.patch.object(Path, 'samefile', return_value=True), \
             mock.patch(_MODULE + 'load_service_account_info', side_effect=AssertionError('read')):
            self.assert_refused('separate_credentials_required', launcher.load_separated_credentials, _plan())

    def test_same_principal_under_different_files_is_rejected(self) -> None:
        with mock.patch(_MODULE + 'load_service_account_info', side_effect=[
            _info('SAME@example.invalid'), _info('same@example.invalid'),
        ]):
            self.assert_refused('separate_credentials_required', launcher.load_separated_credentials, _plan())

    def test_credentials_revalidated_after_loading_and_kept_separate(self) -> None:
        auth_info, fcm_info = _info('auth@example.invalid'), _info('fcm@example.invalid')
        with mock.patch(_MODULE + 'load_service_account_info', side_effect=[auth_info, fcm_info]) as loader:
            loaded = launcher.load_separated_credentials(_plan())
        self.assertEqual(loaded, (auth_info, fcm_info))
        self.assertEqual(loader.call_args_list, [mock.call(_AUTH_PATH.resolve()), mock.call(_FCM_PATH.resolve())])
        for field, value, code in (
            ('project_id', 'other-project', 'credential_project_rejected'),
            ('token_uri', 'https://example.invalid/token', 'credential_endpoint_rejected'),
        ):
            invalid = dict(auth_info, **{field: value})
            with mock.patch(_MODULE + 'load_service_account_info', side_effect=[invalid, fcm_info]):
                self.assert_refused(code, launcher.load_separated_credentials, _plan())

    def test_delivery_composition_does_not_fetch_credentials_or_post(self) -> None:
        with mock.patch.object(launcher.GoogleServiceAccountTokenProvider, 'fetch_access_token',
                               side_effect=AssertionError('OAuth')), \
             mock.patch.object(launcher.UrllibFcmPoster, '__call__', side_effect=AssertionError('FCM')):
            delivery = launcher.build_delivery(_info('fcm@example.invalid'))
        self.assertIsInstance(delivery, FcmEnrollmentChallengeDelivery)


class StartupTests(_Base):
    def setUp(self) -> None:
        super().setUp()
        self.storage = InMemoryRecordStorage()
        create_missing_emulator_profile(self.storage, _UID)
        self.server = mock.MagicMock()
        self.server.server_port = PORT
        self.server_factory = self.enterContext(mock.patch(_MODULE + 'AuthenticatedEnrollmentServer', return_value=self.server))
        self.store_factory = self.enterContext(mock.patch(_MODULE + 'EmulatorFirestoreStorage', return_value=self.storage))
        self.load = self.enterContext(mock.patch(_MODULE + 'load_separated_credentials', return_value=(
            _info('auth@example.invalid'), _info('fcm@example.invalid'),
        )))
        self.cert = self.enterContext(mock.patch(_MODULE + 'credentials.Certificate', return_value=object()))
        self.delivery = self.enterContext(mock.patch(_MODULE + 'build_delivery', return_value=object()))
        self.compose = self.enterContext(mock.patch(_MODULE + 'compose_authenticated_service', return_value=object()))
        self.adc = self.enterContext(mock.patch('firebase_admin.credentials.ApplicationDefault', side_effect=AssertionError('ADC')))

    def run_silently(self) -> str:
        output = io.StringIO()
        with redirect_stdout(output):
            launcher.run_authenticated_enrollment(_plan(), _ENV)
        return output.getvalue()

    def test_wrong_storage_and_auth_emulator_refused_before_bind_or_credentials(self) -> None:
        for host in ('', '127.0.0.1:8270', '127.0.0.1:8260', 'localhost:8280', 'cloud.example:8280'):
            self.assert_refused('firestore_host_rejected', launcher.run_authenticated_enrollment,
                                _plan(), {'FIRESTORE_EMULATOR_HOST': host})
        self.assert_refused('auth_emulator_rejected', launcher.run_authenticated_enrollment,
                            _plan(), {**_ENV, 'FIREBASE_AUTH_EMULATOR_HOST': '127.0.0.1:9260'})
        with mock.patch.dict(os.environ, {'FIREBASE_AUTH_EMULATOR_HOST': '127.0.0.1:9099'}):
            self.assert_refused('auth_emulator_rejected', launcher.run_authenticated_enrollment, _plan(), _ENV)
        self.server_factory.assert_not_called()
        self.load.assert_not_called()

    def test_existing_admin_app_never_substitutes_for_explicit_auth_credential(self) -> None:
        with mock.patch(_MODULE + 'firebase_admin.get_app', return_value=object()):
            self.assert_refused('auth_app_already_initialized', launcher.run_authenticated_enrollment, _plan(), _ENV)
        self.load.assert_not_called()
        self.server_factory.assert_not_called()

    def test_occupied_port_refuses_before_storage_or_credential_access(self) -> None:
        self.server_factory.side_effect = OSError('private-error-SECRET')
        self.assert_refused('port_occupied', launcher.run_authenticated_enrollment, _plan(), _ENV)
        self.store_factory.assert_not_called()
        self.load.assert_not_called()

    def test_missing_profile_closes_server_before_credentials_without_seeding(self) -> None:
        self.store_factory.return_value = InMemoryRecordStorage()
        self.assert_refused('profile_missing', launcher.run_authenticated_enrollment, _plan(), _ENV)
        self.server.server_close.assert_called_once()
        self.load.assert_not_called()
        self.assertEqual(self.store_factory.return_value.snapshot(), {})

    def test_startup_order_and_separate_credentials_never_begin_or_mutate(self) -> None:
        before = self.storage.snapshot()
        order = mock.Mock()
        for name, boundary in [('bind', self.server_factory), ('storage', self.store_factory),
                               ('load', self.load), ('certificate', self.cert),
                               ('delivery', self.delivery), ('compose', self.compose)]:
            order.attach_mock(boundary, name)
        rendered = self.run_silently()
        self.assertEqual([call[0] for call in order.mock_calls],
                         ['bind', 'storage', 'load', 'certificate', 'delivery', 'compose'])
        self.store_factory.assert_called_once_with(project_id=EMULATOR_PROJECT, emulator_host=FIRESTORE_HOST)
        self.cert.assert_called_once_with(_info('auth@example.invalid'))
        self.delivery.assert_called_once_with(_info('fcm@example.invalid'))
        self.assertEqual(self.compose.call_args.kwargs['auth_credential'], self.cert.return_value)
        self.assertEqual(self.compose.call_args.kwargs['caretaker_uid'], _UID)
        self.assertEqual(self.storage.snapshot(), before)
        self.server.serve_forever.assert_called_once()
        self.server.server_close.assert_called_once()
        self.adc.assert_not_called()
        self.assertIn('authenticated_enrollment_ready port=18272 auth_access=not_yet_verified', rendered)
        self.assertIn('role_source=operator_emulator_fixture', rendered)
        for secret in ('SECRET', str(_AUTH_PATH), str(_FCM_PATH), 'auth@example.invalid'):
            self.assertNotIn(secret, rendered)

    def test_credential_failure_closes_socket_without_serving(self) -> None:
        self.load.side_effect = ValueError('private-key-SECRET')
        with self.assertRaises(ValueError):
            self.run_silently()
        self.server.server_close.assert_called_once()
        self.server.serve_forever.assert_not_called()
        self.assertEqual(self.storage.commit_count, 1)

    def test_socket_close_failure_still_cleans_owned_sdk_app(self) -> None:
        self.server.server_close.side_effect = OSError('close')
        with mock.patch(_MODULE + '_delete_owned_auth_app') as cleanup:
            with self.assertRaises(OSError):
                self.run_silently()
        cleanup.assert_called_once()

    def test_full_composition_starts_without_google_calls_and_deletes_owned_app(self) -> None:
        self.cert.return_value = _Credential()
        self.compose.side_effect = _COMPOSE
        self.delivery.side_effect = _BUILD_DELIVERY
        before = self.storage.snapshot()
        def during_serve():
            service = self.server.service
            self.assertIsInstance(service.verifier.inner, ProductionFirebaseIdTokenVerifier)
            self.assertIsInstance(service.delivery, FcmEnrollmentChallengeDelivery)
            self.assertIs(firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME), service.verifier.inner.app)
        self.server.serve_forever.side_effect = during_serve
        with mock.patch.object(launcher.GoogleServiceAccountTokenProvider, 'fetch_access_token',
                               side_effect=AssertionError('OAuth')), \
             mock.patch.object(launcher.UrllibFcmPoster, '__call__', side_effect=AssertionError('FCM')), \
             mock.patch('ai.runtime.records.production_auth_verifier.auth.verify_id_token',
                        side_effect=AssertionError('token verification before request')):
            self.run_silently()
        self.assertEqual(self.storage.snapshot(), before)
        with self.assertRaises(ValueError):
            firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME)

    def test_cli_sanitizes_startup_exceptions(self) -> None:
        self.load.side_effect = ValueError('private-key-SECRET')
        error = io.StringIO()
        with mock.patch.dict(os.environ, _ENV), redirect_stderr(error), self.assertRaises(SystemExit) as caught:
            launcher.main(_argv())
        self.assertEqual(caught.exception.code, 2)
        self.assertEqual(error.getvalue(), 'FAIL startup_failed\n')


class CompositionTests(_Base):
    def setUp(self) -> None:
        super().setUp()
        self.storage = InMemoryRecordStorage()
        create_missing_emulator_profile(self.storage, _UID)
        self.delivery = FakeChallengeDelivery()
        self.verify = self.enterContext(mock.patch(
            'ai.runtime.records.production_auth_verifier.auth.verify_id_token', return_value=_claims(),
        ))
        self.service = launcher.compose_authenticated_service(
            auth_credential=_Credential(), storage=self.storage, delivery=self.delivery,
            caretaker_uid=_UID, policy_name='proposed_default',
        )

    def tearDown(self) -> None:
        firebase_admin.delete_app(firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME))

    def handle(self, action: str, body: dict, token: str = _TOKEN):
        return self.service.handle(action, id_token=token, body=body)

    def test_real_verifier_is_selected_and_sdk_revocation_checks_requested(self) -> None:
        self.assertIsInstance(self.service.verifier.inner, ProductionFirebaseIdTokenVerifier)
        status, result = self.handle('begin', _body())
        self.assertEqual(status, 200)
        self.assertTrue(result['deliveryAccepted'])
        self.assertEqual(self.storage.list_documents(f'users/{_UID}/deviceRegistrations'), [])
        self.verify.assert_called_once_with(_TOKEN, app=self.service.verifier.inner.app,
                                           check_revoked=True, clock_skew_seconds=0)

    def test_mock_tokens_rejected_locally_for_all_actions(self) -> None:
        before = self.storage.snapshot()
        for action in ('begin', 'status', 'confirm', 'deactivate'):
            self.assertEqual(self.handle(action, {}, token='mock:' + _UID),
                             (401, {'error': 'unauthenticated'}))
        self.verify.assert_not_called()
        self.assertEqual(self.storage.snapshot(), before)
        self.assertEqual(self.delivery.delivered, [])

    def test_other_verified_uid_rejected_before_storage_access(self) -> None:
        self.verify.return_value = _claims(_OTHER_UID)
        with mock.patch.object(self.storage, 'get', side_effect=AssertionError('storage')):
            self.assertEqual(self.handle('begin', _body()), (403, {'error': 'uid_mismatch'}))
        self.assertEqual(self.delivery.delivered, [])

    def test_claim_binding_and_auth_failures_never_send(self) -> None:
        for extra in ({'aud': 'other-project'}, {'iss': 'https://invalid.example'},
                      {'firebase': {'tenant': 'unapproved'}}):
            self.verify.return_value = _claims(**extra)
            self.assertEqual(self.handle('begin', _body())[0], 401)
        self.verify.side_effect = firebase_admin.auth.RevokedIdTokenError('SECRET')
        self.assertEqual(self.handle('begin', _body()), (401, {'error': 'revoked'}))
        self.assertEqual(self.delivery.delivered, [])

    def test_profile_not_auth_uid_alone_controls_begin_and_confirm(self) -> None:
        status, _ = self.handle('begin', _body())
        self.assertEqual(status, 200)
        profile = self.storage.get(f'users/{_UID}')
        self.storage.commit([WriteOp(path=f'users/{_UID}', data={'role': 'patient', 'status': 'active'},
                                     expected_version=profile.version)])
        self.assertEqual(self.handle('begin', _body(enrollmentRequestId='enroll-second')),
                         (403, {'error': 'profile_ineligible'}))
        proof = self.delivery.delivered[0].challenge
        self.assertEqual(self.handle('confirm', _body(proof=proof)), (403, {'error': 'profile_ineligible'}))
        self.assertEqual(self.storage.list_documents(f'users/{_UID}/deviceRegistrations'), [])

    def test_real_uid_flow_requires_proof_then_exact_generation_cleanup(self) -> None:
        self.assertEqual(self.handle('begin', _body())[0], 200)
        self.assertEqual(self.handle('confirm', _body(proof='incorrect-proof-value'))[0], 403)
        proof = self.delivery.delivered[0].challenge
        status, confirmed = self.handle('confirm', _body(proof=proof))
        self.assertEqual(status, 200)
        self.assertTrue(confirmed['active'])
        self.assertEqual(confirmed['ownerUid'], _UID)
        generation = confirmed['bindingGeneration']
        profile = self.storage.get(f'users/{_UID}')
        self.storage.commit([WriteOp(path=f'users/{_UID}', data={'role': 'patient', 'status': 'active'},
                                     expected_version=profile.version)])
        cleanup = {key: value for key, value in _body().items()
                   if key in ('ownerUid', 'projectId', 'androidAppId', 'installationId')}
        status, result = self.handle('deactivate', {**cleanup, 'bindingGeneration': generation})
        self.assertEqual(status, 200)
        self.assertTrue(result['deactivated'])
        self.assertFalse(self.storage.list_documents(f'users/{_UID}/deviceRegistrations')[0][1].data['active'])
        self.assertNotIn(proof, json.dumps(self.storage.snapshot()))

    def test_auth_emulator_enabled_after_start_is_still_rejected(self) -> None:
        with mock.patch.dict(os.environ, {'FIREBASE_AUTH_EMULATOR_HOST': '127.0.0.1:9260'}):
            self.assertEqual(self.handle('begin', _body()), (401, {'error': 'emulator_rejected'}))
        self.verify.assert_not_called()

    def test_existing_token_ownership_stays_protected_even_after_old_signout(self) -> None:
        old = upsert_android_device_registration(
            self.storage, project_id='efrps-development-35b58', owner_uid='old-caretaker',
            installation_id='old-installation', registration_token=_DEVICE_TOKEN,
            android_app_id='com.example.efrps_mobile', now=datetime.now(timezone.utc),
        )
        deactivate_android_device_registration(
            self.storage, project_id='efrps-development-35b58', owner_uid='old-caretaker',
            installation_id='old-installation', binding_generation=old.binding_generation,
            now=datetime.now(timezone.utc),
        )
        self.assertEqual(self.handle('begin', _body())[0], 200)
        before = self.storage.snapshot()
        proof = self.delivery.delivered[0].challenge
        self.assertEqual(self.handle('confirm', _body(proof=proof)),
                         (409, {'error': 'ownership_conflict'}))
        self.assertEqual(self.storage.snapshot(), before)
        self.assertFalse(self.storage.list_documents('users/old-caretaker/deviceRegistrations')[0][1].data['active'])


class _MemorySocket:
    def __init__(self, request: bytes) -> None:
        self.request = io.BytesIO(request)
        self.output = bytearray()
        self.timeout = None

    def makefile(self, *args):
        return self.request

    def sendall(self, data):
        self.output.extend(data)

    def settimeout(self, seconds):
        self.timeout = seconds


class HttpBoundaryTests(_Base):
    def request(self, method='POST', path='/v1/proof-of-receipt-enrollments:begin',
                body=b'{}', headers=None):
        service = mock.Mock()
        service.handle.return_value = (200, {'status': 'pending'})
        if headers is None:
            headers = [('Authorization', 'Bearer ' + _TOKEN), ('Content-Length', str(len(body)))]
        raw = f'{method} {path} HTTP/1.1\r\nHost: localhost\r\n'
        raw += ''.join(f'{key}: {value}\r\n' for key, value in headers)
        sock = _MemorySocket(raw.encode('ascii') + b'\r\n' + body)
        return sock, service

    def execute(self, sock, service):
        output = io.StringIO()
        with redirect_stdout(output), redirect_stderr(output):
            launcher.AuthenticatedEnrollmentHandler(sock, ('127.0.0.1', 123), SimpleNamespace(service=service))
        self.assertEqual(output.getvalue(), '')
        head, payload = bytes(sock.output).split(b'\r\n\r\n', 1)
        return int(head.split(b' ')[1]), json.loads(payload)

    def test_all_four_routes_forward_only_the_explicit_bearer(self) -> None:
        for action in ('begin', 'status', 'confirm', 'deactivate'):
            sock, service = self.request(path='/v1/proof-of-receipt-enrollments:' + action)
            self.assertEqual(self.execute(sock, service), (200, {'status': 'pending'}))
            service.handle.assert_called_once_with(action, id_token=_TOKEN, body={})
            self.assertEqual(sock.timeout, 10)

    def test_no_get_challenge_fetch_fault_routes_or_unknown_routes(self) -> None:
        for method, path in (('GET', '/harness/delivered-challenges'),
                             ('POST', '/harness/faults'), ('GET', '/v1/proof-of-receipt-enrollments:status'),
                             ('POST', '/v1/proof-of-receipt-enrollments:begin?proof=SECRET')):
            sock, service = self.request(method=method, path=path)
            self.assertEqual(self.execute(sock, service), (404, {'error': 'not_found'}))
            service.handle.assert_not_called()

    def test_missing_duplicate_or_malformed_authorization_never_dispatches(self) -> None:
        for auth in ([], [('Authorization', 'Basic SECRET')], [('Authorization', 'Bearer ')],
                     [('Authorization', 'Bearer a b')], [('Authorization', 'Bearer ' + _TOKEN)] * 2):
            sock, service = self.request(headers=auth + [('Content-Length', '2')])
            self.assertEqual(self.execute(sock, service)[0], 401)
            service.handle.assert_not_called()

    def test_bad_lengths_chunked_truncated_and_invalid_json_never_dispatch(self) -> None:
        auth = [('Authorization', 'Bearer ' + _TOKEN)]
        for extra in ([], [('Content-Length', '-1')], [('Content-Length', '8193')],
                      [('Content-Length', '9' * 5000)], [('Content-Length', '2')] * 2,
                      [('Content-Length', '2'), ('Transfer-Encoding', 'chunked')], [('Content-Length', '4')]):
            sock, service = self.request(headers=auth + extra)
            self.assertEqual(self.execute(sock, service)[0], 400)
            service.handle.assert_not_called()
        for body in (b'[]', b'not-json', b'\xff', b'[' * 2000 + b']' * 2000):
            sock, service = self.request(body=body)
            self.assertEqual(self.execute(sock, service)[0], 400)
            service.handle.assert_not_called()

    def test_unexpected_handler_error_has_no_secret_response_or_traceback(self) -> None:
        sock, service = self.request()
        service.handle.side_effect = ValueError('SECRET ' + _TOKEN + ' ' + _DEVICE_TOKEN)
        self.assertEqual(self.execute(sock, service), (500, {'error': 'internal_failure'}))
        self.assertNotIn(b'SECRET', sock.output)

    def test_fixed_loopback_bind_and_windows_exclusive_mode_without_binding(self) -> None:
        with mock.patch.object(launcher.AuthenticatedEnrollmentServer, 'server_bind') as bind, \
             mock.patch.object(launcher.AuthenticatedEnrollmentServer, 'server_activate'):
            server = launcher.AuthenticatedEnrollmentServer()
            try:
                self.assertEqual(server.server_address, ('127.0.0.1', 18272))
                self.assertFalse(server.allow_reuse_address)
                bind.assert_called_once()
            finally:
                server.server_close()
        server = object.__new__(launcher.AuthenticatedEnrollmentServer)
        server.socket = mock.Mock()
        with mock.patch.object(launcher.ThreadingHTTPServer, 'server_bind'):
            server.server_bind()
        if hasattr(socket, 'SO_EXCLUSIVEADDRUSE'):
            server.socket.setsockopt.assert_called_once_with(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)


class ProfileAndInspectionTests(_Base):
    def test_setup_is_explicit_and_cannot_target_existing_demo(self) -> None:
        self.assertEqual(setup.parse_setup_args([
            '--create-missing-emulator-caretaker', '--caretaker-uid', _UID,
        ]), _UID)
        self.assert_refused('invalid_arguments', setup.parse_setup_args, ['--caretaker-uid', _UID])
        self.assert_refused('reserved_demo_uid', setup.parse_setup_args, [
            '--create-missing-emulator-caretaker', '--caretaker-uid', 'careDemoA',
        ])

    def test_setup_creates_only_one_missing_profile_and_leaves_registrations(self) -> None:
        storage = InMemoryRecordStorage()
        storage.commit([WriteOp(path=f'users/{_UID}/deviceRegistrations/existing',
                                data={'active': False, 'bindingGeneration': 3}, require_absent=True)])
        before = storage.snapshot()
        self.assertEqual(create_missing_emulator_profile(storage, _UID), 'created_missing')
        self.assertEqual(storage.get(f'users/{_UID}/deviceRegistrations/existing').data,
                         before[f'users/{_UID}/deviceRegistrations/existing'])
        checkpoint = storage.snapshot()
        self.assertEqual(create_missing_emulator_profile(storage, _UID), 'left_existing')
        self.assertEqual(storage.snapshot(), checkpoint)
        self.assertEqual(len(checkpoint), 2)

    def test_existing_profile_is_never_promoted_or_modified(self) -> None:
        for profile in ({'role': 'patient', 'status': 'active'},
                        {'role': 'caretaker', 'status': 'disabled'}):
            storage = InMemoryRecordStorage()
            storage.commit([WriteOp(path=f'users/{_UID}', data=profile, require_absent=True)])
            before = storage.snapshot()
            self.assert_refused('profile_ineligible', create_missing_emulator_profile, storage, _UID)
            self.assertEqual(storage.snapshot(), before)

    def test_concurrent_profile_creation_cannot_overwrite_or_promote(self) -> None:
        storage = InMemoryRecordStorage()
        def race(ops):
            storage.fail_before_commit = None
            storage.commit([WriteOp(path=f'users/{_UID}',
                data={'role': 'patient', 'status': 'active'}, require_absent=True)])
        storage.fail_before_commit = race
        with self.assertRaises(PreconditionFailed):
            create_missing_emulator_profile(storage, _UID)
        self.assertEqual(storage.get(f'users/{_UID}').data, {'role': 'patient', 'status': 'active'})

    def test_profile_setup_and_inspector_refuse_wrong_host_before_storage(self) -> None:
        with mock.patch.dict(os.environ, {'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8270'}), \
             mock.patch.object(setup, 'EmulatorFirestoreStorage', side_effect=AssertionError('storage')), \
             redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            setup.main(['--create-missing-emulator-caretaker', '--caretaker-uid', _UID])
        self.assert_refused('firestore_host_rejected', inspector.inspect_emulator,
                            host='127.0.0.1:8270', uid=_UID, request_id='enroll-test')

    def test_inspection_is_read_only_and_redacts_malformed_public_fields(self) -> None:
        storage = InMemoryRecordStorage()
        create_missing_emulator_profile(storage, _UID)
        path = enrollment_challenge_path(project_id='efrps-development-35b58', owner_uid=_UID,
                                          enrollment_request_id='enroll-test')
        storage.commit([
            WriteOp(path=path, data={'ownerUid': _UID, 'status': 'confirmed',
                'deliveryAccepted': True, 'installationId': 'installation-SECRET', 'proof': 'proof-SECRET'}, require_absent=True),
            WriteOp(path=f'users/{_UID}/deviceRegistrations/reg', data={'ownerUid': _UID,
                'bindingGeneration': 2, 'active': True, 'installationId': 'installation-SECRET',
                'registrationToken': _DEVICE_TOKEN, 'idToken': _TOKEN}, require_absent=True),
        ])
        before = storage.snapshot()
        with mock.patch.object(inspector, 'EmulatorFirestoreStorage', return_value=storage):
            rendered = '\n'.join(inspector.inspect_emulator(host=FIRESTORE_HOST, uid=_UID, request_id='enroll-test'))
        self.assertEqual(storage.snapshot(), before)
        self.assertIn('status=confirmed deliveryAccepted=True', rendered)
        self.assertIn('bindingGeneration=2 active=True matchesChallengeInstallation=True', rendered)
        self.assertNotIn('SECRET', rendered)
        corrupt = inspector.render_inspection(uid=_UID,
            challenge={'ownerUid': _UID, 'status': {'idToken': _TOKEN}, 'deliveryAccepted': _TOKEN},
            registrations=[{'ownerUid': _UID, 'bindingGeneration': _TOKEN, 'active': _DEVICE_TOKEN}])
        self.assertNotIn('SECRET', '\n'.join(corrupt))

    def test_inspector_rejects_owner_mismatch_and_unsafe_request_ids(self) -> None:
        self.assert_refused('inspection_owner_mismatch', inspector.render_inspection,
                            uid=_UID, challenge={'ownerUid': _OTHER_UID}, registrations=[])
        self.assert_refused('inspection_owner_mismatch', inspector.render_inspection,
                            uid=_UID, challenge=None, registrations=[{'ownerUid': _OTHER_UID}])
        self.assert_refused('invalid_arguments', inspector.parse_inspection_args,
                            ['--caretaker-uid', _UID, '--request', '../unsafe'])

    def test_configuration_is_isolated_and_old_services_unchanged(self) -> None:
        config = json.loads(Path('backend/firebase.authenticated-enrollment.json').read_text())
        self.assertEqual(config['emulators']['firestore'], {'port': 8280, 'host': '127.0.0.1'})
        self.assertEqual(config['emulators']['hub']['port'], 4473)
        self.assertEqual(config['emulators']['logging']['port'], 4573)
        self.assertEqual(PORT, 18272)
        from ai.verification import serve_enrollment_real_delivery as previous
        from ai.verification import serve_enrollment_http_harness as harness
        self.assertEqual(previous.PORT, 18271)
        self.assertEqual(previous.FIRESTORE_HOST, '127.0.0.1:8270')
        self.assertEqual(harness.PORT, 18270)


if __name__ == '__main__':
    unittest.main()
