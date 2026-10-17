"""Registration confirmation with mocked identity and fake delivery.

Evidence label: mocked_identity_and_delivery.
These tests do not call Firebase Auth, FCM, or a Firestore emulator.
The test challenge policy is not the production policy.
"""

from __future__ import annotations

import json
import os
import unittest
from datetime import datetime, timedelta, timezone

from ai.runtime.records.caretaker_emergency_alert_push import (
    device_registration_path,
    registration_document_id,
    token_fingerprint,
    token_ownership_path,
    upsert_android_device_registration,
)
from ai.runtime.records.production_auth_verifier import (
    ProductionAuthRejected,
    VerifiedFirebaseIdentity,
)
from ai.runtime.records.production_registration_confirmation import (
    PRODUCTION_REGISTRATION_PROJECT_ID,
    PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
    TEST_ENROLLMENT_CHALLENGE_POLICY,
    ChallengeDeliveryRequest,
    EnrollmentChallengePolicy,
    FakeChallengeDelivery,
    RegistrationConfirmationService,
    compose_production_registration_confirmation,
    enrollment_admission_path,
    enrollment_challenge_path,
)
from ai.runtime.records.push_registration_bridge import (
    DEDICATED_AUTH_EMULATOR,
    DEDICATED_FIRESTORE_EMULATOR,
    DEDICATED_PROJECT_ID,
    DEFAULT_BRIDGE_PORT,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp

EVIDENCE = 'mocked_identity_and_delivery'
PROJECT = PRODUCTION_REGISTRATION_PROJECT_ID
APP = 'com.example.efrps_mobile'
UID = 'caretakerA'
OTHER = 'caretakerB'
INSTALL = 'install-1'
TOKEN = 'synthetic-registration-token'
NOW = datetime(2026, 10, 18, 0, 0, tzinfo=timezone.utc)


class Clock:
    def __init__(self, moment: datetime) -> None:
        self.moment = moment

    def __call__(self) -> datetime:
        return self.moment


class FakeVerifier:
    def __init__(self, uid: str = UID, *, code: str | None = None) -> None:
        self.uid = uid
        self.code = code

    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        if self.code:
            raise ProductionAuthRejected(self.code)
        if id_token != 'good-token':
            raise ProductionAuthRejected('unauthenticated')
        return VerifiedFirebaseIdentity(uid=self.uid)


class ConfirmationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.storage = InMemoryRecordStorage()
        self.delivery = FakeChallengeDelivery()
        self.clock = Clock(NOW)
        self.verifier = FakeVerifier()
        self.service = self._service()
        self._profile(UID)

    def _service(self, **kwargs) -> RegistrationConfirmationService:
        values = {
            'verifier': self.verifier,
            'storage': self.storage,
            'delivery': self.delivery,
            'policy': TEST_ENROLLMENT_CHALLENGE_POLICY,
            'now': self.clock,
        }
        values.update(kwargs)
        return RegistrationConfirmationService(**values)

    def _profile(self, uid: str, *, role: str = 'caretaker', status: str = 'active') -> None:
        path = f'users/{uid}'
        existing = self.storage.get(path)
        data = {'role': role, 'status': status, 'displayName': uid}
        if existing is None:
            self.storage.commit([WriteOp(path=path, data=data, require_absent=True)])
        else:
            self.storage.commit([
                WriteOp(path=path, data=data, expected_version=existing.version),
            ])

    def _body(self, **overrides) -> dict:
        body = {
            'projectId': PROJECT,
            'androidAppId': APP,
            'installationId': INSTALL,
            'registrationToken': TOKEN,
            'enrollmentRequestId': 'enroll-1',
        }
        body.update(overrides)
        return body

    def _begin(self, **overrides):
        return self.service.handle('begin', id_token='good-token', body=self._body(**overrides))

    def _secret(self) -> str:
        self.assertEqual(len(self.delivery.delivered), 1)
        return self.delivery.delivered[0].challenge

    def _confirm(self, proof: str, **overrides):
        body = self._body(**overrides)
        body['proof'] = proof
        return self.service.handle('confirm', id_token='good-token', body=body)

    def _challenge(self, request_id: str = 'enroll-1', uid: str = UID):
        return self.storage.get(enrollment_challenge_path(
            project_id=PROJECT,
            owner_uid=uid,
            enrollment_request_id=request_id,
        ))

    def _held(self, uid: str = UID) -> list[str]:
        stored = self.storage.get(enrollment_admission_path(
            project_id=PROJECT,
            owner_uid=uid,
        ))
        self.assertIsNotNone(stored)
        held = stored.data.get('heldRequestIds')
        self.assertIsInstance(held, list)
        return list(held)

    def _pending_ids(self) -> list[str]:
        found = []
        for _doc_id, stored in self.storage.list_documents('pushEnrollmentChallenges'):
            if stored.data.get('status') in ('pending', 'delivery_uncertain'):
                found.append(stored.data.get('enrollmentRequestId'))
        return sorted(item for item in found if item)

    def _registration(self, uid: str = UID, installation_id: str = INSTALL):
        doc_id = registration_document_id(
            project_id=PROJECT,
            owner_uid=uid,
            installation_id=installation_id,
        )
        return self.storage.get(device_registration_path(uid, doc_id))

    def test_policy_and_bridge_boundaries(self) -> None:
        self.assertEqual(EVIDENCE, 'mocked_identity_and_delivery')
        self.assertNotEqual(
            TEST_ENROLLMENT_CHALLENGE_POLICY,
            PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
        )
        self.assertEqual(TEST_ENROLLMENT_CHALLENGE_POLICY.name, 'test')
        self.assertEqual(PROPOSED_ENROLLMENT_CHALLENGE_POLICY.name, 'proposed_default')
        self.assertEqual(PROPOSED_ENROLLMENT_CHALLENGE_POLICY.lifetime_seconds, 300)
        self.assertEqual(PROPOSED_ENROLLMENT_CHALLENGE_POLICY.max_attempts, 5)
        self.assertEqual(PROPOSED_ENROLLMENT_CHALLENGE_POLICY.max_pending_per_owner, 3)
        self.assertEqual(DEDICATED_PROJECT_ID, 'demo-efrps-accounts')
        self.assertEqual(DEDICATED_AUTH_EMULATOR, '127.0.0.1:9260')
        self.assertEqual(DEDICATED_FIRESTORE_EMULATOR, '127.0.0.1:8260')
        self.assertEqual(DEFAULT_BRIDGE_PORT, 18260)

    def test_begin_hides_secret_and_ignores_body_owner_as_identity(self) -> None:
        status, body = self._begin(ownerUid='caretakerB')
        self.assertEqual(status, 403)
        self.assertEqual(body['error'], 'uid_mismatch')
        self.assertIsNone(self._challenge())

        status, body = self._begin()
        self.assertEqual(status, 200, body)
        secret = self._secret()
        encoded = json.dumps(body)
        self.assertNotIn(secret, encoded)
        self.assertNotIn('registrationToken', body)
        self.assertNotIn('challenge', body)
        self.assertEqual(body['policyName'], 'test')
        self.assertTrue(body['deliveryAccepted'])
        stored = self._challenge()
        self.assertIsNotNone(stored)
        self.assertNotIn(secret, json.dumps(stored.data))
        self.assertNotIn('registrationToken', stored.data)
        self.assertEqual(stored.data['challengeDigest'], body['challengeDigest'])
        self.assertNotEqual(stored.data['challengeDigest'], secret)
        delivered = self.delivery.delivered[0]
        self.assertIsInstance(delivered, ChallengeDeliveryRequest)
        self.assertEqual(delivered.registration_token, TOKEN)
        self.assertEqual(delivered.owner_uid, UID)

        status_code, status_body = self.service.handle(
            'status',
            id_token='good-token',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'enrollmentRequestId': 'enroll-1',
            },
        )
        self.assertEqual(status_code, 200)
        self.assertNotIn(secret, json.dumps(status_body))

    def test_successful_confirmation_then_exact_duplicate(self) -> None:
        self._begin()
        secret = self._secret()
        commits = self.storage.commit_count
        status, body = self._confirm(secret)
        self.assertEqual(status, 200, body)
        self.assertEqual(body['bindingGeneration'], 1)
        self.assertTrue(body['active'])
        self.assertFalse(body['duplicate'])
        self.assertNotIn(secret, json.dumps(body))
        self.assertNotIn('registrationToken', body)
        self.assertEqual(self._challenge().data['status'], 'confirmed')
        again, duplicate = self._confirm(secret)
        self.assertEqual(again, 200, duplicate)
        self.assertTrue(duplicate['duplicate'])
        self.assertEqual(duplicate['bindingGeneration'], 1)
        self.assertEqual(self.storage.commit_count, commits + 1)
        self.assertEqual(self._registration().data['bindingGeneration'], 1)
        self.assertTrue(self._registration().data['active'])

    def test_wrong_uid_request_installation_and_token(self) -> None:
        self._begin()
        secret = self._secret()
        other = self._service(verifier=FakeVerifier(OTHER))
        self._profile(OTHER)
        status, body = other.handle(
            'confirm',
            id_token='good-token',
            body={**self._body(), 'proof': secret, 'ownerUid': OTHER},
        )
        self.assertEqual((status, body['error']), (403, 'challenge_rejected'))
        self.assertIsNone(self._registration(OTHER))

        status, body = self._confirm(secret, enrollmentRequestId='other-request')
        self.assertEqual(body['error'], 'challenge_rejected')
        status, body = self._confirm(secret, installationId='install-2')
        self.assertEqual(body['error'], 'challenge_rejected')
        status, body = self._confirm(secret, registrationToken='other-token')
        self.assertEqual(body['error'], 'challenge_rejected')
        self.assertEqual(self._challenge().data['attemptCount'], 0)
        self.assertIsNone(self._registration())

    def test_expiry_wrong_proof_and_undelivered_never_activate(self) -> None:
        self._begin()
        secret = self._secret()
        status, body = self._confirm('not-the-secret-value')
        self.assertEqual((status, body['error']), (403, 'invalid_proof'))
        self.assertEqual(self._challenge().data['attemptCount'], 1)
        self.assertIsNone(self._registration())
        status, body = self._confirm('still-not-the-secret')
        self.assertEqual((status, body['error']), (403, 'challenge_exhausted'))
        status, body = self._confirm(secret)
        self.assertEqual(body['error'], 'challenge_exhausted')
        self.assertIsNone(self._registration())

        self.delivery = FakeChallengeDelivery()
        self.service = self._service()
        self._begin(enrollmentRequestId='enroll-expire')
        self.clock.moment = NOW + timedelta(seconds=30)
        status, body = self._confirm(self._secret(), enrollmentRequestId='enroll-expire')
        self.assertEqual(body['error'], 'challenge_expired')
        self.assertIsNone(self._registration())

        self.clock.moment = NOW
        self.delivery = FakeChallengeDelivery(rejected=True)
        self.service = self._service()
        status, body = self._begin(enrollmentRequestId='enroll-down')
        self.assertEqual(body['error'], 'challenge_undelivered')
        self.assertEqual(self._challenge('enroll-down').data['status'], 'delivery_rejected')
        self.assertFalse(self._challenge('enroll-down').data['deliveryAccepted'])
        self.assertIsNone(self._registration())
        self.assertNotIn('enroll-down', self._held())

    def _reset(self) -> None:
        self.storage = InMemoryRecordStorage()
        self.delivery = FakeChallengeDelivery()
        self.clock = Clock(NOW)
        self.verifier = FakeVerifier()
        self.service = self._service()
        self._profile(UID)

    def test_ownership_conflict_and_version_races(self) -> None:
        self._profile(OTHER)
        upsert_android_device_registration(
            self.storage,
            project_id=PROJECT,
            owner_uid=OTHER,
            installation_id='install-b',
            registration_token=TOKEN,
            now=NOW,
            allow_ownership_transfer=True,
        )
        self._begin()
        status, body = self._confirm(self._secret())
        self.assertEqual(body['error'], 'ownership_conflict')
        self.assertEqual(self._challenge().data['status'], 'pending')
        self.assertIsNone(self._registration())

        self._reset()
        self._begin(enrollmentRequestId='enroll-race', registrationToken='race-token')
        fingerprint = token_fingerprint('race-token')
        ownership = token_ownership_path(project_id=PROJECT, fingerprint=fingerprint)

        def steal(_ops) -> None:
            self.storage.fail_before_commit = None
            self.storage._docs[ownership] = {'ownerUid': OTHER, 'bindingGeneration': 1}
            self.storage._versions[ownership] = 5

        self.storage.fail_before_commit = steal
        status, body = self._confirm(self._secret(), enrollmentRequestId='enroll-race', registrationToken='race-token')
        self.assertEqual(body['error'], 'conflict')
        self.assertEqual(self._challenge('enroll-race').data['status'], 'pending')
        self.assertIsNone(self._registration())

        self._reset()
        self._begin(enrollmentRequestId='enroll-profile', registrationToken='profile-token')

        def change_profile(_ops) -> None:
            self.storage.fail_before_commit = None
            path = f'users/{UID}'
            self.storage._versions[path] = int(self.storage._versions[path]) + 1
            self.storage._docs[path]['role'] = 'patient'

        self.storage.fail_before_commit = change_profile
        status, body = self._confirm(
            self._secret(),
            enrollmentRequestId='enroll-profile',
            registrationToken='profile-token',
        )
        self.assertEqual(body['error'], 'conflict')
        self.assertEqual(self._challenge('enroll-profile').data['status'], 'pending')
        self.assertIsNone(self._registration())
        self.assertEqual(self.storage.get(f'users/{UID}').data['role'], 'patient')

    def test_replay_after_deactivation_or_replacement(self) -> None:
        self._begin()
        secret = self._secret()
        self._confirm(secret)
        status, body = self.service.handle(
            'deactivate',
            id_token='good-token',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': INSTALL,
                'bindingGeneration': 1,
            },
        )
        self.assertEqual(body['outcome'], 'deactivated')
        self.assertFalse(self._registration().data['active'])
        status, body = self._confirm(secret)
        self.assertEqual(body['error'], 'challenge_consumed')
        self.assertFalse(self._registration().data['active'])
        self.assertEqual(self._registration().data['bindingGeneration'], 1)

        self.delivery = FakeChallengeDelivery()
        self.service = self._service()
        self._profile(UID)
        self._begin(enrollmentRequestId='enroll-new', registrationToken='replacement-token')
        status, body = self._confirm(
            self._secret(),
            enrollmentRequestId='enroll-new',
            registrationToken='replacement-token',
        )
        self.assertEqual(body['bindingGeneration'], 2)
        status, body = self._confirm(secret)
        self.assertEqual(body['error'], 'challenge_consumed')
        self.assertEqual(self._registration().data['bindingGeneration'], 2)
        self.assertEqual(self._registration().data['registrationToken'], 'replacement-token')
        status, body = self.service.handle(
            'deactivate',
            id_token='good-token',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': INSTALL,
                'bindingGeneration': 1,
            },
        )
        self.assertEqual(body['outcome'], 'generation_mismatch')
        self.assertTrue(self._registration().data['active'])
        self.assertEqual(self._registration().data['bindingGeneration'], 2)

    def test_deactivate_after_profile_removal_and_cross_installation(self) -> None:
        self._begin()
        self._confirm(self._secret())
        self.storage._docs.pop(f'users/{UID}')
        self.storage._versions.pop(f'users/{UID}')
        status, body = self.service.handle(
            'deactivate',
            id_token='good-token',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': INSTALL,
                'bindingGeneration': 1,
            },
        )
        self.assertEqual(body['outcome'], 'deactivated')

        self._profile(UID)
        self.delivery = FakeChallengeDelivery()
        self.service = self._service()
        self._begin(enrollmentRequestId='enroll-a', registrationToken='shared-token', installationId='install-a')
        self._confirm(
            self._secret(),
            enrollmentRequestId='enroll-a',
            registrationToken='shared-token',
            installationId='install-a',
        )
        self.delivery = FakeChallengeDelivery()
        self.service = self._service()
        self._begin(enrollmentRequestId='enroll-b', registrationToken='shared-token', installationId='install-b')
        status, body = self._confirm(
            self._secret(),
            enrollmentRequestId='enroll-b',
            registrationToken='shared-token',
            installationId='install-b',
        )
        self.assertEqual(body['error'], 'ownership_conflict')
        self.assertTrue(self._registration(installation_id='install-a').data['active'])
        self.assertIsNone(self._registration(installation_id='install-b'))

    def test_pending_limit_and_same_request_does_not_mint_again(self) -> None:
        self._begin(enrollmentRequestId='enroll-1')
        self.delivery = FakeChallengeDelivery()
        self.service = self._service()
        self._begin(enrollmentRequestId='enroll-2', registrationToken='token-2')
        self.delivery = FakeChallengeDelivery()
        self.service = self._service()
        status, body = self._begin(enrollmentRequestId='enroll-3', registrationToken='token-3')
        self.assertEqual(body['error'], 'pending_limit')
        first = self.service.handle('begin', id_token='good-token', body=self._body())
        self.assertEqual(first[0], 200)
        self.assertEqual(len(self.delivery.delivered), 0)
        mismatch = self._begin(registrationToken='token-other')
        self.assertEqual(mismatch[1]['error'], 'enrollment_conflict')

    def test_profile_change_before_confirm_and_compose_rejects_emulator(self) -> None:
        self._begin()
        secret = self._secret()
        self._profile(UID, role='patient')
        status, body = self._confirm(secret)
        self.assertEqual(body['error'], 'profile_ineligible')
        self.assertEqual(self._challenge().data['status'], 'pending')
        self.assertIsNone(self._registration())

        previous = os.environ.get('FIREBASE_AUTH_EMULATOR_HOST')
        os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = '127.0.0.1:9260'
        try:
            with self.assertRaises(ProductionAuthRejected) as caught:
                compose_production_registration_confirmation(
                    credential=object(),
                    storage=self.storage,
                    delivery=self.delivery,
                    policy=PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
                    now=self.clock,
                )
            self.assertEqual(caught.exception.code, 'emulator_rejected')
        finally:
            if previous is None:
                os.environ.pop('FIREBASE_AUTH_EMULATOR_HOST', None)
            else:
                os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = previous

    def test_concurrent_begins_admit_one_slot(self) -> None:
        """Two begins with different request ids share one admission version."""
        cap = EnrollmentChallengePolicy(
            name='test',
            lifetime_seconds=30,
            max_attempts=2,
            max_pending_per_owner=1,
        )
        self.service = self._service(policy=cap)
        second: dict = {}

        def overlap(_ops) -> None:
            self.storage.fail_before_commit = None
            second['result'] = self.service.handle(
                'begin',
                id_token='good-token',
                body=self._body(
                    enrollmentRequestId='enroll-b',
                    registrationToken='token-b',
                ),
            )

        self.storage.fail_before_commit = overlap
        status, body = self._begin(
            enrollmentRequestId='enroll-a',
            registrationToken='token-a',
        )
        self.assertEqual(second['result'][0], 200, second['result'])
        self.assertEqual((status, body.get('error')), (429, 'pending_limit'))
        self.assertEqual(self._pending_ids(), ['enroll-b'])
        self.assertIsNone(self._challenge('enroll-a'))
        self.assertEqual(self._held(), ['enroll-b'])
        self.assertIsNone(self._registration())

    def test_expired_release_cannot_be_spent_twice(self) -> None:
        cap = EnrollmentChallengePolicy(
            name='test',
            lifetime_seconds=30,
            max_attempts=2,
            max_pending_per_owner=1,
        )
        self.service = self._service(policy=cap)
        self._begin(enrollmentRequestId='enroll-old', registrationToken='token-old')
        self.clock.moment = NOW + timedelta(seconds=30)
        second: dict = {}

        def overlap(_ops) -> None:
            self.storage.fail_before_commit = None
            second['result'] = self.service.handle(
                'begin',
                id_token='good-token',
                body=self._body(
                    enrollmentRequestId='enroll-b',
                    registrationToken='token-b',
                ),
            )

        self.storage.fail_before_commit = overlap
        status, body = self._begin(
            enrollmentRequestId='enroll-a',
            registrationToken='token-a',
        )
        self.assertEqual(second['result'][0], 200, second['result'])
        self.assertEqual(body.get('error'), 'pending_limit')
        self.assertEqual(status, 429)
        self.assertEqual(self._challenge('enroll-old').data['status'], 'expired')
        self.assertEqual(self._pending_ids(), ['enroll-b'])
        self.assertEqual(self._held(), ['enroll-b'])
        again, limited = self._begin(
            enrollmentRequestId='enroll-c',
            registrationToken='token-c',
        )
        self.assertEqual(limited.get('error'), 'pending_limit')
        self.assertEqual(again, 429)
        self.assertEqual(self._held(), ['enroll-b'])

    def test_stale_expiry_and_delayed_delivery_stay_confirmed(self) -> None:
        self._begin()
        secret = self._secret()
        observed = self._challenge()
        status, body = self._confirm(secret)
        self.assertEqual(status, 200, body)
        applied = self.service.apply_observed_transition(
            observed,
            new_status='expired',
        )
        self.assertFalse(applied)
        self.assertEqual(self._challenge().data['status'], 'confirmed')
        self.assertTrue(self._registration().data['active'])
        self.assertEqual(self._registration().data['bindingGeneration'], 1)
        self.assertEqual(self._held(), [])

        self._reset()

        class ConfirmDuringDelivery:
            def __init__(self) -> None:
                self.delivered: list[ChallengeDeliveryRequest] = []
                self.confirm_result = None

            def deliver(self, request: ChallengeDeliveryRequest) -> None:
                self.delivered.append(request)
                self.confirm_result = self.service.handle(
                    'confirm',
                    id_token='good-token',
                    body={
                        'projectId': PROJECT,
                        'androidAppId': APP,
                        'installationId': INSTALL,
                        'registrationToken': TOKEN,
                        'enrollmentRequestId': 'enroll-1',
                        'proof': request.challenge,
                    },
                )

        delivery = ConfirmDuringDelivery()
        self.delivery = delivery
        self.service = self._service()
        delivery.service = self.service
        status, body = self._begin()
        self.assertEqual(delivery.confirm_result[0], 200, delivery.confirm_result)
        self.assertEqual(delivery.confirm_result[1]['bindingGeneration'], 1)
        self.assertFalse(delivery.confirm_result[1]['duplicate'])
        self.assertEqual(status, 200, body)
        self.assertEqual(body['status'], 'confirmed')
        self.assertNotIn(delivery.delivered[0].challenge, json.dumps(body))
        self.assertEqual(self._challenge().data['status'], 'confirmed')
        self.assertEqual(self._registration().data['bindingGeneration'], 1)
        self.assertTrue(self._registration().data['active'])
        replay, replay_body = self._confirm(delivery.delivered[0].challenge)
        self.assertTrue(replay_body['duplicate'])
        self.assertEqual(replay, 200)
        self.assertEqual(self._registration().data['bindingGeneration'], 1)

    def test_uncertain_delivery_can_still_be_confirmed(self) -> None:
        self.delivery = FakeChallengeDelivery(interrupt=True)
        self.service = self._service()
        status, body = self._begin()
        self.assertEqual(body['error'], 'challenge_uncertain')
        self.assertEqual(status, 409)
        secret = self.delivery.delivered[0].challenge
        self.assertNotIn(secret, json.dumps(body))
        self.assertEqual(self._challenge().data['status'], 'delivery_uncertain')
        self.assertNotEqual(self._challenge().data['status'], 'delivery_rejected')
        self.assertIn('enroll-1', self._held())
        self.assertIsNone(self._registration())
        again, visible = self.service.handle(
            'begin',
            id_token='good-token',
            body=self._body(),
        )
        self.assertEqual(again, 200, visible)
        self.assertEqual(visible['status'], 'delivery_uncertain')
        self.assertNotIn(secret, json.dumps(visible))
        self.assertEqual(len(self.delivery.delivered), 1)
        confirmed, confirmed_body = self._confirm(secret)
        self.assertEqual(confirmed, 200, confirmed_body)
        self.assertEqual(confirmed_body['bindingGeneration'], 1)
        self.assertTrue(self._registration().data['active'])
        self.assertEqual(self._held(), [])

        self._reset()
        self._begin()
        self.assertIsNone(self._registration())
        self.assertTrue(self._challenge().data['deliveryAccepted'])

    def test_persisted_attempt_limit_survives_a_looser_policy(self) -> None:
        self._begin()
        secret = self._secret()
        self.assertEqual(self._challenge().data['maxAttempts'], 2)
        looser = EnrollmentChallengePolicy(
            name='test',
            lifetime_seconds=30,
            max_attempts=5,
            max_pending_per_owner=2,
        )
        self.service = self._service(policy=looser)
        status, body = self._confirm('not-the-secret-value')
        self.assertEqual(body['error'], 'invalid_proof')
        status, body = self._confirm('still-not-the-secret')
        self.assertEqual((status, body['error']), (403, 'challenge_exhausted'))
        self.assertEqual(self._challenge().data['maxAttempts'], 2)
        self.assertEqual(self._challenge().data['attemptCount'], 2)
        self.assertIsNone(self._registration())
        status, body = self._confirm(secret)
        self.assertEqual(body['error'], 'challenge_exhausted')

        self._reset()
        self._begin()
        stored = self._challenge()
        broken = dict(stored.data)
        broken['attemptCount'] = True
        broken['maxAttempts'] = '2'
        self.storage.commit([
            WriteOp(
                path=enrollment_challenge_path(
                    project_id=PROJECT,
                    owner_uid=UID,
                    enrollment_request_id='enroll-1',
                ),
                data=broken,
                expected_version=stored.version,
            ),
        ])
        status, body = self._confirm('not-the-secret-value')
        self.assertEqual((status, body['error']), (400, 'invalid_argument'))
        self.assertIs(self._challenge().data['attemptCount'], True)
        self.assertEqual(self._challenge().data['maxAttempts'], '2')
        self.assertIsNone(self._registration())


if __name__ == '__main__':
    unittest.main()
