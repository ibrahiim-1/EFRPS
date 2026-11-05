"""Worker -> FCM bridge checks: in-memory state, fake OAuth and scripted HTTP.

No credentials, Google requests, emulator connections or phone operations.
Registration/profile/link/alert fixtures are synthetic, not Auth evidence.
Run: python -m ai.verification.verify_fcm_emergency_alert_transport
"""

from __future__ import annotations

import json
import unittest
from copy import deepcopy
from dataclasses import replace
from datetime import timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

from ai.runtime.records.caretaker_emergency_alert_push import (
    GENERIC_NOTIFICATION_BODY, GENERIC_NOTIFICATION_TITLE, PLAN_STATUS_COMPLETED,
    TARGET_CLAIMED, TEST_ONLY_PUSH_DISPATCH_POLICY, build_generic_notification_content,
    device_registration_path, push_dispatch_document_id, push_dispatch_path,
    push_target_path, run_push_dispatch_sweep, upsert_android_device_registration,
)
from ai.runtime.records.caretaker_emergency_alerts import emergency_alert_path
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import FixedClock, PublicationJournalStore
from ai.runtime.records.fcm_emergency_alert_transport import (
    FcmEmergencyAlertTransport, dispatch_fcm_emergency_alerts,
)
from ai.runtime.records.fcm_http_v1 import (
    FCM_PROJECT_ID, FCM_SEND_ENDPOINT, FcmHttpCallError, FcmHttpResponse,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.verify_caretaker_emergency_alert_push import (
    CARETAKER, FALL_DOC, LINK_ID, PATIENT, SWEEP_T0,
    _candidate, _minimal_journal, _publish_created_alert, _seed_link, _seed_profiles,
)

_TOKEN = 'synthetic-device-token-SECRET'
_BEARER = 'ya29.synthetic-oauth-SECRET'
_CLAIM_OWNER = 'scripted-dispatcher'


class _Provider:
    calls = 0
    during_fetch = None

    def fetch_access_token(self, *, timeout_seconds):
        self.calls += 1
        if self.during_fetch is not None:
            self.during_fetch()
        return _BEARER


class _Poster:
    def __init__(self):
        self.calls = []
        self.error = None
        self.during_post = None
        self.response = FcmHttpResponse(
            200, json.dumps({'name': f'projects/{FCM_PROJECT_ID}/messages/scripted'}).encode(),
        )

    def __call__(self, url, body, headers, timeout):
        self.calls.append((url, json.loads(body), dict(headers), timeout))
        if self.during_post is not None:
            self.during_post()
        if self.error is not None:
            raise self.error
        return self.response


class FcmEmergencyAlertTransportTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.clock = FixedClock(SWEEP_T0)
        _seed_profiles(self.storage)
        _seed_link(self.storage)
        _publish_created_alert(self.storage)
        self.registration = self.register(_TOKEN)
        self.provider = _Provider()
        self.poster = _Poster()
        self.transport = FcmEmergencyAlertTransport(
            storage=self.storage, project_id=FCM_PROJECT_ID, endpoint=FCM_SEND_ENDPOINT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY, claim_owner_id=_CLAIM_OWNER,
            token_provider=self.provider, http_post=self.poster, clock=self.clock.now,
        )
        self.dispatch_id = push_dispatch_document_id(
            project_id=FCM_PROJECT_ID, link_id=LINK_ID, fall_document_id=FALL_DOC,
        )

    def register(self, token):
        return upsert_android_device_registration(
            self.storage, project_id=FCM_PROJECT_ID, owner_uid=CARETAKER,
            installation_id='synthetic-fcm-install', registration_token=token,
            android_app_id='com.example.efrps_mobile', now=self.clock.now(),
        )

    def update(self, path, **values):
        doc = self.storage.get(path)
        self.storage.commit([WriteOp(path, dict(doc.data, **values), expected_version=doc.version)])

    def sweep(self, *, transport=None, state_dir=None):
        if state_dir is not None and transport is None:
            return dispatch_fcm_emergency_alerts(
                storage=self.storage, state_dir=state_dir,
                policy=TEST_ONLY_PUSH_DISPATCH_POLICY, claim_owner_id=_CLAIM_OWNER,
                token_provider=self.provider, http_post=self.poster, clock=self.clock,
            )
        return run_push_dispatch_sweep(
            storage=self.storage, project_id=FCM_PROJECT_ID,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport or self.transport, claim_owner_id=_CLAIM_OWNER,
            clock=self.clock, candidates=None if state_dir else [_candidate()],
            state_dir=state_dir,
        )

    def target(self):
        targets = self.storage.list_documents(f'pushDispatches/{self.dispatch_id}/targets')
        self.assertEqual(len(targets), 1)
        return targets[0][1].data

    def assert_no_post(self):
        self.assertEqual(self.poster.calls, [])

    def assert_registration_active(self):
        doc = self.storage.get(device_registration_path(
            CARETAKER, self.registration.registration_doc_id,
        ))
        self.assertTrue(doc.data['active'])

    def test_journal_to_worker_to_scripted_fcm_is_accepted_once(self):
        alert_path = emergency_alert_path(LINK_ID, FALL_DOC)
        alert_before = deepcopy(self.storage.get(alert_path).data)
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            path.parent.mkdir(parents=True)
            PublicationJournalStore(path).try_create(_minimal_journal())
            before = path.read_bytes()
            summary = self.sweep(state_dir=tmp)
            self.assertEqual(summary.errors, [])
            self.assertEqual(summary.targets_accepted, 1)
            self.assertEqual(self.sweep(state_dir=tmp).targets_attempted, 0)
            self.assertEqual(path.read_bytes(), before)
        self.assertEqual(self.provider.calls, 1)
        self.assertEqual(len(self.poster.calls), 1)
        self.assertEqual(self.storage.get(alert_path).data, alert_before)
        self.assertEqual(self.storage.get(push_dispatch_path(self.dispatch_id)).data['status'],
                         PLAN_STATUS_COMPLETED)
        url, body, headers, _ = self.poster.calls[0]
        self.assertEqual(url, FCM_SEND_ENDPOINT)
        message = body['message']
        self.assertEqual(set(message), {'token', 'notification', 'android', 'data'})
        self.assertEqual(message['token'], _TOKEN)
        self.assertEqual(message['notification'], {
            'title': GENERIC_NOTIFICATION_TITLE, 'body': GENERIC_NOTIFICATION_BODY,
        })
        self.assertEqual(message['data'], dict(build_generic_notification_content(
            push_dispatch_id=self.dispatch_id, link_id=LINK_ID, fall_document_id=FALL_DOC,
        ).data))
        self.assertEqual(message['android'], {'ttl': '295s', 'priority': 'HIGH'})
        self.assertNotIn(PATIENT, json.dumps(message['notification']))
        self.assertEqual(headers['Authorization'], f'Bearer {_BEARER}')

    def test_subsecond_remaining_alert_lifetime_does_not_fetch_credentials(self):
        self.clock.advance(timedelta(seconds=294.5))
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assertEqual(self.provider.calls, 0)
        self.assert_no_post()

    def test_ttl_rebuilt_after_credential_fetch(self):
        self.provider.during_fetch = lambda: self.clock.advance(timedelta(seconds=4))
        self.assertEqual(self.sweep().targets_accepted, 1)
        self.assertEqual(self.poster.calls[0][1]['message']['android']['ttl'], '291s')

    def test_non_emergency_journal_does_not_fetch_credentials(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            path.parent.mkdir(parents=True)
            PublicationJournalStore(path).try_create(_minimal_journal(
                status='skipped_non_emergency', link_id=None,
                caretaker_id=None, created_at=None,
            ))
            before = path.read_bytes()
            summary = self.sweep(state_dir=tmp)
            self.assertEqual(summary.candidates_seen, 0)
            self.assertEqual(path.read_bytes(), before)
        self.assertEqual(self.provider.calls, 0)
        self.assert_no_post()

    def test_pending_unlink_keeps_current_relationship_eligible(self):
        self.update(f'patientLinkState/{PATIENT}', phase='pending_unlink')
        self.assertEqual(self.sweep().targets_accepted, 1)
        self.assertEqual(len(self.poster.calls), 1)

    def test_expired_during_credentials_does_not_post(self):
        self.provider.during_fetch = lambda: self.clock.advance(timedelta(seconds=295))
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()
        self.assert_registration_active()

    def test_claim_lease_expired_during_credentials_does_not_post(self):
        self.provider.during_fetch = lambda: self.clock.advance(timedelta(seconds=30))
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()

    def test_unlink_during_credentials_does_not_post(self):
        self.provider.during_fetch = lambda: self.update(
            f'patientLinkState/{PATIENT}', phase='unlinked',
        )
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()
        self.assert_registration_active()

    def test_disabled_caretaker_during_credentials_does_not_post(self):
        self.provider.during_fetch = lambda: self.update(f'users/{CARETAKER}', status='disabled')
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()

    def test_rotated_registration_during_credentials_is_not_retargeted(self):
        self.provider.during_fetch = lambda: self.register('synthetic-rotated-token')
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()
        self.assert_registration_active()

    def test_signout_during_credentials_does_not_post(self):
        self.provider.during_fetch = lambda: self.update(device_registration_path(
            CARETAKER, self.registration.registration_doc_id,
        ), active=False)
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()

    def test_altered_alert_during_credentials_does_not_post(self):
        self.provider.during_fetch = lambda: self.update(
            emergency_alert_path(LINK_ID, FALL_DOC), resolutionStatus='DISMISSED',
        )
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()

    def test_claim_replaced_by_same_owner_during_credentials_is_fenced(self):
        def replace_claim():
            target = self.target()
            self.update(push_target_path(self.dispatch_id, target['targetId']),
                        claimGeneration=target['claimGeneration'] + 1)
        self.provider.during_fetch = replace_claim
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_no_post()
        self.assertEqual(self.target()['claimGeneration'], 2)
        self.assertEqual(self.target()['status'], TARGET_CLAIMED)

    def test_arbitrary_content_and_binding_are_rejected_before_credentials(self):
        outer = self

        class MutatingTransport:
            def send(self, request):
                content = replace(request.content, body='arbitrary patient details')
                return outer.transport.send(replace(request, content=content))

        self.assertEqual(self.sweep(transport=MutatingTransport()).targets_accepted, 0)
        self.assertEqual(self.provider.calls, 0)
        self.assert_no_post()
        self.assert_registration_active()

    def test_uncertain_http_holds_claim_and_does_not_retry(self):
        self.poster.error = FcmHttpCallError('uncertain')
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assertEqual(self.target()['status'], TARGET_CLAIMED)
        self.assertTrue(self.target()['uncertainPending'])
        self.assertEqual(self.sweep().targets_attempted, 0)
        self.assertEqual(len(self.poster.calls), 1)
        self.assert_registration_active()

    def test_invalid_argument_does_not_deactivate_registration(self):
        self.poster.response = FcmHttpResponse(400, json.dumps({'error': {
            'details': [{'errorCode': 'INVALID_ARGUMENT'}],
        }}).encode())
        self.assertEqual(self.sweep().targets_accepted, 0)
        self.assert_registration_active()

    def test_definitive_unregistered_deactivates_only_claimed_generation(self):
        self.poster.response = FcmHttpResponse(404, json.dumps({'error': {
            'details': [{'errorCode': 'UNREGISTERED'}],
        }}).encode())
        self.sweep()
        doc = self.storage.get(device_registration_path(
            CARETAKER, self.registration.registration_doc_id,
        ))
        self.assertFalse(doc.data['active'])

    def test_late_unregistered_does_not_deactivate_rotated_generation(self):
        self.poster.during_post = lambda: self.register('synthetic-new-generation-token')
        self.poster.response = FcmHttpResponse(404, json.dumps({'error': {
            'details': [{'errorCode': 'UNREGISTERED'}],
        }}).encode())
        self.sweep()
        self.assert_registration_active()

    def test_expiry_during_post_does_not_claim_remote_cancellation(self):
        self.poster.during_post = lambda: self.clock.advance(timedelta(seconds=300))
        self.assertEqual(self.sweep().targets_accepted, 1)
        self.assertEqual(len(self.poster.calls), 1)

    def test_no_active_registration_never_fetches_credentials(self):
        self.update(device_registration_path(
            CARETAKER, self.registration.registration_doc_id,
        ), active=False)
        self.assertEqual(self.sweep().targets_attempted, 0)
        self.assertEqual(self.provider.calls, 0)
        self.assert_no_post()

    def test_transport_errors_cannot_copy_secrets_into_worker_state(self):
        self.poster.error = RuntimeError(f'{_TOKEN} {_BEARER}')
        self.sweep()
        rendered = json.dumps(self.target())
        self.assertNotIn(_TOKEN, rendered)
        self.assertNotIn(_BEARER, rendered)
        self.assertTrue(self.target()['uncertainPending'])

    def test_bad_target_or_missing_policy_is_rejected_on_construction(self):
        for values in ({'project_id': 'wrong-project'},
                       {'endpoint': 'https://example.invalid/send'}, {'policy': None}):
            args = dict(storage=self.storage, project_id=FCM_PROJECT_ID,
                        endpoint=FCM_SEND_ENDPOINT, policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
                        claim_owner_id=_CLAIM_OWNER, token_provider=self.provider,
                        http_post=self.poster)
            args.update(values)
            with self.assertRaises(PublicationValidationError):
                FcmEmergencyAlertTransport(**args)
        self.assertEqual(self.provider.calls, 0)
        self.assert_no_post()


if __name__ == '__main__':
    unittest.main()
