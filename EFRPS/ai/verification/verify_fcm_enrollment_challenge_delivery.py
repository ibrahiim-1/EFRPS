"""FCM enrollment-challenge delivery with a scripted HTTP poster.

Evidence label: scripted_fcm_transport.
No Google request, no real credential, and no notification send.
"""

from __future__ import annotations

import json
import unittest
from collections.abc import Callable
from datetime import datetime, timedelta, timezone
from pathlib import Path

from ai.runtime.records.caretaker_emergency_alert_push import format_operational_utc
from ai.runtime.records.fcm_enrollment_challenge_delivery import (
    ENROLLMENT_CHALLENGE_DATA_KEYS,
    FcmEnrollmentChallengeDelivery,
    build_enrollment_challenge_data,
    build_enrollment_challenge_fcm_body,
    remaining_challenge_ttl,
)
from ai.runtime.records.fcm_http_v1 import (
    FCM_PROJECT_ID,
    FCM_SEND_ENDPOINT,
    FcmHttpCallError,
    FcmHttpResponse,
)
from ai.runtime.records.production_auth_verifier import VerifiedFirebaseIdentity
from ai.runtime.records.production_registration_confirmation import (
    TEST_ENROLLMENT_CHALLENGE_POLICY,
    ChallengeDeliveryRequest,
    DeliveryRejected,
    DeliveryUncertain,
    RegistrationConfirmationService,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp

EVIDENCE = 'scripted_fcm_transport'
APP = 'com.example.efrps_mobile'
UID = 'caretakerA'
INSTALL = 'install-1'
TOKEN = 'synthetic-registration-token'
PROOF = 'fixture-proof-value'
NOW = datetime(2026, 10, 18, 0, 0, tzinfo=timezone.utc)
FIXTURE = (
    Path(__file__).resolve().parent / 'fixtures' / 'enrollment_challenge_fcm_data.json'
)
ACCESS = 'ya29.synthetic-access-token-value'


class Clock:
    def __init__(self, moment: datetime) -> None:
        self.moment = moment

    def __call__(self) -> datetime:
        return self.moment


class ScriptedToken:
    def __init__(
        self,
        *,
        error: BaseException | None = None,
        on_fetch: Callable[[], None] | None = None,
    ) -> None:
        self.calls = 0
        self.error = error
        self.on_fetch = on_fetch

    def fetch_access_token(self, *, timeout_seconds: float) -> str:
        self.calls += 1
        if self.on_fetch is not None:
            self.on_fetch()
        if self.error is not None:
            raise self.error
        return ACCESS


class ScriptedPost:
    def __init__(self, response: FcmHttpResponse | BaseException) -> None:
        self.response = response
        self.calls: list[tuple[str, bytes, dict[str, str], float]] = []

    def __call__(self, url, body, headers, timeout):
        self.calls.append((url, body, dict(headers), timeout))
        if isinstance(self.response, BaseException):
            raise self.response
        return self.response


class Verifier:
    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        return VerifiedFirebaseIdentity(uid=UID)


def _request(**overrides) -> ChallengeDeliveryRequest:
    values = {
        'registration_token': TOKEN,
        'challenge': PROOF,
        'enrollment_request_id': 'enroll-1',
        'installation_id': INSTALL,
        'owner_uid': UID,
        'project_id': FCM_PROJECT_ID,
        'android_app_id': APP,
        'expires_at': format_operational_utc(NOW + timedelta(seconds=45, microseconds=900000)),
    }
    values.update(overrides)
    return ChallengeDeliveryRequest(**values)


def _accepted_body() -> bytes:
    name = f'projects/{FCM_PROJECT_ID}/messages/msg-1'
    return json.dumps({'name': name}).encode('utf-8')


def _error_body(code: str) -> bytes:
    return json.dumps({
        'error': {
            'details': [
                {'errorCode': code},
            ],
        },
    }).encode('utf-8')


class ChallengeDeliveryTests(unittest.TestCase):
    def test_payload_matches_the_flutter_parser_fixture(self) -> None:
        fixture = json.loads(FIXTURE.read_text(encoding='utf-8'))
        data = build_enrollment_challenge_data(_request(challenge=fixture['proof']))
        self.assertEqual(list(data), list(ENROLLMENT_CHALLENGE_DATA_KEYS))
        self.assertEqual(data, fixture)
        self.assertTrue(all(isinstance(value, str) for value in data.values()))
        body = json.loads(build_enrollment_challenge_fcm_body(
            _request(challenge=fixture['proof']),
            android_ttl='45s',
        ))
        message = body['message']
        self.assertEqual(set(message), {'token', 'data', 'android'})
        self.assertNotIn('notification', message)
        self.assertNotIn('notification', message['android'])
        self.assertEqual(message['data'], fixture)
        self.assertEqual(message['android']['ttl'], '45s')
        self.assertEqual(message['android']['priority'], 'HIGH')

    def test_ttl_uses_remaining_validity_and_expired_does_not_send(self) -> None:
        ttl = remaining_challenge_ttl(
            format_operational_utc(NOW + timedelta(seconds=45, microseconds=900000)),
            NOW,
        )
        self.assertEqual(ttl, '45s')
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        tokens = ScriptedToken()
        delivery = self._delivery(poster, tokens, clock=Clock(NOW))
        with self.assertRaises(DeliveryRejected) as caught:
            delivery.deliver(_request(
                expires_at=format_operational_utc(NOW - timedelta(seconds=1)),
            ))
        self.assertEqual(str(caught.exception), 'rejected')
        self.assertEqual(poster.calls, [])
        self.assertEqual(tokens.calls, 0)
        with self.assertRaises(DeliveryRejected):
            delivery.deliver(_request(
                expires_at=format_operational_utc(NOW + timedelta(milliseconds=400)),
            ))
        self.assertEqual(poster.calls, [])

    def test_credential_acquisition_that_crosses_expiry_does_not_post(self) -> None:
        clock = Clock(NOW)
        expires = format_operational_utc(NOW + timedelta(seconds=10))
        tokens = ScriptedToken(
            on_fetch=lambda: setattr(clock, 'moment', NOW + timedelta(seconds=11)),
        )
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        delivery = self._delivery(poster, tokens, clock=clock)
        with self.assertRaises(DeliveryRejected) as caught:
            delivery.deliver(_request(expires_at=expires))
        self.assertEqual(str(caught.exception), 'rejected')
        self.assertEqual(tokens.calls, 1)
        self.assertEqual(poster.calls, [])
        self.assertNotIn(PROOF, str(caught.exception))

    def test_ttl_after_credentials_uses_only_remaining_seconds(self) -> None:
        clock = Clock(NOW)
        expires = format_operational_utc(NOW + timedelta(seconds=30))
        tokens = ScriptedToken(
            on_fetch=lambda: setattr(clock, 'moment', NOW + timedelta(seconds=12)),
        )
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        delivery = self._delivery(poster, tokens, clock=clock)
        result = delivery.deliver(_request(expires_at=expires))
        self.assertEqual(result.outcome, 'accepted')
        self.assertEqual(tokens.calls, 1)
        self.assertEqual(len(poster.calls), 1)
        sent = json.loads(poster.calls[0][1])
        self.assertEqual(sent['message']['android']['ttl'], '18s')

    def test_less_than_one_second_after_credentials_does_not_post(self) -> None:
        clock = Clock(NOW)
        expires = format_operational_utc(NOW + timedelta(seconds=10))
        tokens = ScriptedToken(
            on_fetch=lambda: setattr(
                clock,
                'moment',
                NOW + timedelta(seconds=9, milliseconds=500),
            ),
        )
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        delivery = self._delivery(poster, tokens, clock=clock)
        with self.assertRaises(DeliveryRejected):
            delivery.deliver(_request(expires_at=expires))
        self.assertEqual(tokens.calls, 1)
        self.assertEqual(poster.calls, [])

    def test_expiry_after_the_post_starts_stays_uncertain(self) -> None:
        clock = Clock(NOW)
        expires = format_operational_utc(NOW + timedelta(seconds=10))

        class _ExpireDuringPost(ScriptedPost):
            def __call__(self, url, body, headers, timeout):
                clock.moment = NOW + timedelta(seconds=30)
                return super().__call__(url, body, headers, timeout)

        poster = _ExpireDuringPost(FcmHttpCallError('uncertain'))
        tokens = ScriptedToken()
        delivery = self._delivery(poster, tokens, clock=clock)
        with self.assertRaises(DeliveryUncertain) as caught:
            delivery.deliver(_request(expires_at=expires))
        self.assertEqual(str(caught.exception), 'uncertain')
        self.assertEqual(len(poster.calls), 1)
        self.assertNotIn(PROOF, str(caught.exception))

    def test_accepted_send_does_not_confirm_until_proof(self) -> None:
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        service, storage = self._service(poster)
        status, began = service.handle(
            'begin',
            id_token='good-token',
            body=self._begin_body(),
        )
        self.assertEqual(status, 200, began)
        self.assertEqual(began['status'], 'pending')
        self.assertIs(began['deliveryAccepted'], True)
        self.assertNotIn('proof', began)
        self.assertNotIn(PROOF, json.dumps(began))
        stored = storage.get(self._challenge_path(storage))
        self.assertIsNotNone(stored)
        self.assertNotIn(PROOF, json.dumps(stored.data))
        self.assertNotIn('challenge', stored.data)
        self.assertEqual(storage.list_documents(f'users/{UID}/deviceRegistrations'), [])
        self.assertEqual(len(poster.calls), 1)
        sent = json.loads(poster.calls[0][1])
        self.assertEqual(sent['message']['android']['ttl'], '30s')
        self.assertNotIn('notification', sent['message'])
        proof = sent['message']['data']['proof']
        rejected, _ = service.handle(
            'confirm',
            id_token='good-token',
            body=self._confirm_body('wrong-proof-value'),
        )
        self.assertEqual(rejected, 403)
        self.assertEqual(storage.list_documents(f'users/{UID}/deviceRegistrations'), [])
        confirmed, registration = service.handle(
            'confirm',
            id_token='good-token',
            body=self._confirm_body(proof),
        )
        self.assertEqual(confirmed, 200, registration)
        self.assertEqual(registration['bindingGeneration'], 1)
        self.assertIs(registration['duplicate'], False)
        self.assertEqual(len(poster.calls), 1)

    def test_unregistered_is_definite_and_lost_response_stays_uncertain(self) -> None:
        rejected_post = ScriptedPost(FcmHttpResponse(
            status=404,
            body=_error_body('UNREGISTERED'),
        ))
        service, storage = self._service(rejected_post)
        status, body = service.handle(
            'begin',
            id_token='good-token',
            body=self._begin_body(),
        )
        self.assertEqual((status, body['error']), (409, 'challenge_undelivered'))
        stored = storage.get(self._challenge_path(storage))
        self.assertEqual(stored.data['status'], 'delivery_rejected')
        self.assertEqual(len(rejected_post.calls), 1)

        lost = ScriptedPost(FcmHttpCallError('uncertain'))
        service, storage = self._service(lost)
        status, body = service.handle(
            'begin',
            id_token='good-token',
            body=self._begin_body(enrollmentRequestId='enroll-lost'),
        )
        self.assertEqual((status, body['error']), (409, 'challenge_uncertain'))
        stored = storage.get(self._challenge_path(storage, 'enroll-lost'))
        self.assertEqual(stored.data['status'], 'delivery_uncertain')
        proof = json.loads(lost.calls[0][1])['message']['data']['proof']
        confirmed, registration = service.handle(
            'confirm',
            id_token='good-token',
            body=self._confirm_body(proof, enrollmentRequestId='enroll-lost'),
        )
        self.assertEqual(confirmed, 200, registration)
        self.assertEqual(len(lost.calls), 1)

    def test_unavailable_is_one_definite_attempt(self) -> None:
        poster = ScriptedPost(FcmHttpResponse(status=503, body=_error_body('UNAVAILABLE')))
        delivery = self._delivery(poster, ScriptedToken(), clock=Clock(NOW))
        with self.assertRaises(DeliveryRejected):
            delivery.deliver(_request())
        self.assertEqual(len(poster.calls), 1)

    def test_project_and_endpoint_fail_before_credentials_or_network(self) -> None:
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        tokens = ScriptedToken()
        delivery = FcmEnrollmentChallengeDelivery(
            project_id='other-project',
            endpoint='https://example.invalid/messages:send',
            token_provider=tokens,
            http_post=poster,
            clock=Clock(NOW),
        )
        with self.assertRaises(DeliveryRejected) as caught:
            delivery.deliver(_request())
        self.assertEqual(str(caught.exception), 'rejected')
        self.assertEqual(tokens.calls, 0)
        self.assertEqual(poster.calls, [])
        self.assertNotIn(TOKEN, str(caught.exception))
        self.assertNotIn(PROOF, repr(delivery))

    def test_diagnostics_omit_proof_and_token(self) -> None:
        request = _request()
        rendered = repr(request)
        self.assertNotIn(TOKEN, rendered)
        self.assertNotIn(PROOF, rendered)
        self.assertIn('omitted', rendered)
        poster = ScriptedPost(FcmHttpResponse(status=200, body=_accepted_body()))
        tokens = ScriptedToken(error=RuntimeError(f'raw {TOKEN} {PROOF}'))
        delivery = self._delivery(poster, tokens, clock=Clock(NOW))
        with self.assertRaises(DeliveryRejected) as caught:
            delivery.deliver(request)
        text = f'{caught.exception} {caught.exception!r} {delivery!r}'
        self.assertNotIn(TOKEN, text)
        self.assertNotIn(PROOF, text)
        self.assertEqual(poster.calls, [])
        named = ScriptedPost(FcmHttpResponse(
            status=200,
            body=json.dumps({
                'name': f'projects/{FCM_PROJECT_ID}/messages/{PROOF}',
            }).encode('utf-8'),
        ))
        leak = self._delivery(named, ScriptedToken(), clock=Clock(NOW))
        with self.assertRaises(DeliveryUncertain) as uncertain:
            leak.deliver(request)
        self.assertNotIn(PROOF, str(uncertain.exception))
        self.assertNotIn(TOKEN, str(uncertain.exception))

    def test_notification_builder_still_includes_title_and_body(self) -> None:
        from ai.runtime.records.fcm_http_v1 import (
            FCM_TEST_NOTIFICATION_BODY,
            FCM_TEST_NOTIFICATION_TITLE,
            build_fcm_message_body,
            single_device_test_request,
        )

        message = json.loads(build_fcm_message_body(
            single_device_test_request(TOKEN),
            android_ttl='60s',
        ))['message']
        self.assertEqual(message['notification']['title'], FCM_TEST_NOTIFICATION_TITLE)
        self.assertEqual(message['notification']['body'], FCM_TEST_NOTIFICATION_BODY)
        self.assertEqual(message['android']['ttl'], '60s')

    def _delivery(self, poster, tokens, *, clock) -> FcmEnrollmentChallengeDelivery:
        return FcmEnrollmentChallengeDelivery(
            project_id=FCM_PROJECT_ID,
            endpoint=FCM_SEND_ENDPOINT,
            token_provider=tokens,
            http_post=poster,
            clock=clock,
        )

    def _service(self, poster):
        storage = InMemoryRecordStorage()
        storage.commit([WriteOp(
            path=f'users/{UID}',
            data={'role': 'caretaker', 'status': 'active', 'displayName': UID},
            require_absent=True,
        )])
        delivery = self._delivery(poster, ScriptedToken(), clock=Clock(NOW))
        service = RegistrationConfirmationService(
            verifier=Verifier(),
            storage=storage,
            delivery=delivery,
            policy=TEST_ENROLLMENT_CHALLENGE_POLICY,
            now=Clock(NOW),
        )
        return service, storage

    def _begin_body(self, **overrides) -> dict:
        body = {
            'ownerUid': UID,
            'projectId': FCM_PROJECT_ID,
            'androidAppId': APP,
            'installationId': INSTALL,
            'registrationToken': TOKEN,
            'enrollmentRequestId': 'enroll-1',
        }
        body.update(overrides)
        return body

    def _confirm_body(self, proof: str, **overrides) -> dict:
        body = self._begin_body(**overrides)
        body['proof'] = proof
        return body

    def _challenge_path(self, storage, request_id: str = 'enroll-1') -> str:
        from ai.runtime.records.production_registration_confirmation import (
            enrollment_challenge_path,
        )

        return enrollment_challenge_path(
            project_id=FCM_PROJECT_ID,
            owner_uid=UID,
            enrollment_request_id=request_id,
        )


if __name__ == '__main__':
    raise SystemExit(unittest.main())
