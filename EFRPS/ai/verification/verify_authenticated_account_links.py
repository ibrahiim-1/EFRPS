"""Focused local request/approval authority checks; identities/providers are fake."""

import io
import unittest
from contextlib import redirect_stdout, redirect_stderr
from datetime import datetime, timezone
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import Mock, patch

from ai.runtime.records.authenticated_account_links import AuthenticatedAccountLinks
from ai.runtime.records.authenticated_patient_monitoring import AuthenticatedPatientMonitoring, patient_link
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import FixedClock
from ai.runtime.records.hospital_demo_directory import HospitalDemoRefused
from ai.runtime.records.production_auth_verifier import VerifiedFirebaseIdentity, ProductionAuthRejected
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.setup_patient_monitoring import create_missing_patient_profile
from ai.verification.shared_emergency_demo import prepare_shared_run
from ai.verification.serve_authenticated_hospital import HospitalAccessHandler, LINKS_PATH

PATIENT, CARETAKER, OTHER = 'link-patient', 'link-caretaker', 'other-caretaker'


class AccountLinkTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.clock = FixedClock(datetime(2026, 11, 10, 16, tzinfo=timezone.utc))
        self.verifier = Mock()
        self.verifier.verify.side_effect = lambda token: VerifiedFirebaseIdentity(uid=token)
        self.service = AuthenticatedAccountLinks(self.storage, self.verifier, clock=self.clock.now)
        for uid, role in ((PATIENT, 'patient'), (CARETAKER, 'caretaker'), (OTHER, 'caretaker')):
            self.put(f'users/{uid}', {'role': role, 'status': 'active', 'displayName': uid, 'createdAt': self.clock.now()})
        sockets = patch('socket.socket', side_effect=AssertionError('No network in fake checks'))
        sockets.start()
        self.addCleanup(sockets.stop)

    def put(self, path, data):
        old = self.storage.get(path)
        self.storage.commit([WriteOp(path, data, require_absent=old is None,
                                     expected_version=None if old is None else old.version)])

    def request(self, uid=PATIENT, action='overview', **body):
        return self.service.handle(uid, {'action': action, **body})

    def pending(self):
        status, reply = self.request(action='request', caretakerUid=CARETAKER)
        self.assertEqual(status, 200)
        return reply['result']['patientState']['requestId']

    def approve(self):
        key = self.pending()
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 200)
        return key

    def test_approved_request_is_required_for_real_processor_monitoring_and_versions_guard_it(self):
        key = self.pending()
        with self.assertRaises(HospitalDemoRefused):
            patient_link(self.storage, PATIENT)
        before_profile = self.storage.get(f'users/{PATIENT}').data
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 200)
        self.assertEqual(self.storage.get(f'users/{PATIENT}').data, before_profile)
        caretaker, link, guards = patient_link(self.storage, PATIENT)
        self.assertEqual((caretaker, link), (CARETAKER, 'rel_' + key))
        self.assertIn(f'linkRequests/{key}', guards)
        approved = self.storage.get(f'linkRequests/{key}').data
        with TemporaryDirectory() as root:
            manifest = prepare_shared_run(self.storage, uid=CARETAKER, clock=self.clock,
                state_root=root, run_id='d' * 32, patient_uid=PATIENT, locked_monitoring=True)
            api = AuthenticatedPatientMonitoring(self.storage, self.verifier, clock=self.clock.now)
            fix = {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 10}
            self.assertEqual(api.handle(PATIENT, {'action': 'monitoring_ready', 'runId': 'd' * 32, 'location': fix})[0], 200)
            self.assertEqual(manifest['linkId'], link)
            self.assertEqual(self.storage.get(f'linkRequests/{key}').data, approved)  # Typed metadata preserved by guards.
            self.put(f'linkRequests/{key}', {**approved, 'status': 'pending'})
            self.assertEqual(api.handle(PATIENT, {'action': 'session'})[0], 403)
            self.put(f'linkRequests/{key}', approved)
            def revoke(_ops):
                self.storage.fail_before_commit = None
                self.put(f'linkRequests/{key}', {**approved, 'status': 'rejected'})
            self.storage.fail_before_commit = revoke
            self.assertEqual(api.handle(PATIENT, {'action': 'monitoring_health', 'runId': 'd' * 32,
                'location': {'status': 'unavailable'}})[0], 403)

    def test_addressed_caretaker_only_and_no_duplicate_or_owner_override(self):
        key = self.pending()
        self.assertEqual(self.request(action='request', caretakerUid=CARETAKER)[0], 200)
        self.assertEqual(len(self.storage.list_documents('linkRequests')), 1)
        self.assertEqual(self.request(OTHER)[1]['result']['requests'], [])
        self.assertEqual(self.request(OTHER, 'accept', requestId=key)[0], 403)
        self.assertEqual(self.request(PATIENT, 'accept', requestId=key)[0], 403)
        self.assertEqual(self.request(CARETAKER, 'request', caretakerUid=OTHER)[0], 403)
        self.assertEqual(self.request(action='request', caretakerUid=CARETAKER, ownerUid='someone')[0], 400)
        self.assertEqual(self.request(action='request', caretakerUid=OTHER)[0], 409)
        before = self.storage.snapshot()
        self.verifier.verify.side_effect = ProductionAuthRejected('revoked')
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 401)
        self.assertEqual(self.storage.snapshot(), before)

    def test_reject_releases_patient_and_replay_cannot_restore_ended_relationship(self):
        key = self.pending()
        self.assertEqual(self.request(CARETAKER, 'reject', requestId=key)[0], 200)
        self.assertEqual(self.request()[1]['result']['patientState']['phase'], 'free')
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 409)
        key = self.approve()
        before = self.storage.snapshot()
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 200)
        self.assertEqual(self.storage.snapshot(), before)
        self.assertEqual(self.request(action='request', caretakerUid=OTHER)[0], 409)
        path = f'relationships/rel_{key}'
        self.put(path, {**self.storage.get(path).data, 'status': 'ended'})
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 403)
        self.assertEqual(self.storage.get(path).data['status'], 'ended')

    def test_racing_revocation_prevents_atomic_accept_and_existing_link_is_preserved(self):
        key = self.pending()
        def revoke(_ops):
            self.storage.fail_before_commit = None
            self.put(f'users/{PATIENT}', {'role': 'patient', 'status': 'disabled'})
        self.storage.fail_before_commit = revoke
        self.assertEqual(self.request(CARETAKER, 'accept', requestId=key)[0], 403)
        self.assertIsNone(self.storage.get(f'relationships/rel_{key}'))
        self.assertEqual(self.storage.get(f'linkRequests/{key}').data['status'], 'pending')
        self.assertEqual(self.storage.get(f'patientLinkState/{PATIENT}').data['phase'], 'pending_link')

    def test_profile_only_setup_never_creates_or_overwrites_links(self):
        before = self.storage.snapshot()
        self.assertEqual(create_missing_patient_profile(self.storage, PATIENT), 'left_existing')
        self.assertEqual(self.storage.snapshot(), before)
        self.assertEqual(create_missing_patient_profile(self.storage, 'new-patient'), 'created_missing')
        self.assertIsNone(self.storage.get('patientLinkState/new-patient'))
        with self.assertRaises(ValueError):
            create_missing_patient_profile(self.storage, CARETAKER)

    def test_pending_query_is_fixed_to_caretaker_bounded_and_rejects_foreign_resources(self):
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as call:
            self.assertEqual(adapter.pending_caretaker_link_requests(CARETAKER), [])
            query = call.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['where']['compositeFilter']['filters'][0]['fieldFilter']['value'], {'stringValue': CARETAKER})
        with patch.object(adapter, '_request', return_value=(200, [{'document': {'name': 'foreign/request', 'updateTime': 'v'}}])):
            with self.assertRaises(ValueError):
                adapter.pending_caretaker_link_requests(CARETAKER)

    def test_http_fixed_link_route_requires_bearer(self):
        from ai.verification.verify_authenticated_enrollment_launcher import _MemorySocket
        service = Mock()
        service.handle.return_value = (200, {'ok': True})
        for bearer, expected in ((False, 401), (True, 200)):
            auth = 'Authorization: Bearer synthetic-link-token\r\n' if bearer else ''
            body = '{"action":"overview"}'
            request = f'POST {LINKS_PATH} HTTP/1.1\r\nHost: localhost\r\n{auth}Content-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n{body}'
            sock = _MemorySocket(request.encode())
            with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                HospitalAccessHandler(sock, ('127.0.0.1', 123), SimpleNamespace(links_service=service))
            self.assertEqual(int(bytes(sock.output).split(b' ')[1]), expected)
        service.handle.assert_called_once_with('synthetic-link-token', {'action': 'overview'})


if __name__ == '__main__':
    unittest.main()
