"""Production-project registration confirmation. Not a live endpoint.

A verified caretaker must prove receipt of a device challenge before a new
FCM token becomes an active registration. Identity comes only from
``ProductionFirebaseIdTokenVerifier`` (or a test double with the same
``verify`` shape). ``ownerUid`` in the request body never establishes identity.

The secret challenge is delivered only through an injected
``ChallengeDelivery``. This slice's fake does not call FCM. An accepted FCM
send is not confirmation. This protocol proves that the submitted enrollment
received this challenge. It is not hardware attestation.

Future Flutter rule: the app may acknowledge only a challenge that matches
that app's locally pending enrollment, the current authenticated uid, the
installation id, and the client enrollment request id. It must not
acknowledge an arbitrary incoming challenge.

Pending challenge documents live at ``pushEnrollmentChallenges/{id}``.
Per-owner capacity lives at ``pushEnrollmentAdmission/{id}``. Both are apart
from clinical journals and dispatch plans. Direct client access is denied in
``backend/firestore.rules``. This module does not open a server, construct a
production Firestore client, or send a notification.

A transport accept is not confirmation. ``DeliveryRejected`` means the
transport definitely did not accept the challenge. Any other delivery
exception is ``delivery_uncertain``: the transport may already have accepted
it, and a later proof can still activate the registration. Confirmation
that arrives before ``deliver`` returns is valid when the proof matches.
Terminal states are not overwritten by a delayed delivery or expiry update.
"""

from __future__ import annotations

import hashlib
import hmac
import secrets
from copy import deepcopy
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Mapping, Protocol

from .caretaker_emergency_alert_push import (
    ANDROID_APPLICATION_ID,
    OwnershipTransferRejected,
    RegistrationConflict,
    deactivate_android_device_registration_outcome,
    device_registration_path,
    format_operational_utc,
    parse_operational_utc,
    push_identity_namespace,
    require_android_app_id,
    require_installation_id,
    stage_android_device_registration_writes,
    token_fingerprint,
    token_ownership_path,
    validate_android_registration_dict,
    _push_key,
)
from .errors import PublicationValidationError
from .identity import document_id_for
from .production_auth_verifier import (
    PRODUCTION_AUTH_PROJECT_ID,
    ProductionAuthRejected,
    VerifiedFirebaseIdentity,
)
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .validation import require_safe_patient_id

PRODUCTION_REGISTRATION_PROJECT_ID = PRODUCTION_AUTH_PROJECT_ID
CHALLENGE_COLLECTION = 'pushEnrollmentChallenges'
ADMISSION_COLLECTION = 'pushEnrollmentAdmission'
_OPEN_STATUSES = frozenset({'pending', 'delivery_uncertain'})
_TERMINAL_STATUSES = frozenset({
    'confirmed',
    'exhausted',
    'expired',
    'delivery_rejected',
})
_MAX_TOKEN_CHARS = 4096
_MIN_PROOF_CHARS = 16
_MAX_PROOF_CHARS = 128
_SECRET_BYTES = 32

_BEGIN_FIELDS = frozenset({
    'ownerUid',
    'projectId',
    'androidAppId',
    'installationId',
    'registrationToken',
    'enrollmentRequestId',
})
_STATUS_FIELDS = frozenset({
    'ownerUid',
    'projectId',
    'androidAppId',
    'enrollmentRequestId',
})
_CONFIRM_FIELDS = frozenset({
    'ownerUid',
    'projectId',
    'androidAppId',
    'installationId',
    'registrationToken',
    'enrollmentRequestId',
    'proof',
})
_DEACTIVATE_FIELDS = frozenset({
    'ownerUid',
    'projectId',
    'androidAppId',
    'installationId',
    'bindingGeneration',
})
_AUTH_CODES = frozenset({
    'unauthenticated',
    'expired',
    'revoked',
    'user_disabled',
    'user_not_found',
    'tenant_rejected',
    'emulator_rejected',
    'credential_unavailable',
    'credential_rejected',
    'certificate_unavailable',
    'revocation_unavailable',
    'project_rejected',
})
_FORBIDDEN_STORED_KEYS = frozenset({
    'challenge',
    'challengeSecret',
    'proof',
    'registrationToken',
    'idToken',
})


class RegistrationConfirmationRejected(Exception):
    """Sanitized handler failure. ``str(exc)`` is the stable code only."""

    def __init__(self, status: int, code: str) -> None:
        super().__init__(code)
        self.status = status
        self.code = code


@dataclass(frozen=True)
class EnrollmentChallengePolicy:
    """Bounds for challenge lifetime, failed proofs, and pending requests.

    ``name='test'`` is a harness policy. ``name='proposed_default'`` is a
    proposed enrollment default. Neither is an approved or deployed
    production policy. Callers must pass a policy explicitly.
    """

    name: str
    lifetime_seconds: int
    max_attempts: int
    max_pending_per_owner: int

    def __post_init__(self) -> None:
        if self.name not in ('test', 'proposed_default'):
            raise PublicationValidationError('Unknown enrollment challenge policy.')
        if not isinstance(self.lifetime_seconds, int) or isinstance(self.lifetime_seconds, bool):
            raise PublicationValidationError('lifetime_seconds must be an int.')
        if not 1 <= self.lifetime_seconds <= 3600:
            raise PublicationValidationError('lifetime_seconds is outside 1..3600.')
        if not isinstance(self.max_attempts, int) or isinstance(self.max_attempts, bool):
            raise PublicationValidationError('max_attempts must be an int.')
        if not 1 <= self.max_attempts <= 10:
            raise PublicationValidationError('max_attempts is outside 1..10.')
        if (
            not isinstance(self.max_pending_per_owner, int)
            or isinstance(self.max_pending_per_owner, bool)
        ):
            raise PublicationValidationError('max_pending_per_owner must be an int.')
        if not 1 <= self.max_pending_per_owner <= 10:
            raise PublicationValidationError('max_pending_per_owner is outside 1..10.')


# Harness only. Do not describe these numbers as the production policy.
TEST_ENROLLMENT_CHALLENGE_POLICY = EnrollmentChallengePolicy(
    name='test',
    lifetime_seconds=30,
    max_attempts=2,
    max_pending_per_owner=2,
)

# Proposed enrollment defaults. Not an approved or deployed production policy,
# and not selected unless a caller passes this object in.
PROPOSED_ENROLLMENT_CHALLENGE_POLICY = EnrollmentChallengePolicy(
    name='proposed_default',
    lifetime_seconds=300,
    max_attempts=5,
    max_pending_per_owner=3,
)


class DeliveryRejected(Exception):
    """The transport definitely did not accept the challenge."""


class DeliveryUncertain(Exception):
    """The transport may already have accepted the challenge."""


@dataclass(frozen=True)
class ChallengeDeliveryResult:
    """Explicit transport outcome. Acceptance is not registration confirmation."""

    outcome: str


@dataclass(frozen=True, repr=False)
class ChallengeDeliveryRequest:
    """Secret delivery for one submitted token. Not an HTTP response.

    ``expires_at`` is the challenge expiry already stored for this request.
    Delivery must not invent a new lifetime. ``repr`` omits the token and proof.
    """

    registration_token: str
    challenge: str
    enrollment_request_id: str
    installation_id: str
    owner_uid: str
    project_id: str
    android_app_id: str
    expires_at: str

    def __repr__(self) -> str:
        return (
            'ChallengeDeliveryRequest('
            f'enrollment_request_id={self.enrollment_request_id!r}, '
            f'installation_id={self.installation_id!r}, '
            f'owner_uid={self.owner_uid!r}, '
            f'project_id={self.project_id!r}, '
            f'expires_at={self.expires_at!r}, '
            'registration_token=omitted, challenge=omitted)'
        )


class ChallengeDelivery(Protocol):
    def deliver(self, request: ChallengeDeliveryRequest) -> ChallengeDeliveryResult | None:
        """Hand the secret to the submitted token.

        Return ``accepted`` when the transport accepted the send. Raise
        ``DeliveryRejected`` only when it definitely did not. Raise
        ``DeliveryUncertain`` or any other exception when the send may
        already have been accepted. Do not activate a registration.
        """


class FakeChallengeDelivery:
    """In-memory delivery double. Does not call FCM.

    ``rejected`` fails before the secret is recorded.
    ``interrupt`` records the secret and then raises ``DeliveryUncertain``.
    """

    def __init__(
        self,
        *,
        fail: BaseException | None = None,
        interrupt: bool = False,
        rejected: bool = False,
    ) -> None:
        self.delivered: list[ChallengeDeliveryRequest] = []
        self.fail = fail
        self.interrupt = interrupt
        self.rejected = rejected

    def deliver(self, request: ChallengeDeliveryRequest) -> ChallengeDeliveryResult:
        if self.rejected:
            raise DeliveryRejected('rejected')
        if self.fail is not None and not self.interrupt:
            raise DeliveryUncertain('uncertain')
        self.delivered.append(request)
        if self.interrupt or self.fail is not None:
            raise DeliveryUncertain('uncertain')
        return ChallengeDeliveryResult(outcome='accepted')


class IdentityVerifier(Protocol):
    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        ...


def compose_production_registration_confirmation(
    *,
    credential: Any,
    storage: RecordStorage,
    delivery: ChallengeDelivery,
    policy: EnrollmentChallengePolicy,
    now: Callable[[], datetime] | None = None,
) -> 'RegistrationConfirmationService':
    """Compose the real-project verifier. Does not build a storage client."""
    from .production_auth_verifier import ProductionFirebaseIdTokenVerifier

    verifier = ProductionFirebaseIdTokenVerifier(credential)
    return RegistrationConfirmationService(
        verifier=verifier,
        storage=storage,
        delivery=delivery,
        policy=policy,
        now=now,
    )


def enrollment_challenge_document_id(
    *,
    project_id: str,
    owner_uid: str,
    enrollment_request_id: str,
) -> str:
    owner_uid = require_safe_patient_id(owner_uid)
    enrollment_request_id = require_installation_id(enrollment_request_id)
    return document_id_for(
        push_identity_namespace(project_id),
        _push_key('enrollment_challenge', owner_uid, enrollment_request_id),
    )


def enrollment_challenge_path(
    *,
    project_id: str,
    owner_uid: str,
    enrollment_request_id: str,
) -> str:
    doc_id = enrollment_challenge_document_id(
        project_id=project_id,
        owner_uid=owner_uid,
        enrollment_request_id=enrollment_request_id,
    )
    return f'{CHALLENGE_COLLECTION}/{doc_id}'


def enrollment_admission_path(*, project_id: str, owner_uid: str) -> str:
    owner_uid = require_safe_patient_id(owner_uid)
    doc_id = document_id_for(
        push_identity_namespace(project_id),
        _push_key('enrollment_admission', owner_uid),
    )
    return f'{ADMISSION_COLLECTION}/{doc_id}'


def _transition_allowed(current: str, new_status: str) -> bool:
    if current == 'pending':
        return new_status in {
            'pending',
            'delivery_uncertain',
            'delivery_rejected',
            'expired',
            'exhausted',
            'confirmed',
        }
    if current == 'delivery_uncertain':
        return new_status in {
            'delivery_uncertain',
            'expired',
            'exhausted',
            'confirmed',
        }
    return False


def _validated_held(data: Mapping[str, Any]) -> list[str]:
    raw = data.get('heldRequestIds')
    if not isinstance(raw, list):
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    held: list[str] = []
    for item in raw:
        if type(item) is not str or not item or item in held:
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        held.append(item)
    return held


def _persisted_attempts(data: Mapping[str, Any]) -> tuple[int, int]:
    """Return the challenge's own counter and limit.

    Malformed values are rejected. They are not reset to zero, and the
    service's current policy is not consulted.
    """
    attempts = data.get('attemptCount')
    limit = data.get('maxAttempts')
    if type(attempts) is not int or attempts < 0:
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    if type(limit) is not int or not 1 <= limit <= 10:
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    return attempts, limit


def verified_enrollment_uid(verifier: IdentityVerifier, id_token: str) -> str:
    """Validate the verified identity before accessing owner-bound records."""
    if not isinstance(id_token, str) or not id_token.strip():
        raise RegistrationConfirmationRejected(401, 'unauthenticated')
    try:
        identity = verifier.verify(id_token)
    except ProductionAuthRejected as exc:
        code = exc.code if exc.code in _AUTH_CODES else 'unauthenticated'
        raise RegistrationConfirmationRejected(401, code) from None
    except RegistrationConfirmationRejected:
        raise
    except Exception:
        raise RegistrationConfirmationRejected(401, 'unauthenticated') from None
    uid = getattr(identity, 'uid', None)
    if not isinstance(uid, str) or not uid:
        raise RegistrationConfirmationRejected(401, 'unauthenticated')
    try:
        return require_safe_patient_id(uid)
    except PublicationValidationError:
        raise RegistrationConfirmationRejected(401, 'unauthenticated') from None


class RegistrationConfirmationService:
    """Begin, status, confirm, and exact-generation deactivate handlers."""

    def __init__(
        self,
        *,
        verifier: IdentityVerifier,
        storage: RecordStorage,
        delivery: ChallengeDelivery,
        policy: EnrollmentChallengePolicy,
        now: Callable[[], datetime] | None = None,
    ) -> None:
        if not isinstance(policy, EnrollmentChallengePolicy):
            raise PublicationValidationError('An explicit challenge policy is required.')
        self.verifier = verifier
        self.storage = storage
        self.delivery = delivery
        self.policy = policy
        self.now = now
        self.project_id = PRODUCTION_REGISTRATION_PROJECT_ID

    def handle(self, action: str, *, id_token: str, body: Any) -> tuple[int, dict[str, Any]]:
        """Request handler. No listening socket."""
        try:
            if action == 'begin':
                payload = self.begin(id_token=id_token, body=body)
            elif action == 'status':
                payload = self.status(id_token=id_token, body=body)
            elif action == 'confirm':
                payload = self.confirm(id_token=id_token, body=body)
            elif action == 'deactivate':
                payload = self.deactivate(id_token=id_token, body=body)
            else:
                raise RegistrationConfirmationRejected(404, 'not_found')
        except RegistrationConfirmationRejected as exc:
            return exc.status, {'error': exc.code}
        self._reject_if_secret_present(payload, secret='')
        return 200, payload

    def begin(self, *, id_token: str, body: Any) -> dict[str, Any]:
        uid = self._verified_uid(id_token)
        payload = _require_object(body, _BEGIN_FIELDS)
        self._require_binding(payload)
        _owner_must_match(payload, uid)
        profile = self._active_caretaker(uid)
        installation_id = _text(payload, 'installationId')
        token = _token(payload)
        request_id = _text(payload, 'enrollmentRequestId')
        fingerprint = token_fingerprint(token)
        path = enrollment_challenge_path(
            project_id=self.project_id,
            owner_uid=uid,
            enrollment_request_id=request_id,
        )
        existing = self.storage.get(path)
        if existing is not None:
            return self._existing_begin(
                existing,
                installation_id=installation_id,
                fingerprint=fingerprint,
                request_id=request_id,
            )
        secret = secrets.token_urlsafe(_SECRET_BYTES)
        now = self._clock()
        expires = now + timedelta(seconds=self.policy.lifetime_seconds)
        record = {
            'schemaVersion': 1,
            'policyName': self.policy.name,
            'projectId': self.project_id,
            'androidAppId': ANDROID_APPLICATION_ID,
            'ownerUid': uid,
            'installationId': installation_id,
            'enrollmentRequestId': request_id,
            'tokenFingerprint': fingerprint,
            'challengeDigest': _digest(secret),
            'status': 'pending',
            'deliveryAccepted': False,
            'attemptCount': 0,
            'maxAttempts': self.policy.max_attempts,
            'createdAt': format_operational_utc(now),
            'expiresAt': format_operational_utc(expires),
            'profileVersion': profile.version,
        }
        self._reject_stored_record(record, secret)
        self._admit_challenge(uid, request_id, path, record)
        outcome = self._deliver_outcome(ChallengeDeliveryRequest(
            registration_token=token,
            challenge=secret,
            enrollment_request_id=request_id,
            installation_id=installation_id,
            owner_uid=uid,
            project_id=self.project_id,
            android_app_id=ANDROID_APPLICATION_ID,
            expires_at=format_operational_utc(expires),
        ))
        self._note_delivery(uid, request_id, outcome)
        stored = self.storage.get(path)
        if stored is not None and str(stored.data.get('status') or '') == 'confirmed':
            public = _public_challenge(stored.data)
            self._reject_if_secret_present(public, secret)
            return public
        if outcome == 'rejected':
            raise RegistrationConfirmationRejected(409, 'challenge_undelivered')
        if outcome == 'uncertain':
            raise RegistrationConfirmationRejected(409, 'challenge_uncertain')
        if stored is None or stored.data.get('deliveryAccepted') is not True:
            raise RegistrationConfirmationRejected(409, 'challenge_uncertain')
        public = _public_challenge(stored.data)
        self._reject_if_secret_present(public, secret)
        return public

    def status(self, *, id_token: str, body: Any) -> dict[str, Any]:
        uid = self._verified_uid(id_token)
        payload = _require_object(body, _STATUS_FIELDS)
        self._require_binding(payload)
        _owner_must_match(payload, uid)
        request_id = _text(payload, 'enrollmentRequestId')
        stored = self._load_challenge(uid, request_id)
        public = _public_challenge(stored.data)
        return public

    def confirm(self, *, id_token: str, body: Any) -> dict[str, Any]:
        uid = self._verified_uid(id_token)
        payload = _require_object(body, _CONFIRM_FIELDS)
        self._require_binding(payload)
        _owner_must_match(payload, uid)
        profile = self._active_caretaker(uid)
        installation_id = _text(payload, 'installationId')
        token = _token(payload)
        request_id = _text(payload, 'enrollmentRequestId')
        proof = payload.get('proof')
        fingerprint = token_fingerprint(token)
        stored = self._load_challenge(uid, request_id)
        data = stored.data
        self._require_same_bindings(
            data,
            installation_id=installation_id,
            fingerprint=fingerprint,
            request_id=request_id,
            uid=uid,
        )
        status = str(data.get('status') or '')
        if status in _OPEN_STATUSES and self._expired(data):
            applied = self.apply_observed_transition(stored, new_status='expired')
            if applied:
                raise RegistrationConfirmationRejected(403, 'challenge_expired')
            fresh = self._load_challenge(uid, request_id)
            fresh_status = str(fresh.data.get('status') or '')
            if fresh_status == 'confirmed':
                return self._replay_or_duplicate(
                    fresh.data,
                    proof=proof,
                    uid=uid,
                    installation_id=installation_id,
                    fingerprint=fingerprint,
                    request_id=request_id,
                )
            if fresh_status == 'expired':
                raise RegistrationConfirmationRejected(403, 'challenge_expired')
            raise RegistrationConfirmationRejected(409, 'conflict')
        if status in ('expired',):
            raise RegistrationConfirmationRejected(403, 'challenge_expired')
        if status == 'confirmed':
            return self._replay_or_duplicate(
                data,
                proof=proof,
                uid=uid,
                installation_id=installation_id,
                fingerprint=fingerprint,
                request_id=request_id,
            )
        if status == 'exhausted':
            raise RegistrationConfirmationRejected(403, 'challenge_exhausted')
        if status == 'delivery_rejected':
            raise RegistrationConfirmationRejected(409, 'challenge_undelivered')
        if status not in _OPEN_STATUSES:
            raise RegistrationConfirmationRejected(403, 'challenge_rejected')
        if not _proof_matches(proof, str(data.get('challengeDigest') or '')):
            self._record_failed_proof(uid, request_id, stored)
            raise RegistrationConfirmationRejected(403, 'invalid_proof')
        now = self._clock()
        try:
            registration, reg_ops = stage_android_device_registration_writes(
                self.storage,
                project_id=self.project_id,
                owner_uid=uid,
                installation_id=installation_id,
                registration_token=token,
                android_app_id=ANDROID_APPLICATION_ID,
                now=now,
                allow_ownership_transfer=False,
            )
        except OwnershipTransferRejected:
            raise RegistrationConfirmationRejected(409, 'ownership_conflict') from None
        except RegistrationConflict:
            raise RegistrationConfirmationRejected(409, 'conflict') from None
        except PublicationValidationError:
            raise RegistrationConfirmationRejected(400, 'invalid_argument') from None
        if not _transition_allowed(status, 'confirmed'):
            raise RegistrationConfirmationRejected(409, 'conflict')
        consumed = dict(data)
        consumed['status'] = 'confirmed'
        consumed['confirmedAt'] = format_operational_utc(now)
        consumed['activatedBindingGeneration'] = registration.binding_generation
        consumed['registrationDocId'] = registration.registration_doc_id
        path = enrollment_challenge_path(
            project_id=self.project_id,
            owner_uid=uid,
            enrollment_request_id=request_id,
        )
        ops = [
            WriteOp(
                path=f'users/{uid}',
                data=deepcopy(profile.data),
                expected_version=profile.version,
            ),
            WriteOp(path=path, data=consumed, expected_version=stored.version),
            self._admission_update(uid, request_id, release=True),
            *reg_ops,
        ]
        self._reject_stored_record(consumed, secret='')
        try:
            self.storage.commit(ops)
        except PreconditionFailed:
            raise RegistrationConfirmationRejected(409, 'conflict') from None
        public = _public_registration(
            registration,
            enrollment_request_id=request_id,
            duplicate=False,
        )
        return public

    def deactivate(self, *, id_token: str, body: Any) -> dict[str, Any]:
        """Exact-generation cleanup for the authenticated owner.

        Profile removal or a role change does not block this. A newer binding
        generation is left in place. Token ownership is not released.
        """
        uid = self._verified_uid(id_token)
        payload = _require_object(body, _DEACTIVATE_FIELDS)
        self._require_binding(payload)
        _owner_must_match(payload, uid)
        installation_id = _text(payload, 'installationId')
        generation = payload.get('bindingGeneration')
        if isinstance(generation, bool) or not isinstance(generation, int):
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        try:
            outcome = deactivate_android_device_registration_outcome(
                self.storage,
                project_id=self.project_id,
                owner_uid=uid,
                installation_id=installation_id,
                binding_generation=generation,
                now=self._clock(),
            )
        except PublicationValidationError:
            raise RegistrationConfirmationRejected(400, 'invalid_argument') from None
        return {
            'deactivated': outcome in ('deactivated', 'already_inactive'),
            'outcome': outcome,
            'bindingGeneration': generation,
        }

    def _replay_or_duplicate(
        self,
        data: Mapping[str, Any],
        *,
        proof: Any,
        uid: str,
        installation_id: str,
        fingerprint: str,
        request_id: str,
    ) -> dict[str, Any]:
        if not _proof_matches(proof, str(data.get('challengeDigest') or '')):
            raise RegistrationConfirmationRejected(403, 'invalid_proof')
        generation = data.get('activatedBindingGeneration')
        reg_id = str(data.get('registrationDocId') or '')
        if not isinstance(generation, int) or isinstance(generation, bool) or not reg_id:
            raise RegistrationConfirmationRejected(409, 'challenge_consumed')
        path = device_registration_path(uid, reg_id)
        stored = self.storage.get(path)
        if stored is None:
            raise RegistrationConfirmationRejected(409, 'challenge_consumed')
        try:
            reg = validate_android_registration_dict(stored.data)
        except PublicationValidationError:
            raise RegistrationConfirmationRejected(409, 'challenge_consumed') from None
        if (
            not reg.active
            or reg.binding_generation != generation
            or reg.installation_id != installation_id
            or token_fingerprint(reg.registration_token) != fingerprint
            or reg.owner_uid != uid
        ):
            raise RegistrationConfirmationRejected(409, 'challenge_consumed')
        ownership = self.storage.get(
            token_ownership_path(project_id=self.project_id, fingerprint=fingerprint)
        )
        if ownership is None:
            raise RegistrationConfirmationRejected(409, 'challenge_consumed')
        if (
            str(ownership.data.get('ownerUid') or '') != uid
            or str(ownership.data.get('registrationDocId') or '') != reg.registration_doc_id
            or ownership.data.get('bindingGeneration') != generation
        ):
            raise RegistrationConfirmationRejected(409, 'challenge_consumed')
        return _public_registration(
            reg,
            enrollment_request_id=request_id,
            duplicate=True,
        )

    def _record_failed_proof(self, uid: str, request_id: str, stored) -> None:
        attempts, limit = _persisted_attempts(stored.data)
        path = enrollment_challenge_path(
            project_id=self.project_id,
            owner_uid=uid,
            enrollment_request_id=request_id,
        )
        updated = dict(stored.data)
        if attempts >= limit:
            updated['status'] = 'exhausted'
        else:
            updated['attemptCount'] = attempts + 1
            if updated['attemptCount'] >= limit:
                updated['status'] = 'exhausted'
        new_status = str(updated['status'])
        if not _transition_allowed(str(stored.data.get('status') or ''), new_status):
            raise RegistrationConfirmationRejected(409, 'conflict')
        ops = [WriteOp(path=path, data=updated, expected_version=stored.version)]
        if new_status == 'exhausted':
            ops.append(self._admission_update(uid, request_id, release=True))
        try:
            self.storage.commit(ops)
        except PreconditionFailed:
            raise RegistrationConfirmationRejected(409, 'conflict') from None
        if new_status == 'exhausted':
            raise RegistrationConfirmationRejected(403, 'challenge_exhausted')
        raise RegistrationConfirmationRejected(403, 'invalid_proof')

    def _existing_begin(
        self,
        stored,
        *,
        installation_id: str,
        fingerprint: str,
        request_id: str,
    ) -> dict[str, Any]:
        data = stored.data
        if (
            str(data.get('installationId') or '') != installation_id
            or str(data.get('tokenFingerprint') or '') != fingerprint
            or str(data.get('enrollmentRequestId') or '') != request_id
        ):
            raise RegistrationConfirmationRejected(409, 'enrollment_conflict')
        status = str(data.get('status') or '')
        if status in _OPEN_STATUSES and self._expired(data):
            self.apply_observed_transition(stored, new_status='expired')
            fresh = self.storage.get(enrollment_challenge_path(
                project_id=self.project_id,
                owner_uid=str(data.get('ownerUid') or ''),
                enrollment_request_id=request_id,
            ))
            if fresh is not None and str(fresh.data.get('status') or '') == 'confirmed':
                return _public_challenge(fresh.data)
            raise RegistrationConfirmationRejected(403, 'challenge_expired')
        if status == 'delivery_rejected':
            raise RegistrationConfirmationRejected(409, 'challenge_undelivered')
        if status in ('pending', 'delivery_uncertain', 'confirmed', 'exhausted', 'expired'):
            return _public_challenge(data)
        raise RegistrationConfirmationRejected(409, 'enrollment_conflict')

    def _admit_challenge(self, uid: str, request_id: str, path: str, record: Mapping[str, Any]) -> None:
        for _attempt in range(4):
            ops = self._stage_admission(uid, request_id, path, record)
            try:
                self.storage.commit(ops)
                return
            except PreconditionFailed:
                continue
        raise RegistrationConfirmationRejected(409, 'conflict')

    def _stage_admission(
        self,
        uid: str,
        request_id: str,
        path: str,
        record: Mapping[str, Any],
    ) -> list[WriteOp]:
        admission_path = enrollment_admission_path(
            project_id=self.project_id,
            owner_uid=uid,
        )
        admission = self.storage.get(admission_path)
        if admission is None:
            held: list[str] = []
        else:
            if str(admission.data.get('ownerUid') or '') != uid:
                raise RegistrationConfirmationRejected(409, 'conflict')
            if str(admission.data.get('projectId') or '') != self.project_id:
                raise RegistrationConfirmationRejected(409, 'conflict')
            held = _validated_held(admission.data)
        ops: list[WriteOp] = []
        kept: list[str] = []
        for held_id in held:
            if held_id == request_id:
                raise RegistrationConfirmationRejected(409, 'conflict')
            held_path = enrollment_challenge_path(
                project_id=self.project_id,
                owner_uid=uid,
                enrollment_request_id=held_id,
            )
            challenge = self.storage.get(held_path)
            if challenge is None:
                continue
            status = str(challenge.data.get('status') or '')
            if status in _TERMINAL_STATUSES:
                continue
            if status not in _OPEN_STATUSES:
                raise RegistrationConfirmationRejected(400, 'invalid_argument')
            if self._expired(challenge.data):
                expired = dict(challenge.data)
                expired['status'] = 'expired'
                ops.append(WriteOp(
                    path=held_path,
                    data=expired,
                    expected_version=challenge.version,
                ))
                continue
            kept.append(held_id)
        if len(kept) >= self.policy.max_pending_per_owner:
            raise RegistrationConfirmationRejected(429, 'pending_limit')
        kept.append(request_id)
        admission_data = {
            'schemaVersion': 1,
            'projectId': self.project_id,
            'ownerUid': uid,
            'heldRequestIds': kept,
        }
        if admission is None:
            ops.append(WriteOp(
                path=admission_path,
                data=admission_data,
                require_absent=True,
            ))
        else:
            ops.append(WriteOp(
                path=admission_path,
                data=admission_data,
                expected_version=admission.version,
            ))
        ops.append(WriteOp(path=path, data=dict(record), require_absent=True))
        return ops

    def _admission_update(self, uid: str, request_id: str, *, release: bool) -> WriteOp:
        path = enrollment_admission_path(project_id=self.project_id, owner_uid=uid)
        stored = self.storage.get(path)
        if stored is None:
            raise RegistrationConfirmationRejected(409, 'conflict')
        held = _validated_held(stored.data)
        updated = dict(stored.data)
        if release:
            updated['heldRequestIds'] = [item for item in held if item != request_id]
        else:
            updated['heldRequestIds'] = held
        return WriteOp(path=path, data=updated, expected_version=stored.version)

    def apply_observed_transition(self, observed, *, new_status: str) -> bool:
        """Commit one transition from this snapshot, or leave storage unchanged.

        A stale version fails the precondition and is not retried against a
        newer document. Confirmed, exhausted, expired, and rejected challenges
        therefore cannot be overwritten by a delayed expiry or delivery note.
        """
        data = observed.data
        current = str(data.get('status') or '')
        if not _transition_allowed(current, new_status):
            return False
        uid = str(data.get('ownerUid') or '')
        request_id = str(data.get('enrollmentRequestId') or '')
        path = enrollment_challenge_path(
            project_id=self.project_id,
            owner_uid=uid,
            enrollment_request_id=request_id,
        )
        updated = dict(data)
        updated['status'] = new_status
        self._reject_stored_record(updated, secret='')
        ops = [WriteOp(path=path, data=updated, expected_version=observed.version)]
        if new_status in _TERMINAL_STATUSES:
            ops.append(self._admission_update(uid, request_id, release=True))
        try:
            self.storage.commit(ops)
        except PreconditionFailed:
            return False
        return True

    def _deliver_outcome(self, request: ChallengeDeliveryRequest) -> str:
        try:
            result = self.delivery.deliver(request)
        except DeliveryRejected:
            return 'rejected'
        except Exception:
            return 'uncertain'
        if result is None:
            return 'accepted'
        if not isinstance(result, ChallengeDeliveryResult):
            return 'uncertain'
        if result.outcome not in ('accepted', 'rejected', 'uncertain'):
            return 'uncertain'
        return result.outcome

    def _note_delivery(self, uid: str, request_id: str, outcome: str) -> None:
        path = enrollment_challenge_path(
            project_id=self.project_id,
            owner_uid=uid,
            enrollment_request_id=request_id,
        )
        for _attempt in range(2):
            stored = self.storage.get(path)
            if stored is None:
                raise RegistrationConfirmationRejected(409, 'conflict')
            status = str(stored.data.get('status') or '')
            if status in _TERMINAL_STATUSES:
                return
            if outcome == 'accepted' and status == 'pending':
                updated = dict(stored.data)
                updated['deliveryAccepted'] = True
                try:
                    self.storage.commit([
                        WriteOp(path=path, data=updated, expected_version=stored.version),
                    ])
                    return
                except PreconditionFailed:
                    continue
            if outcome == 'rejected' and status == 'pending':
                if self.apply_observed_transition(stored, new_status='delivery_rejected'):
                    return
                continue
            if outcome == 'uncertain' and status == 'pending':
                if self.apply_observed_transition(stored, new_status='delivery_uncertain'):
                    return
                continue
            return
        raise RegistrationConfirmationRejected(409, 'conflict')

    def _load_challenge(self, uid: str, request_id: str):
        path = enrollment_challenge_path(
            project_id=self.project_id,
            owner_uid=uid,
            enrollment_request_id=request_id,
        )
        stored = self.storage.get(path)
        if stored is None:
            raise RegistrationConfirmationRejected(403, 'challenge_rejected')
        if str(stored.data.get('ownerUid') or '') != uid:
            raise RegistrationConfirmationRejected(403, 'challenge_rejected')
        return stored

    def _require_same_bindings(
        self,
        data: Mapping[str, Any],
        *,
        installation_id: str,
        fingerprint: str,
        request_id: str,
        uid: str,
    ) -> None:
        if (
            str(data.get('ownerUid') or '') != uid
            or str(data.get('projectId') or '') != self.project_id
            or str(data.get('androidAppId') or '') != ANDROID_APPLICATION_ID
            or str(data.get('installationId') or '') != installation_id
            or str(data.get('enrollmentRequestId') or '') != request_id
            or str(data.get('tokenFingerprint') or '') != fingerprint
        ):
            raise RegistrationConfirmationRejected(403, 'challenge_rejected')

    def _expired(self, data: Mapping[str, Any]) -> bool:
        raw = data.get('expiresAt')
        if not isinstance(raw, str):
            return True
        try:
            expires = parse_operational_utc(raw, field='expiresAt')
        except PublicationValidationError:
            return True
        return self._clock() >= expires

    def _active_caretaker(self, uid: str):
        stored = self.storage.get(f'users/{uid}')
        if stored is None:
            raise RegistrationConfirmationRejected(403, 'profile_ineligible')
        if stored.data.get('role') != 'caretaker' or stored.data.get('status') != 'active':
            raise RegistrationConfirmationRejected(403, 'profile_ineligible')
        return stored

    def _verified_uid(self, id_token: str) -> str:
        return verified_enrollment_uid(self.verifier, id_token)

    def _require_binding(self, payload: Mapping[str, Any]) -> None:
        if payload.get('projectId') != self.project_id:
            raise RegistrationConfirmationRejected(400, 'project_mismatch')
        if payload.get('androidAppId') != ANDROID_APPLICATION_ID:
            raise RegistrationConfirmationRejected(400, 'app_mismatch')

    def _clock(self) -> datetime:
        if self.now is not None:
            value = self.now()
        else:
            value = datetime.now(timezone.utc)
        if not isinstance(value, datetime) or value.tzinfo is None:
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        return value.astimezone(timezone.utc)

    def _reject_stored_record(self, record: Mapping[str, Any], secret: str) -> None:
        if _FORBIDDEN_STORED_KEYS.intersection(record):
            raise RegistrationConfirmationRejected(500, 'invalid_argument')
        self._reject_if_secret_present(record, secret)

    def _reject_if_secret_present(self, value: Any, secret: str) -> None:
        if not secret:
            return
        if isinstance(value, str) and secret in value:
            raise RegistrationConfirmationRejected(500, 'invalid_argument')
        if isinstance(value, Mapping):
            for item in value.values():
                self._reject_if_secret_present(item, secret)
        if isinstance(value, (list, tuple)):
            for item in value:
                self._reject_if_secret_present(item, secret)


def _digest(secret: str) -> str:
    return hashlib.sha256(secret.encode('utf-8')).hexdigest()


def _proof_matches(proof: Any, digest: str) -> bool:
    if not isinstance(proof, str) or not _MIN_PROOF_CHARS <= len(proof) <= _MAX_PROOF_CHARS:
        return False
    if len(digest) != 64:
        return False
    return hmac.compare_digest(_digest(proof), digest)


def _require_object(body: Any, allowed: frozenset[str]) -> dict[str, Any]:
    if not isinstance(body, dict):
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    extra = set(body) - allowed
    if extra:
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    return body


def _owner_must_match(payload: Mapping[str, Any], uid: str) -> None:
    if 'ownerUid' not in payload:
        return
    if payload.get('ownerUid') != uid:
        raise RegistrationConfirmationRejected(403, 'uid_mismatch')


def _text(payload: Mapping[str, Any], field: str) -> str:
    value = payload.get(field)
    if not isinstance(value, str):
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    try:
        return require_installation_id(value)
    except PublicationValidationError:
        raise RegistrationConfirmationRejected(400, 'invalid_argument') from None


def _token(payload: Mapping[str, Any]) -> str:
    token = payload.get('registrationToken')
    if not isinstance(token, str) or not token.strip() or len(token) > _MAX_TOKEN_CHARS:
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    if token != token.strip():
        raise RegistrationConfirmationRejected(400, 'invalid_argument')
    return token


def _public_challenge(data: Mapping[str, Any]) -> dict[str, Any]:
    return {
        'enrollmentRequestId': data.get('enrollmentRequestId'),
        'status': data.get('status'),
        'projectId': data.get('projectId'),
        'androidAppId': data.get('androidAppId'),
        'ownerUid': data.get('ownerUid'),
        'installationId': data.get('installationId'),
        'tokenFingerprint': data.get('tokenFingerprint'),
        'challengeDigest': data.get('challengeDigest'),
        'expiresAt': data.get('expiresAt'),
        'attemptCount': data.get('attemptCount'),
        'deliveryAccepted': data.get('deliveryAccepted') is True,
        'policyName': data.get('policyName'),
    }


def _public_registration(record, *, enrollment_request_id: str, duplicate: bool) -> dict[str, Any]:
    return {
        'registrationDocId': record.registration_doc_id,
        'ownerUid': record.owner_uid,
        'projectId': record.project_id,
        'androidAppId': record.android_app_id,
        'installationId': record.installation_id,
        'bindingGeneration': record.binding_generation,
        'active': record.active,
        'enrollmentRequestId': enrollment_request_id,
        'duplicate': duplicate,
    }


# Keep the imported app-id helper used so a mismatched constant fails closed.
require_android_app_id(ANDROID_APPLICATION_ID)
