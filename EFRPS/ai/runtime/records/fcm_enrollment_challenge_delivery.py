"""FCM data-message delivery for one enrollment challenge.

Acceptance means FCM accepted the send. It does not activate a registration
and it is not proof of receipt. Confirmation remains the only activation path.

The data map matches ``parseEnrollmentChallengeMessage``. The wire ``type``
remains ``efrps_enrollment_challenge``. There is no explicit version field.
Values are strings, as required by the FCM HTTP v1 ``Message.data`` map.
There is no ``notification`` title or body, so this send is not an emergency
alert and does not authorize navigation.

``android.ttl`` is the FCM duration form (a number of seconds ending in
``s``). Official AndroidConfig rounds that duration down to the nearest
second and defaults an omitted TTL to four weeks, so this adapter always
sends an explicit value derived from the challenge ``expires_at`` already
chosen at begin. It does not start a new lifetime when delivery starts.
"""

from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from typing import Any, Callable

from ai.runtime.records.caretaker_emergency_alert_push import (
    ANDROID_APPLICATION_ID,
    TRANSPORT_ACCEPTED,
    TRANSPORT_MALFORMED,
    TRANSPORT_RATE_LIMITED,
    TRANSPORT_TRANSIENT,
    TRANSPORT_UNCERTAIN,
    TRANSPORT_UNREGISTERED,
    parse_operational_utc,
    token_fingerprint,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fcm_http_v1 import (
    FCM_MAX_TTL_SECONDS,
    FCM_PROJECT_ID,
    FCM_SEND_ENDPOINT,
    FcmHttpV1Transport,
    FcmPostDeclined,
    assert_fcm_target,
    require_android_ttl,
)
from ai.runtime.records.production_registration_confirmation import (
    ChallengeDeliveryRequest,
    ChallengeDeliveryResult,
    DeliveryRejected,
    DeliveryUncertain,
)

ENROLLMENT_CHALLENGE_MESSAGE_TYPE = 'efrps_enrollment_challenge'
ENROLLMENT_CHALLENGE_DATA_KEYS = (
    'type',
    'projectId',
    'androidAppId',
    'ownerUid',
    'installationId',
    'enrollmentRequestId',
    'tokenFingerprint',
    'proof',
)
_SAFE_ID = re.compile(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$')
_SHA256_HEX = re.compile(r'^[a-f0-9]{64}$')
_PROOF = re.compile(r'^[A-Za-z0-9_-]{16,128}$')
_MAX_DATA_BYTES = 4096

_DEFINITE_REJECTION_KINDS = frozenset({
    TRANSPORT_MALFORMED,
    TRANSPORT_UNREGISTERED,
    TRANSPORT_RATE_LIMITED,
    TRANSPORT_TRANSIENT,
})


def build_enrollment_challenge_data(
    request: ChallengeDeliveryRequest,
) -> dict[str, str]:
    """String data map. The registration token is not a field."""
    fingerprint = token_fingerprint(request.registration_token)
    data = {
        'type': ENROLLMENT_CHALLENGE_MESSAGE_TYPE,
        'projectId': request.project_id,
        'androidAppId': request.android_app_id,
        'ownerUid': request.owner_uid,
        'installationId': request.installation_id,
        'enrollmentRequestId': request.enrollment_request_id,
        'tokenFingerprint': fingerprint,
        'proof': request.challenge,
    }
    _require_parser_data(data)
    encoded = json.dumps(data, separators=(',', ':')).encode('utf-8')
    if len(encoded) > _MAX_DATA_BYTES:
        raise DeliveryRejected('rejected')
    return data


def build_enrollment_challenge_fcm_body(
    request: ChallengeDeliveryRequest,
    *,
    android_ttl: str,
) -> bytes:
    """One data-only message. No notification, topic, or condition."""
    ttl = require_android_ttl(android_ttl)
    message = {
        'token': request.registration_token,
        'data': build_enrollment_challenge_data(request),
        'android': {
            'ttl': ttl,
            'priority': 'HIGH',
        },
    }
    if 'notification' in message:
        raise DeliveryRejected('rejected')
    return json.dumps({'message': message}, separators=(',', ':')).encode('utf-8')


def remaining_challenge_ttl(expires_at: str, now: datetime) -> str:
    """Floor the stored expiry to whole seconds. Do not extend it."""
    if not isinstance(now, datetime) or now.tzinfo is None:
        raise DeliveryRejected('rejected')
    try:
        expires = parse_operational_utc(expires_at, field='expiresAt')
    except PublicationValidationError:
        raise DeliveryRejected('rejected') from None
    remaining = (expires - now.astimezone(timezone.utc)).total_seconds()
    if remaining < 1:
        raise DeliveryRejected('rejected')
    seconds = int(remaining)
    if seconds > FCM_MAX_TTL_SECONDS:
        seconds = FCM_MAX_TTL_SECONDS
    return require_android_ttl(f'{seconds}s')


class FcmEnrollmentChallengeDelivery:
    """One FCM attempt per ``deliver`` call. Not wired into an entrypoint."""

    def __init__(
        self,
        *,
        project_id: str,
        endpoint: str,
        token_provider: Any,
        http_post: Any,
        clock: Callable[[], datetime] | None = None,
        monotonic: Callable[[], float] | None = None,
        credential_timeout_seconds: float = 10.0,
        http_timeout_seconds: float = 15.0,
    ) -> None:
        self._project_id = project_id
        self._endpoint = endpoint
        self._token_provider = token_provider
        self._http_post = http_post
        self._clock = clock or (lambda: datetime.now(timezone.utc))
        self._monotonic = monotonic
        self._credential_timeout_seconds = credential_timeout_seconds
        self._http_timeout_seconds = http_timeout_seconds

    def __repr__(self) -> str:
        return (
            'FcmEnrollmentChallengeDelivery('
            f'project_id={self._project_id!r}, endpoint=configured)'
        )

    def deliver(self, request: ChallengeDeliveryRequest) -> ChallengeDeliveryResult:
        try:
            assert_fcm_target(self._project_id, self._endpoint)
        except PublicationValidationError:
            raise DeliveryRejected('rejected') from None
        if self._project_id != FCM_PROJECT_ID or self._endpoint != FCM_SEND_ENDPOINT:
            raise DeliveryRejected('rejected')
        _require_request(request)
        initial_ttl = remaining_challenge_ttl(request.expires_at, self._clock())
        transport = FcmHttpV1Transport(
            project_id=self._project_id,
            endpoint=self._endpoint,
            android_ttl=initial_ttl,
            token_provider=self._token_provider,
            http_post=self._http_post,
            credential_timeout_seconds=self._credential_timeout_seconds,
            http_timeout_seconds=self._http_timeout_seconds,
            clock=self._clock,
            monotonic=self._monotonic,
        )

        def refresh_body() -> bytes:
            try:
                ttl = remaining_challenge_ttl(request.expires_at, self._clock())
            except DeliveryRejected as exc:
                raise FcmPostDeclined() from exc
            return build_enrollment_challenge_fcm_body(request, android_ttl=ttl)

        try:
            result = transport.send_prepared(
                body=build_enrollment_challenge_fcm_body(
                    request,
                    android_ttl=initial_ttl,
                ),
                registration_token=request.registration_token,
                before_post=refresh_body,
            )
        except Exception:
            raise DeliveryUncertain('uncertain') from None
        return _map_transport_result(
            result,
            proof=request.challenge,
            token=request.registration_token,
        )


def _map_transport_result(result: Any, *, proof: str, token: str) -> ChallengeDeliveryResult:
    kind = getattr(result, 'kind', None)
    detail = getattr(result, 'detail', None) or ''
    name = getattr(result, 'message_name', None) or ''
    leaked = (proof and proof in f'{detail}{name}') or (token and token in f'{detail}{name}')
    if leaked:
        raise DeliveryUncertain('uncertain')
    if kind == TRANSPORT_ACCEPTED:
        return ChallengeDeliveryResult(outcome='accepted')
    if kind == TRANSPORT_UNCERTAIN:
        raise DeliveryUncertain('uncertain')
    if kind in _DEFINITE_REJECTION_KINDS:
        raise DeliveryRejected('rejected')
    raise DeliveryUncertain('uncertain')


def _require_request(request: ChallengeDeliveryRequest) -> None:
    if not isinstance(request, ChallengeDeliveryRequest):
        raise DeliveryRejected('rejected')
    if request.project_id != FCM_PROJECT_ID:
        raise DeliveryRejected('rejected')
    if request.android_app_id != ANDROID_APPLICATION_ID:
        raise DeliveryRejected('rejected')
    if not isinstance(request.expires_at, str) or not request.expires_at:
        raise DeliveryRejected('rejected')
    try:
        build_enrollment_challenge_data(request)
    except DeliveryRejected:
        raise
    except Exception:
        raise DeliveryRejected('rejected') from None


def _require_parser_data(data: dict[str, str]) -> None:
    if tuple(data) != ENROLLMENT_CHALLENGE_DATA_KEYS:
        raise DeliveryRejected('rejected')
    if any(not isinstance(value, str) for value in data.values()):
        raise DeliveryRejected('rejected')
    if data['type'] != ENROLLMENT_CHALLENGE_MESSAGE_TYPE:
        raise DeliveryRejected('rejected')
    for key in (
        'projectId',
        'androidAppId',
        'ownerUid',
        'installationId',
        'enrollmentRequestId',
    ):
        if _SAFE_ID.fullmatch(data[key]) is None:
            raise DeliveryRejected('rejected')
    if _SHA256_HEX.fullmatch(data['tokenFingerprint']) is None:
        raise DeliveryRejected('rejected')
    if _PROOF.fullmatch(data['proof']) is None:
        raise DeliveryRejected('rejected')
    if data['projectId'] != FCM_PROJECT_ID:
        raise DeliveryRejected('rejected')
    if data['androidAppId'] != ANDROID_APPLICATION_ID:
        raise DeliveryRejected('rejected')
