"""Caretaker emergency alert push — Slice A (dispatch foundation).

Trusted-side planning, registration contracts, fake transport, and an
**explicitly invoked** push sweep. Does **not** send real FCM, load
credentials, open HTTP, or depend on Firebase Admin.

Clinical journals, inbox alert publication, and fall-response processing are
never modified by this module. FCM acceptance (even via the fake transport)
means transport-accepted only — never delivered, viewed, acknowledged, or
help dispatched.

Stable hashed ids are collision-safe within a project scope; they do **not**
make FCM idempotent. Uncertain transport results may later accept again
(duplicate display possible).

Future tap contract (Slice B+): payload ids alone never authorize navigation.
The client must freshly verify Auth session, Ready Caretaker grant for the
exact ``linkId``, and a matching authorized alert before opening incident
detail.
"""

from __future__ import annotations

import hashlib
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Iterable, Mapping, Protocol

from .caretaker_emergency_alerts import (
    ALERT_STATUS_CREATED,
    emergency_alert_path,
    validate_alert_created_at,
)
from .errors import PublicationValidationError
from .fall_response import (
    JOURNAL_COMPLETED,
    FixedClock,
    PublicationJournal,
    PublicationJournalStore,
    require_safe_document_id,
)
from .identity import document_id_for
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .validation import require_safe_patient_id

PUSH_SCHEMA_VERSION = 1
PLATFORM_ANDROID = 'android'
ANDROID_APPLICATION_ID = 'com.example.efrps_mobile'

# Generic lock-screen copy (no patient / clinical identifiers).
GENERIC_NOTIFICATION_TITLE = 'Emergency alert'
GENERIC_NOTIFICATION_BODY = 'Open the app to review an alert.'

# Plan-level statuses
PLAN_STATUS_OPEN = 'open'
PLAN_STATUS_SKIPPED_NO_REGISTRATION = 'skipped_no_registration'
PLAN_STATUS_ACCESS_REVOKED = 'access_revoked'
PLAN_STATUS_EXPIRED = 'expired'
PLAN_STATUS_COMPLETED = 'completed'  # all locked targets accepted
PLAN_STATUS_COMPLETED_PARTIAL = 'completed_partial'  # ≥1 accepted; rest terminal
PLAN_STATUS_FAILED = 'failed'  # all locked targets terminal; zero accepted

PLAN_TERMINAL_STATUSES = frozenset(
    {
        PLAN_STATUS_SKIPPED_NO_REGISTRATION,
        PLAN_STATUS_ACCESS_REVOKED,
        PLAN_STATUS_EXPIRED,
        PLAN_STATUS_COMPLETED,
        PLAN_STATUS_COMPLETED_PARTIAL,
        PLAN_STATUS_FAILED,
    }
)

# Per-registration target statuses
TARGET_PENDING = 'pending'
TARGET_CLAIMED = 'claimed'
TARGET_ACCEPTED = 'accepted'
TARGET_FAILED_RETRYABLE = 'failed_retryable'
TARGET_FAILED_PERMANENT = 'failed_permanent'
TARGET_REGISTRATION_INVALID = 'registration_invalid'
TARGET_EXPIRED = 'expired'
TARGET_ACCESS_REVOKED = 'access_revoked'

TARGET_TERMINAL_STATUSES = frozenset(
    {
        TARGET_ACCEPTED,
        TARGET_FAILED_PERMANENT,
        TARGET_REGISTRATION_INVALID,
        TARGET_EXPIRED,
        TARGET_ACCESS_REVOKED,
    }
)

# Fake / typed transport outcomes
TRANSPORT_ACCEPTED = 'accepted'
TRANSPORT_TRANSIENT = 'transient'
TRANSPORT_RATE_LIMITED = 'rate_limited'
TRANSPORT_UNREGISTERED = 'unregistered'
TRANSPORT_MALFORMED = 'malformed'
TRANSPORT_UNCERTAIN = 'uncertain'

# Excluded-target reasons (reported; never silent full fan-out)
EXCLUDE_CAP_EXCEEDED = 'cap_exceeded'

_RS = '\x1f'


# ---------------------------------------------------------------------------
# Policy (explicit; TEST defaults are labeled, not production emergency policy)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class PushDispatchPolicy:
    """Explicit push dispatch bounds.

    ``label`` must identify the policy. Values in
    :data:`TEST_ONLY_PUSH_DISPATCH_POLICY` are **TEST defaults only** — not
    approved production emergency policy.
    """

    ttl: timedelta
    max_attempts_per_target: int
    max_registrations: int
    claim_lease: timedelta
    base_retry_delay: timedelta
    label: str


# TEST defaults only — not approved production emergency policy.
TEST_ONLY_PUSH_DISPATCH_POLICY = PushDispatchPolicy(
    ttl=timedelta(seconds=300),
    max_attempts_per_target=8,
    max_registrations=5,
    claim_lease=timedelta(seconds=30),
    base_retry_delay=timedelta(seconds=1),
    label='TEST_ONLY_DEFAULTS',
)


def require_push_dispatch_policy(
    policy: PushDispatchPolicy | None,
) -> PushDispatchPolicy:
    if policy is None:
        raise PublicationValidationError(
            'push_dispatch_policy is required. No production emergency push '
            'policy is established; pass an explicit PushDispatchPolicy '
            '(tests may use TEST_ONLY_PUSH_DISPATCH_POLICY).'
        )
    if not isinstance(policy, PushDispatchPolicy):
        raise PublicationValidationError('push_dispatch_policy has invalid type.')
    if not str(policy.label or '').strip():
        raise PublicationValidationError('push_dispatch_policy.label is required.')
    if policy.ttl.total_seconds() <= 0:
        raise PublicationValidationError('push_dispatch_policy.ttl must be positive.')
    if policy.max_attempts_per_target < 1:
        raise PublicationValidationError(
            'push_dispatch_policy.max_attempts_per_target must be >= 1.'
        )
    if policy.max_registrations < 1:
        raise PublicationValidationError(
            'push_dispatch_policy.max_registrations must be >= 1.'
        )
    if policy.claim_lease.total_seconds() <= 0:
        raise PublicationValidationError(
            'push_dispatch_policy.claim_lease must be positive.'
        )
    if policy.base_retry_delay.total_seconds() < 0:
        raise PublicationValidationError(
            'push_dispatch_policy.base_retry_delay must be >= 0.'
        )
    return policy


# ---------------------------------------------------------------------------
# Identity helpers (hashed; project-scoped; no underscore concatenation)
# ---------------------------------------------------------------------------


def require_project_id(project_id: str) -> str:
    project_id = str(project_id or '').strip()
    if not project_id:
        raise PublicationValidationError('project_id is required.')
    if '\0' in project_id or _RS in project_id:
        raise PublicationValidationError('project_id contains forbidden separators.')
    return require_safe_document_id(project_id, field='project_id')


def require_android_app_id(android_app_id: str) -> str:
    android_app_id = str(android_app_id or '').strip()
    if android_app_id != ANDROID_APPLICATION_ID:
        raise PublicationValidationError(
            f'android_app_id must be {ANDROID_APPLICATION_ID!r} for this slice.'
        )
    return android_app_id


def require_installation_id(installation_id: str) -> str:
    return require_safe_document_id(
        installation_id, field='installationId'
    )


def push_identity_namespace(project_id: str) -> str:
    return f'efrps_push:{require_project_id(project_id)}'


def _push_key(*parts: str) -> str:
    cleaned: list[str] = []
    for part in parts:
        text = str(part)
        if not text or '\0' in text or _RS in text:
            raise PublicationValidationError(
                'Push identity parts must be non-empty and free of separators.'
            )
        cleaned.append(text)
    return _RS.join(cleaned)


def registration_document_id(
    *,
    project_id: str,
    owner_uid: str,
    installation_id: str,
) -> str:
    owner_uid = require_safe_patient_id(owner_uid)
    installation_id = require_installation_id(installation_id)
    return document_id_for(
        push_identity_namespace(project_id),
        _push_key('registration', owner_uid, installation_id),
    )


def push_dispatch_document_id(
    *,
    project_id: str,
    link_id: str,
    fall_document_id: str,
) -> str:
    link_id = require_safe_document_id(link_id, field='linkId')
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return document_id_for(
        push_identity_namespace(project_id),
        _push_key('dispatch', link_id, fall_document_id),
    )


def push_target_document_id(
    *,
    project_id: str,
    push_dispatch_id: str,
    registration_doc_id: str,
) -> str:
    push_dispatch_id = require_safe_document_id(
        push_dispatch_id, field='pushDispatchId'
    )
    registration_doc_id = require_safe_document_id(
        registration_doc_id, field='registrationDocId'
    )
    return document_id_for(
        push_identity_namespace(project_id),
        _push_key('target', push_dispatch_id, registration_doc_id),
    )


def token_fingerprint(registration_token: str) -> str:
    token = str(registration_token or '')
    if not token:
        raise PublicationValidationError('registrationToken is required.')
    return hashlib.sha256(token.encode('utf-8')).hexdigest()


def token_ownership_document_id(*, project_id: str, fingerprint: str) -> str:
    fingerprint = str(fingerprint or '').strip().lower()
    if len(fingerprint) != 64 or any(c not in '0123456789abcdef' for c in fingerprint):
        raise PublicationValidationError('token fingerprint must be sha256 hex.')
    return document_id_for(
        push_identity_namespace(project_id),
        _push_key('token_ownership', fingerprint),
    )


def device_registration_path(owner_uid: str, registration_doc_id: str) -> str:
    owner_uid = require_safe_patient_id(owner_uid)
    registration_doc_id = require_safe_document_id(
        registration_doc_id, field='registrationDocId'
    )
    return f'users/{owner_uid}/deviceRegistrations/{registration_doc_id}'


def token_ownership_path(*, project_id: str, fingerprint: str) -> str:
    oid = token_ownership_document_id(project_id=project_id, fingerprint=fingerprint)
    return f'pushTokenOwnership/{oid}'


def push_dispatch_path(push_dispatch_id: str) -> str:
    push_dispatch_id = require_safe_document_id(
        push_dispatch_id, field='pushDispatchId'
    )
    return f'pushDispatches/{push_dispatch_id}'


def push_targets_collection_path(push_dispatch_id: str) -> str:
    return f'{push_dispatch_path(push_dispatch_id)}/targets'


def push_target_path(push_dispatch_id: str, target_id: str) -> str:
    target_id = require_safe_document_id(target_id, field='targetId')
    return f'{push_targets_collection_path(push_dispatch_id)}/{target_id}'


def parse_operational_utc(text: str, *, field: str) -> datetime:
    validated = validate_alert_created_at(str(text), field=field)
    return datetime.strptime(validated, '%Y-%m-%dT%H:%M:%S.%fZ').replace(
        tzinfo=timezone.utc
    )


def format_operational_utc(value: datetime) -> str:
    if not isinstance(value, datetime):
        raise PublicationValidationError('operational timestamp must be datetime.')
    if value.tzinfo is None:
        raise PublicationValidationError('operational timestamp must be timezone-aware.')
    utc = value.astimezone(timezone.utc)
    return utc.strftime('%Y-%m-%dT%H:%M:%S.%f') + 'Z'


# ---------------------------------------------------------------------------
# Registration contract + authoritative token ownership
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class AndroidDeviceRegistration:
    """Validated Android registration record (trusted-writer model for Slice A).

    Does **not** prove token possession or authenticated client registration
    security. The emulator registration bridge is a separate local service and
    does not prove production token verification.
    """

    registration_doc_id: str
    owner_uid: str
    platform: str
    registration_token: str
    project_id: str
    android_app_id: str
    installation_id: str
    binding_generation: int
    active: bool
    created_at: str
    updated_at: str
    schema_version: int = PUSH_SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        return {
            'schemaVersion': self.schema_version,
            'registrationDocId': self.registration_doc_id,
            'ownerUid': self.owner_uid,
            'platform': self.platform,
            'registrationToken': self.registration_token,
            'projectId': self.project_id,
            'androidAppId': self.android_app_id,
            'installationId': self.installation_id,
            'bindingGeneration': self.binding_generation,
            'active': self.active,
            'createdAt': self.created_at,
            'updatedAt': self.updated_at,
        }


@dataclass(frozen=True)
class TokenOwnershipRecord:
    """Authoritative current owner of a registration token fingerprint.

    Separate from any client-provided uid/token pair. Trusted writers transfer
    ownership here; ambiguous dual-active claims fail closed.
    """

    ownership_id: str
    project_id: str
    token_fingerprint: str
    owner_uid: str
    registration_doc_id: str
    installation_id: str
    binding_generation: int
    updated_at: str
    schema_version: int = PUSH_SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        return {
            'schemaVersion': self.schema_version,
            'ownershipId': self.ownership_id,
            'projectId': self.project_id,
            'tokenFingerprint': self.token_fingerprint,
            'ownerUid': self.owner_uid,
            'registrationDocId': self.registration_doc_id,
            'installationId': self.installation_id,
            'bindingGeneration': self.binding_generation,
            'updatedAt': self.updated_at,
        }


def validate_android_registration_dict(data: Mapping[str, Any]) -> AndroidDeviceRegistration:
    if int(data.get('schemaVersion') or 0) != PUSH_SCHEMA_VERSION:
        raise PublicationValidationError('Unsupported registration schemaVersion.')
    owner_uid = require_safe_patient_id(str(data.get('ownerUid') or ''))
    reg_id = require_safe_document_id(
        str(data.get('registrationDocId') or ''), field='registrationDocId'
    )
    platform = str(data.get('platform') or '')
    if platform != PLATFORM_ANDROID:
        raise PublicationValidationError('Only android registrations are supported.')
    token = str(data.get('registrationToken') or '')
    if not token:
        raise PublicationValidationError('registrationToken is required.')
    project_id = require_project_id(str(data.get('projectId') or ''))
    android_app_id = require_android_app_id(str(data.get('androidAppId') or ''))
    installation_id = require_installation_id(str(data.get('installationId') or ''))
    expected_id = registration_document_id(
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
    )
    if reg_id != expected_id:
        raise PublicationValidationError(
            'registrationDocId does not match canonical (project, owner, install).'
        )
    binding_generation = data.get('bindingGeneration')
    if not isinstance(binding_generation, int) or isinstance(binding_generation, bool):
        raise PublicationValidationError('bindingGeneration must be an int.')
    if binding_generation < 1:
        raise PublicationValidationError('bindingGeneration must be >= 1.')
    active = data.get('active')
    if not isinstance(active, bool):
        raise PublicationValidationError('active must be a boolean.')
    created_at = validate_alert_created_at(
        str(data.get('createdAt') or ''), field='createdAt'
    )
    updated_at = validate_alert_created_at(
        str(data.get('updatedAt') or ''), field='updatedAt'
    )
    return AndroidDeviceRegistration(
        registration_doc_id=reg_id,
        owner_uid=owner_uid,
        platform=platform,
        registration_token=token,
        project_id=project_id,
        android_app_id=android_app_id,
        installation_id=installation_id,
        binding_generation=binding_generation,
        active=active,
        created_at=created_at,
        updated_at=updated_at,
    )


def _write_registration(
    storage: RecordStorage,
    registration: AndroidDeviceRegistration,
    *,
    expected_version: str | None,
) -> None:
    path = device_registration_path(
        registration.owner_uid, registration.registration_doc_id
    )
    if expected_version is None:
        storage.commit(
            [WriteOp(path=path, data=registration.to_dict(), require_absent=True)]
        )
    else:
        storage.commit(
            [
                WriteOp(
                    path=path,
                    data=registration.to_dict(),
                    expected_version=expected_version,
                )
            ]
        )


def _deactivate_registration_outcome(
    storage: RecordStorage,
    *,
    owner_uid: str,
    registration_doc_id: str,
    binding_generation: int,
    now: datetime,
) -> str:
    """Deactivate only when the live bindingGeneration still matches.

    Returns ``deactivated``, ``already_inactive``, ``not_found``,
    ``generation_mismatch``, or ``conflict``. A mismatch does not modify the
    newer generation.
    """
    path = device_registration_path(owner_uid, registration_doc_id)
    stored = storage.get(path)
    if stored is None:
        return 'not_found'
    reg = validate_android_registration_dict(stored.data)
    if reg.binding_generation != binding_generation:
        return 'generation_mismatch'
    if not reg.active:
        return 'already_inactive'
    updated = AndroidDeviceRegistration(
        registration_doc_id=reg.registration_doc_id,
        owner_uid=reg.owner_uid,
        platform=reg.platform,
        registration_token=reg.registration_token,
        project_id=reg.project_id,
        android_app_id=reg.android_app_id,
        installation_id=reg.installation_id,
        binding_generation=reg.binding_generation,
        active=False,
        created_at=reg.created_at,
        updated_at=format_operational_utc(now),
    )
    try:
        _write_registration(storage, updated, expected_version=stored.version)
    except PreconditionFailed:
        return 'conflict'
    return 'deactivated'


def _deactivate_registration_if_generation(
    storage: RecordStorage,
    *,
    owner_uid: str,
    registration_doc_id: str,
    binding_generation: int,
    now: datetime,
) -> bool:
    """Deactivate only when the live bindingGeneration still matches."""
    outcome = _deactivate_registration_outcome(
        storage,
        owner_uid=owner_uid,
        registration_doc_id=registration_doc_id,
        binding_generation=binding_generation,
        now=now,
    )
    return outcome in ('deactivated', 'already_inactive')


class OwnershipTransferRejected(PublicationValidationError):
    """Authenticated callers cannot take a token from another owner or install.

    Slice A's in-process trusted writer may still transfer when
    ``allow_ownership_transfer`` is left at its default. The emulator bridge
    always disables that path. Auth identity is not proof of token possession.
    """

    code = 'ownership_conflict'


class RegistrationConflict(PublicationValidationError):
    """Version precondition failed; no registration write was applied."""

    code = 'conflict'


def stage_android_device_registration_writes(
    storage: RecordStorage,
    *,
    project_id: str,
    owner_uid: str,
    installation_id: str,
    registration_token: str,
    android_app_id: str = ANDROID_APPLICATION_ID,
    now: datetime,
    allow_ownership_transfer: bool = True,
) -> tuple[AndroidDeviceRegistration, list[WriteOp]]:
    """Build registration and ownership writes without committing them.

    Callers that need one atomic commit with other documents, including
    enrollment-challenge consumption, commit the returned ops themselves.
    ``upsert_android_device_registration`` remains the single-commit wrapper.
    """
    registration, ops = _stage_android_device_registration_writes(
        storage,
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
        registration_token=registration_token,
        android_app_id=android_app_id,
        now=now,
        allow_ownership_transfer=allow_ownership_transfer,
    )
    return registration, ops


def upsert_android_device_registration(
    storage: RecordStorage,
    *,
    project_id: str,
    owner_uid: str,
    installation_id: str,
    registration_token: str,
    android_app_id: str = ANDROID_APPLICATION_ID,
    now: datetime,
    allow_ownership_transfer: bool = True,
) -> AndroidDeviceRegistration:
    """Trusted-writer upsert with authoritative token ownership.

    Prior-owner deactivation, new registration, and ownership pointer commit
    **atomically** when transfer is explicitly allowed. Conflicts must not
    partially mutate either owner. Does not re-read ownership after staging
    ops (avoids overwriting newer generations). The ownership document's
    observed version is a commit precondition, so a concurrent owner change
    cannot be overwritten.

    ``allow_ownership_transfer`` defaults to True for the in-process trusted
    writer used by Slice A tests. Authenticated HTTP callers must pass False.
    That rejection happens before any write; a same-owner upsert still commits
    only if the ownership version is unchanged.
    """
    registration, ops = _stage_android_device_registration_writes(
        storage,
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
        registration_token=registration_token,
        android_app_id=android_app_id,
        now=now,
        allow_ownership_transfer=allow_ownership_transfer,
    )
    try:
        storage.commit(ops)
    except PreconditionFailed:
        raise RegistrationConflict(
            'Registration ownership upsert lost a version race; retry.'
        )
    return registration


def _stage_android_device_registration_writes(
    storage: RecordStorage,
    *,
    project_id: str,
    owner_uid: str,
    installation_id: str,
    registration_token: str,
    android_app_id: str,
    now: datetime,
    allow_ownership_transfer: bool,
) -> tuple[AndroidDeviceRegistration, list[WriteOp]]:
    project_id = require_project_id(project_id)
    owner_uid = require_safe_patient_id(owner_uid)
    installation_id = require_installation_id(installation_id)
    android_app_id = require_android_app_id(android_app_id)
    fingerprint = token_fingerprint(registration_token)
    reg_id = registration_document_id(
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
    )
    now_text = format_operational_utc(now)
    path = device_registration_path(owner_uid, reg_id)
    existing = storage.get(path)
    if existing is None:
        binding_generation = 1
        created_at = now_text
        expected_version = None
    else:
        prior = validate_android_registration_dict(existing.data)
        if prior.project_id != project_id or prior.android_app_id != android_app_id:
            raise PublicationValidationError(
                'Refusing registration upsert across project/app binding.'
            )
        created_at = prior.created_at
        expected_version = existing.version
        if prior.registration_token == registration_token and prior.active:
            binding_generation = prior.binding_generation
        else:
            binding_generation = prior.binding_generation + 1

    ownership_path = token_ownership_path(
        project_id=project_id, fingerprint=fingerprint
    )
    # Snapshot once — never refresh for this commit (no unchecked re-read).
    ownership_doc = storage.get(ownership_path)
    ownership_id = token_ownership_document_id(
        project_id=project_id, fingerprint=fingerprint
    )

    if ownership_doc is not None:
        live_owner = str(ownership_doc.data.get('ownerUid') or '')
        live_reg = str(ownership_doc.data.get('registrationDocId') or '')
        live_gen = ownership_doc.data.get('bindingGeneration')
        live_install = str(ownership_doc.data.get('installationId') or '')
        if (
            live_owner == owner_uid
            and live_reg == reg_id
            and live_install == installation_id
            and isinstance(live_gen, int)
            and not isinstance(live_gen, bool)
            and live_gen > binding_generation
        ):
            raise PublicationValidationError(
                'Refusing stale registration upsert against newer ownership generation.'
            )

    registration = AndroidDeviceRegistration(
        registration_doc_id=reg_id,
        owner_uid=owner_uid,
        platform=PLATFORM_ANDROID,
        registration_token=registration_token,
        project_id=project_id,
        android_app_id=android_app_id,
        installation_id=installation_id,
        binding_generation=binding_generation,
        active=True,
        created_at=created_at,
        updated_at=now_text,
    )

    ownership = TokenOwnershipRecord(
        ownership_id=ownership_id,
        project_id=project_id,
        token_fingerprint=fingerprint,
        owner_uid=owner_uid,
        registration_doc_id=reg_id,
        installation_id=installation_id,
        binding_generation=binding_generation,
        updated_at=now_text,
    )

    ops: list[WriteOp] = []

    # Stage prior-owner deactivation in the same atomic batch when transferring.
    if ownership_doc is not None:
        owned_uid = str(ownership_doc.data.get('ownerUid') or '')
        owned_reg = str(ownership_doc.data.get('registrationDocId') or '')
        owned_gen = ownership_doc.data.get('bindingGeneration')
        owned_install = str(ownership_doc.data.get('installationId') or '')
        transferring = bool(owned_uid) and (
            owned_uid != owner_uid
            or owned_reg != reg_id
            or owned_install != installation_id
        )
        if transferring and not allow_ownership_transfer:
            raise OwnershipTransferRejected(
                'Refusing token ownership transfer across owners or '
                'installations. Auth identity does not prove possession of '
                'this registration token.'
            )
        if (
            transferring
            and isinstance(owned_gen, int)
            and not isinstance(owned_gen, bool)
        ):
            prior_path = device_registration_path(owned_uid, owned_reg)
            # Same-path transfer (same uid+install) is handled by the registration
            # write below; only deactivate a distinct prior registration doc.
            if prior_path != path:
                prior_stored = storage.get(prior_path)
                if prior_stored is not None:
                    prior_reg = validate_android_registration_dict(prior_stored.data)
                    if (
                        prior_reg.binding_generation == owned_gen
                        and prior_reg.active
                    ):
                        deactivated = AndroidDeviceRegistration(
                            registration_doc_id=prior_reg.registration_doc_id,
                            owner_uid=prior_reg.owner_uid,
                            platform=prior_reg.platform,
                            registration_token=prior_reg.registration_token,
                            project_id=prior_reg.project_id,
                            android_app_id=prior_reg.android_app_id,
                            installation_id=prior_reg.installation_id,
                            binding_generation=prior_reg.binding_generation,
                            active=False,
                            created_at=prior_reg.created_at,
                            updated_at=now_text,
                        )
                        ops.append(
                            WriteOp(
                                path=prior_path,
                                data=deactivated.to_dict(),
                                expected_version=prior_stored.version,
                            )
                        )

    if expected_version is None:
        ops.append(
            WriteOp(path=path, data=registration.to_dict(), require_absent=True)
        )
    else:
        ops.append(
            WriteOp(
                path=path,
                data=registration.to_dict(),
                expected_version=expected_version,
            )
        )
    if ownership_doc is None:
        ops.append(
            WriteOp(
                path=ownership_path,
                data=ownership.to_dict(),
                require_absent=True,
            )
        )
    else:
        ops.append(
            WriteOp(
                path=ownership_path,
                data=ownership.to_dict(),
                expected_version=ownership_doc.version,
            )
        )
    return registration, ops


def deactivate_android_device_registration(
    storage: RecordStorage,
    *,
    project_id: str,
    owner_uid: str,
    installation_id: str,
    binding_generation: int,
    now: datetime,
) -> bool:
    """Best-effort deactivate for an exact binding generation (sign-out)."""
    project_id = require_project_id(project_id)
    reg_id = registration_document_id(
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
    )
    return _deactivate_registration_if_generation(
        storage,
        owner_uid=owner_uid,
        registration_doc_id=reg_id,
        binding_generation=binding_generation,
        now=now,
    )


def deactivate_android_device_registration_outcome(
    storage: RecordStorage,
    *,
    project_id: str,
    owner_uid: str,
    installation_id: str,
    binding_generation: int,
    now: datetime,
) -> str:
    """Exact-generation deactivate with a sanitized outcome code.

    The caller must already have chosen ``owner_uid``. This does not accept an
    owner override and does not clear a newer binding generation.
    """
    project_id = require_project_id(project_id)
    if not isinstance(binding_generation, int) or isinstance(binding_generation, bool):
        raise PublicationValidationError('bindingGeneration must be an int.')
    if binding_generation < 1:
        raise PublicationValidationError('bindingGeneration must be >= 1.')
    reg_id = registration_document_id(
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
    )
    return _deactivate_registration_outcome(
        storage,
        owner_uid=owner_uid,
        registration_doc_id=reg_id,
        binding_generation=binding_generation,
        now=now,
    )


def list_active_android_registrations_for_owner(
    storage: RecordStorage,
    *,
    project_id: str,
    owner_uid: str,
    android_app_id: str = ANDROID_APPLICATION_ID,
) -> list[AndroidDeviceRegistration]:
    project_id = require_project_id(project_id)
    owner_uid = require_safe_patient_id(owner_uid)
    android_app_id = require_android_app_id(android_app_id)
    collection = f'users/{owner_uid}/deviceRegistrations'
    out: list[AndroidDeviceRegistration] = []
    for _doc_id, stored in storage.list_documents(collection):
        try:
            reg = validate_android_registration_dict(stored.data)
        except PublicationValidationError:
            continue
        if not reg.active:
            continue
        if reg.project_id != project_id or reg.android_app_id != android_app_id:
            continue
        # Authoritative ownership must still point here.
        fp = token_fingerprint(reg.registration_token)
        ownership = storage.get(
            token_ownership_path(project_id=project_id, fingerprint=fp)
        )
        if ownership is None:
            continue
        if (
            str(ownership.data.get('ownerUid') or '') != owner_uid
            or str(ownership.data.get('registrationDocId') or '')
            != reg.registration_doc_id
            or int(ownership.data.get('bindingGeneration') or -1)
            != reg.binding_generation
        ):
            continue
        out.append(reg)
    out.sort(key=lambda r: (r.registration_doc_id, r.installation_id))
    return out


# ---------------------------------------------------------------------------
# Fake transport
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class PushNotificationContent:
    title: str
    body: str
    data: Mapping[str, str]


@dataclass(frozen=True)
class PushSendRequest:
    registration_token: str
    content: PushNotificationContent
    target_id: str
    push_dispatch_id: str
    binding_generation: int


@dataclass(frozen=True)
class FakeTransportResult:
    kind: str
    message_name: str | None = None
    retry_after: timedelta | None = None
    detail: str | None = None

    def __post_init__(self) -> None:
        allowed = {
            TRANSPORT_ACCEPTED,
            TRANSPORT_TRANSIENT,
            TRANSPORT_RATE_LIMITED,
            TRANSPORT_UNREGISTERED,
            TRANSPORT_MALFORMED,
            TRANSPORT_UNCERTAIN,
        }
        if self.kind not in allowed:
            raise PublicationValidationError(
                f'Unknown fake transport kind {self.kind!r}.'
            )
        if self.kind == TRANSPORT_ACCEPTED and not self.message_name:
            raise PublicationValidationError(
                'accepted transport result requires message_name.'
            )


class PushTransport(Protocol):
    def send(self, request: PushSendRequest) -> FakeTransportResult:
        ...


class FakePushTransport:
    """In-process typed outcomes. No HTTP, credentials, or Admin SDK."""

    def __init__(
        self,
        *,
        default: FakeTransportResult | None = None,
    ) -> None:
        self._queue: list[FakeTransportResult] = []
        self.calls: list[PushSendRequest] = []
        self.default = default or FakeTransportResult(
            kind=TRANSPORT_ACCEPTED,
            message_name='fake-messages/test',
        )

    def enqueue(self, *results: FakeTransportResult) -> None:
        self._queue.extend(results)

    def send(self, request: PushSendRequest) -> FakeTransportResult:
        self.calls.append(request)
        if self._queue:
            return self._queue.pop(0)
        return self.default


def build_generic_notification_content(
    *,
    push_dispatch_id: str,
    link_id: str,
    fall_document_id: str,
) -> PushNotificationContent:
    """Generic visible text + opaque navigation identifiers only."""
    push_dispatch_id = require_safe_document_id(
        push_dispatch_id, field='pushDispatchId'
    )
    link_id = require_safe_document_id(link_id, field='linkId')
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return PushNotificationContent(
        title=GENERIC_NOTIFICATION_TITLE,
        body=GENERIC_NOTIFICATION_BODY,
        data={
            'pushDispatchId': push_dispatch_id,
            'linkId': link_id,
            'fallDocumentId': fall_document_id,
        },
    )


# ---------------------------------------------------------------------------
# Eligibility / access revalidation
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class CreatedAlertCandidate:
    """Journal-derived candidate for push planning (not a send authorization)."""

    patient_id: str
    fall_document_id: str
    alert_publication_status: str
    alert_link_id: str
    alert_caretaker_id: str
    alert_created_at: str
    alerts_published: bool = True


def _profile_is_active(role: str, data: Mapping[str, Any] | None) -> bool:
    if data is None:
        return False
    return (
        str(data.get('role') or '') == role
        and str(data.get('status') or '') == 'active'
    )


def locked_relationship_still_authorizes(
    storage: RecordStorage,
    *,
    patient_id: str,
    caretaker_id: str,
    link_id: str,
) -> bool:
    """Exact original relationship must still authorize; pending unlink ok."""
    patient_id = require_safe_patient_id(patient_id)
    caretaker_id = require_safe_patient_id(caretaker_id)
    link_id = require_safe_document_id(link_id, field='linkId')

    patient = storage.get(f'users/{patient_id}')
    if patient is None or not _profile_is_active('patient', patient.data):
        return False
    caretaker = storage.get(f'users/{caretaker_id}')
    if caretaker is None or not _profile_is_active('caretaker', caretaker.data):
        return False

    state_doc = storage.get(f'patientLinkState/{patient_id}')
    if state_doc is None:
        return False
    state = state_doc.data
    phase = str(state.get('phase') or '')
    if phase not in ('linked', 'pending_unlink'):
        return False
    if str(state.get('activeLinkId') or '') != link_id:
        return False
    if str(state.get('activeCaretakerId') or '') != caretaker_id:
        return False
    if str(state.get('patientId') or '') != patient_id:
        return False

    rel_doc = storage.get(f'relationships/{link_id}')
    if rel_doc is None:
        return False
    rel = rel_doc.data
    if str(rel.get('status') or '') != 'active':
        return False
    if str(rel.get('linkId') or '') != link_id:
        return False
    if str(rel.get('patientId') or '') != patient_id:
        return False
    if str(rel.get('caretakerId') or '') != caretaker_id:
        return False
    return True


def verify_matching_stored_alert(
    storage: RecordStorage,
    *,
    patient_id: str,
    fall_document_id: str,
    link_id: str,
    caretaker_id: str,
    alert_created_at: str,
) -> Mapping[str, Any]:
    """Fail closed on missing/mismatched durable alert bindings."""
    patient_id = require_safe_patient_id(patient_id)
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    link_id = require_safe_document_id(link_id, field='linkId')
    caretaker_id = require_safe_patient_id(caretaker_id)
    alert_created_at = validate_alert_created_at(
        alert_created_at, field='alert_created_at'
    )
    path = emergency_alert_path(link_id, fall_document_id)
    stored = storage.get(path)
    if stored is None:
        raise PublicationValidationError(
            f'Missing emergency alert at {path}; refusing push plan.'
        )
    data = stored.data
    checks = {
        'fallDocumentId': fall_document_id,
        'alertId': fall_document_id,
        'patientId': patient_id,
        'caretakerId': caretaker_id,
        'linkId': link_id,
        'createdAt': alert_created_at,
    }
    for key, expected in checks.items():
        if str(data.get(key) or '') != expected:
            raise PublicationValidationError(
                f'Emergency alert binding mismatch on {key} at {path}.'
            )
    status = str(data.get('resolutionStatus') or '')
    if status not in (
        'EMERGENCY_USER_REQUESTED',
        'EMERGENCY_NO_RESPONSE',
    ):
        raise PublicationValidationError(
            f'Alert resolutionStatus {status!r} is not push-eligible.'
        )
    return data


def candidate_from_journal(journal: PublicationJournal) -> CreatedAlertCandidate | None:
    if journal.phase != JOURNAL_COMPLETED:
        return None
    if not journal.alerts_published:
        return None
    if journal.alert_publication_status != ALERT_STATUS_CREATED:
        return None
    if (
        not journal.alert_link_id
        or not journal.alert_caretaker_id
        or not journal.alert_created_at
    ):
        return None
    return CreatedAlertCandidate(
        patient_id=journal.patient_id,
        fall_document_id=journal.fall_document_id,
        alert_publication_status=str(journal.alert_publication_status),
        alert_link_id=str(journal.alert_link_id),
        alert_caretaker_id=str(journal.alert_caretaker_id),
        alert_created_at=str(journal.alert_created_at),
        alerts_published=True,
    )


def list_created_alert_candidates_from_state_dir(
    state_dir: str | Path,
) -> list[CreatedAlertCandidate]:
    """Discover created alerts from durable journals (read-only)."""
    root = Path(state_dir)
    if not root.is_dir():
        return []
    out: list[CreatedAlertCandidate] = []
    for patient_dir in sorted(root.iterdir()):
        if not patient_dir.is_dir() or patient_dir.name.startswith('.'):
            continue
        journals_dir = patient_dir / 'journals'
        if not journals_dir.is_dir():
            continue
        for path in sorted(journals_dir.glob('*.json')):
            if path.name.endswith('.lock') or '.tmp' in path.name:
                continue
            try:
                journal = PublicationJournalStore(path).load()
            except PublicationValidationError:
                continue
            if journal is None:
                continue
            candidate = candidate_from_journal(journal)
            if candidate is not None:
                out.append(candidate)
    return out


# ---------------------------------------------------------------------------
# Dispatch plan + targets
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class ExcludedPushTarget:
    registration_doc_id: str
    installation_id: str
    reason: str

    def to_dict(self) -> dict[str, Any]:
        return {
            'registrationDocId': self.registration_doc_id,
            'installationId': self.installation_id,
            'reason': self.reason,
        }


def _compute_expires_at(alert_created_at: str, policy: PushDispatchPolicy) -> str:
    created = parse_operational_utc(alert_created_at, field='alert_created_at')
    return format_operational_utc(created + policy.ttl)


def _require_bool(value: Any, *, field: str) -> bool:
    if not isinstance(value, bool):
        raise PublicationValidationError(f'{field} must be a boolean.')
    return value


def _require_nonneg_int(value: Any, *, field: str) -> int:
    if not isinstance(value, int) or isinstance(value, bool) or value < 0:
        raise PublicationValidationError(f'{field} must be a non-negative int.')
    return value


def validate_push_dispatch_plan_document(
    data: Mapping[str, Any],
    *,
    project_id: str,
    android_app_id: str = ANDROID_APPLICATION_ID,
    candidate: CreatedAlertCandidate | None = None,
) -> dict[str, Any]:
    """Fail closed on malformed/conflicting persisted plan bindings."""
    project_id = require_project_id(project_id)
    android_app_id = require_android_app_id(android_app_id)
    if int(data.get('schemaVersion') or 0) != PUSH_SCHEMA_VERSION:
        raise PublicationValidationError('Unsupported push dispatch schemaVersion.')
    dispatch_id = require_safe_document_id(
        str(data.get('pushDispatchId') or ''), field='pushDispatchId'
    )
    patient_id = require_safe_patient_id(str(data.get('patientId') or ''))
    caretaker_id = require_safe_patient_id(str(data.get('caretakerId') or ''))
    link_id = require_safe_document_id(str(data.get('linkId') or ''), field='linkId')
    fall_document_id = require_safe_document_id(
        str(data.get('fallDocumentId') or ''), field='fallDocumentId'
    )
    expected_id = push_dispatch_document_id(
        project_id=project_id,
        link_id=link_id,
        fall_document_id=fall_document_id,
    )
    if dispatch_id != expected_id:
        raise PublicationValidationError(
            'pushDispatchId does not match canonical (project, link, fall).'
        )
    if str(data.get('projectId') or '') != project_id:
        raise PublicationValidationError('Plan projectId mismatch.')
    if str(data.get('androidAppId') or '') != android_app_id:
        raise PublicationValidationError('Plan androidAppId mismatch.')
    alert_created_at = validate_alert_created_at(
        str(data.get('alertCreatedAt') or ''), field='alertCreatedAt'
    )
    validate_alert_created_at(str(data.get('expiresAt') or ''), field='expiresAt')
    validate_alert_created_at(str(data.get('createdAt') or ''), field='createdAt')
    status = str(data.get('status') or '')
    allowed_plan = PLAN_TERMINAL_STATUSES | {PLAN_STATUS_OPEN}
    if status not in allowed_plan:
        raise PublicationValidationError(f'Unknown plan status {status!r}.')
    locked = data.get('lockedTargetIds')
    if not isinstance(locked, list) or any(not isinstance(x, str) for x in locked):
        raise PublicationValidationError('lockedTargetIds must be a list of strings.')
    excluded = data.get('excludedTargets')
    if not isinstance(excluded, list):
        raise PublicationValidationError('excludedTargets must be a list.')
    _require_bool(data.get('fanOutComplete'), field='fanOutComplete')
    if not str(data.get('policyLabel') or '').strip():
        raise PublicationValidationError('policyLabel is required on plan.')
    if candidate is not None:
        if patient_id != candidate.patient_id:
            raise PublicationValidationError('Plan patientId conflicts with candidate.')
        if caretaker_id != candidate.alert_caretaker_id:
            raise PublicationValidationError(
                'Plan caretakerId conflicts with candidate.'
            )
        if link_id != candidate.alert_link_id:
            raise PublicationValidationError('Plan linkId conflicts with candidate.')
        if fall_document_id != candidate.fall_document_id:
            raise PublicationValidationError(
                'Plan fallDocumentId conflicts with candidate.'
            )
        if alert_created_at != candidate.alert_created_at:
            raise PublicationValidationError(
                'Plan alertCreatedAt conflicts with candidate.'
            )
    return dict(data)


def validate_push_target_document(
    data: Mapping[str, Any],
    *,
    project_id: str,
    plan: Mapping[str, Any],
) -> dict[str, Any]:
    """Fail closed on malformed/conflicting persisted target bindings."""
    project_id = require_project_id(project_id)
    plan = validate_push_dispatch_plan_document(
        plan, project_id=project_id, android_app_id=str(plan.get('androidAppId') or '')
    )
    if int(data.get('schemaVersion') or 0) != PUSH_SCHEMA_VERSION:
        raise PublicationValidationError('Unsupported push target schemaVersion.')
    dispatch_id = require_safe_document_id(
        str(data.get('pushDispatchId') or ''), field='pushDispatchId'
    )
    if dispatch_id != str(plan['pushDispatchId']):
        raise PublicationValidationError('Target pushDispatchId mismatch with plan.')
    target_id = require_safe_document_id(
        str(data.get('targetId') or ''), field='targetId'
    )
    registration_doc_id = require_safe_document_id(
        str(data.get('registrationDocId') or ''), field='registrationDocId'
    )
    expected_target_id = push_target_document_id(
        project_id=project_id,
        push_dispatch_id=dispatch_id,
        registration_doc_id=registration_doc_id,
    )
    if target_id != expected_target_id:
        raise PublicationValidationError(
            'targetId does not match canonical (project, dispatch, registration).'
        )
    locked_ids = list(plan.get('lockedTargetIds') or [])
    if target_id not in locked_ids:
        raise PublicationValidationError(
            'Target is not a member of the locked plan target set.'
        )
    owner_uid = require_safe_patient_id(str(data.get('ownerUid') or ''))
    if owner_uid != str(plan['caretakerId']):
        raise PublicationValidationError(
            'Target ownerUid must equal plan caretakerId.'
        )
    installation_id = require_installation_id(str(data.get('installationId') or ''))
    expected_reg_id = registration_document_id(
        project_id=project_id,
        owner_uid=owner_uid,
        installation_id=installation_id,
    )
    if registration_doc_id != expected_reg_id:
        raise PublicationValidationError(
            'registrationDocId does not match (project, owner, installation).'
        )
    locked_gen = data.get('lockedBindingGeneration')
    if not isinstance(locked_gen, int) or isinstance(locked_gen, bool) or locked_gen < 1:
        raise PublicationValidationError('lockedBindingGeneration must be int >= 1.')
    fp = str(data.get('tokenFingerprint') or '')
    if len(fp) != 64 or any(c not in '0123456789abcdef' for c in fp):
        raise PublicationValidationError('tokenFingerprint must be sha256 hex.')
    status = str(data.get('status') or '')
    allowed = TARGET_TERMINAL_STATUSES | {
        TARGET_PENDING,
        TARGET_CLAIMED,
        TARGET_FAILED_RETRYABLE,
    }
    if status not in allowed:
        raise PublicationValidationError(f'Unknown target status {status!r}.')
    _require_nonneg_int(data.get('attemptCount'), field='attemptCount')
    claim_generation = _require_nonneg_int(
        data.get('claimGeneration'), field='claimGeneration'
    )
    validate_alert_created_at(str(data.get('createdAt') or ''), field='createdAt')
    validate_alert_created_at(str(data.get('updatedAt') or ''), field='updatedAt')
    next_raw = data.get('nextAttemptAt')
    if next_raw is not None:
        validate_alert_created_at(str(next_raw), field='nextAttemptAt')
    claim_owner = data.get('claimOwnerId')
    if claim_owner is not None and not isinstance(claim_owner, str):
        raise PublicationValidationError('claimOwnerId must be a string or null.')
    claim_expires = data.get('claimExpiresAt')
    if claim_expires is not None:
        validate_alert_created_at(str(claim_expires), field='claimExpiresAt')
    if status == TARGET_CLAIMED:
        if not claim_owner or not claim_expires:
            raise PublicationValidationError(
                'claimed target requires claimOwnerId and claimExpiresAt.'
            )
        if claim_generation < 1:
            raise PublicationValidationError(
                'claimed target requires claimGeneration >= 1.'
            )
    claimed_gen = data.get('claimedBindingGeneration')
    if claimed_gen is not None:
        if (
            not isinstance(claimed_gen, int)
            or isinstance(claimed_gen, bool)
            or claimed_gen < 1
        ):
            raise PublicationValidationError(
                'claimedBindingGeneration must be int >= 1 when set.'
            )
    _require_bool(data.get('uncertainPending'), field='uncertainPending')
    return dict(data)


def load_validated_push_dispatch_plan(
    storage: RecordStorage,
    *,
    project_id: str,
    push_dispatch_id: str,
    android_app_id: str = ANDROID_APPLICATION_ID,
    candidate: CreatedAlertCandidate | None = None,
) -> dict[str, Any]:
    path = push_dispatch_path(push_dispatch_id)
    stored = storage.get(path)
    if stored is None:
        raise PublicationValidationError(f'Missing push dispatch plan at {path}.')
    return validate_push_dispatch_plan_document(
        stored.data,
        project_id=project_id,
        android_app_id=android_app_id,
        candidate=candidate,
    )


def ensure_push_dispatch_plan(
    storage: RecordStorage,
    *,
    project_id: str,
    candidate: CreatedAlertCandidate,
    policy: PushDispatchPolicy,
    android_app_id: str = ANDROID_APPLICATION_ID,
    now: datetime,
) -> dict[str, Any]:
    """Create-once alert dispatch plan; lock initial target set.

    No-registration is **terminal** for this alert's initial plan. Later
    registration does not automatically reopen old alerts.
    """
    policy = require_push_dispatch_policy(policy)
    project_id = require_project_id(project_id)
    android_app_id = require_android_app_id(android_app_id)

    if candidate.alert_publication_status != ALERT_STATUS_CREATED:
        raise PublicationValidationError(
            'Only created alert publications are push-eligible.'
        )
    if not candidate.alerts_published:
        raise PublicationValidationError(
            'alerts_published must be true before push planning.'
        )

    verify_matching_stored_alert(
        storage,
        patient_id=candidate.patient_id,
        fall_document_id=candidate.fall_document_id,
        link_id=candidate.alert_link_id,
        caretaker_id=candidate.alert_caretaker_id,
        alert_created_at=candidate.alert_created_at,
    )

    dispatch_id = push_dispatch_document_id(
        project_id=project_id,
        link_id=candidate.alert_link_id,
        fall_document_id=candidate.fall_document_id,
    )
    path = push_dispatch_path(dispatch_id)
    existing = storage.get(path)
    if existing is not None:
        return validate_push_dispatch_plan_document(
            existing.data,
            project_id=project_id,
            android_app_id=android_app_id,
            candidate=candidate,
        )

    expires_at = _compute_expires_at(candidate.alert_created_at, policy)
    plan_created_at = format_operational_utc(now)

    registrations = list_active_android_registrations_for_owner(
        storage,
        project_id=project_id,
        owner_uid=candidate.alert_caretaker_id,
        android_app_id=android_app_id,
    )
    selected = registrations[: policy.max_registrations]
    excluded = [
        ExcludedPushTarget(
            registration_doc_id=reg.registration_doc_id,
            installation_id=reg.installation_id,
            reason=EXCLUDE_CAP_EXCEEDED,
        )
        for reg in registrations[policy.max_registrations :]
    ]

    if not selected:
        plan = {
            'schemaVersion': PUSH_SCHEMA_VERSION,
            'pushDispatchId': dispatch_id,
            'projectId': project_id,
            'androidAppId': android_app_id,
            'patientId': candidate.patient_id,
            'caretakerId': candidate.alert_caretaker_id,
            'linkId': candidate.alert_link_id,
            'fallDocumentId': candidate.fall_document_id,
            'alertCreatedAt': candidate.alert_created_at,
            'expiresAt': expires_at,
            'status': PLAN_STATUS_SKIPPED_NO_REGISTRATION,
            'lockedTargetIds': [],
            'excludedTargets': [e.to_dict() for e in excluded],
            'policyLabel': policy.label,
            'createdAt': plan_created_at,
            'fanOutComplete': True,
            'note': 'no_registration_terminal',
        }
        try:
            storage.commit([WriteOp(path=path, data=plan, require_absent=True)])
        except PreconditionFailed:
            again = storage.get(path)
            if again is None:
                raise
            return validate_push_dispatch_plan_document(
                again.data,
                project_id=project_id,
                android_app_id=android_app_id,
                candidate=candidate,
            )
        return plan

    locked_target_ids: list[str] = []
    target_ops: list[WriteOp] = []
    for reg in selected:
        target_id = push_target_document_id(
            project_id=project_id,
            push_dispatch_id=dispatch_id,
            registration_doc_id=reg.registration_doc_id,
        )
        locked_target_ids.append(target_id)
        target = {
            'schemaVersion': PUSH_SCHEMA_VERSION,
            'targetId': target_id,
            'pushDispatchId': dispatch_id,
            'registrationDocId': reg.registration_doc_id,
            'installationId': reg.installation_id,
            'ownerUid': reg.owner_uid,
            'lockedBindingGeneration': reg.binding_generation,
            'tokenFingerprint': token_fingerprint(reg.registration_token),
            'status': TARGET_PENDING,
            'attemptCount': 0,
            'nextAttemptAt': plan_created_at,
            'claimOwnerId': None,
            'claimGeneration': 0,
            'claimExpiresAt': None,
            'claimedBindingGeneration': None,
            'lastTransportKind': None,
            'transportMessageName': None,
            'uncertainPending': False,
            'createdAt': plan_created_at,
            'updatedAt': plan_created_at,
        }
        target_ops.append(
            WriteOp(
                path=push_target_path(dispatch_id, target_id),
                data=target,
                require_absent=True,
            )
        )

    plan = {
        'schemaVersion': PUSH_SCHEMA_VERSION,
        'pushDispatchId': dispatch_id,
        'projectId': project_id,
        'androidAppId': android_app_id,
        'patientId': candidate.patient_id,
        'caretakerId': candidate.alert_caretaker_id,
        'linkId': candidate.alert_link_id,
        'fallDocumentId': candidate.fall_document_id,
        'alertCreatedAt': candidate.alert_created_at,
        'expiresAt': expires_at,
        'status': PLAN_STATUS_OPEN,
        'lockedTargetIds': list(locked_target_ids),
        'excludedTargets': [e.to_dict() for e in excluded],
        'policyLabel': policy.label,
        'createdAt': plan_created_at,
        'fanOutComplete': len(excluded) == 0,
    }
    try:
        storage.commit(
            [WriteOp(path=path, data=plan, require_absent=True), *target_ops]
        )
    except PreconditionFailed:
        again = storage.get(path)
        if again is None:
            raise
        return validate_push_dispatch_plan_document(
            again.data,
            project_id=project_id,
            android_app_id=android_app_id,
            candidate=candidate,
        )
    return plan


# ---------------------------------------------------------------------------
# Target advancement / claims
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class AdvanceTargetResult:
    """Outcome of one advance attempt.

    ``transport_called`` is true only when the transport ``send`` ran (including
    uncertain results and transport exceptions). Expiry/revocation transitions
    that sent nothing leave it false.
    """

    status: str | None = None
    transport_called: bool = False


@dataclass
class PushSweepSummary:
    candidates_seen: int = 0
    plans_ensured: int = 0
    # Actual transport send invocations (not expiry/revocation-only transitions).
    targets_attempted: int = 0
    targets_accepted: int = 0
    errors: list[dict[str, Any]] = field(default_factory=list)


def _retry_delay(
    policy: PushDispatchPolicy,
    *,
    attempt_count: int,
    transport_retry_after: timedelta | None,
    jitter_unit: float,
) -> timedelta:
    if transport_retry_after is not None and transport_retry_after.total_seconds() > 0:
        base = transport_retry_after
    else:
        power = max(0, attempt_count - 1)
        seconds = policy.base_retry_delay.total_seconds() * (2**power)
        base = timedelta(seconds=seconds)
    # Injected jitter in [0, 1); tests pass 0 for determinism.
    jitter_unit = max(0.0, min(1.0, float(jitter_unit)))
    scaled = base.total_seconds() * (1.0 + 0.2 * jitter_unit)
    return timedelta(seconds=scaled)


def _target_expired(plan: Mapping[str, Any], now: datetime) -> bool:
    expires = parse_operational_utc(str(plan['expiresAt']), field='expiresAt')
    return now >= expires


def _registration_matches_locked_target(
    storage: RecordStorage,
    *,
    project_id: str,
    target: Mapping[str, Any],
) -> AndroidDeviceRegistration | None:
    """Match live registration to the **locked** plan-time binding.

    Token-rotation policy: the target is send-eligible only while the live
    active registration still has the same ``installationId``,
    ``lockedBindingGeneration``, and ``tokenFingerprint`` recorded at plan
    time, and authoritative ownership agrees. A later token rotation bumps
    generation/fingerprint and makes this locked target ``registration_invalid``
    without deactivating the new generation. Targets are never retargeted to a
    different registration doc after plan lock.
    """
    owner_uid = require_safe_patient_id(str(target.get('ownerUid') or ''))
    reg_id = require_safe_document_id(
        str(target.get('registrationDocId') or ''), field='registrationDocId'
    )
    locked_install = require_installation_id(
        str(target.get('installationId') or '')
    )
    locked_gen = target.get('lockedBindingGeneration')
    locked_fp = str(target.get('tokenFingerprint') or '')
    path = device_registration_path(owner_uid, reg_id)
    stored = storage.get(path)
    if stored is None:
        return None
    try:
        reg = validate_android_registration_dict(stored.data)
    except PublicationValidationError:
        return None
    if not reg.active:
        return None
    if reg.project_id != project_id:
        return None
    if reg.registration_doc_id != reg_id:
        return None
    if reg.installation_id != locked_install:
        return None
    if reg.binding_generation != locked_gen:
        return None
    fp = token_fingerprint(reg.registration_token)
    if fp != locked_fp:
        return None
    ownership = storage.get(
        token_ownership_path(project_id=project_id, fingerprint=fp)
    )
    if ownership is None:
        return None
    if (
        str(ownership.data.get('ownerUid') or '') != owner_uid
        or str(ownership.data.get('registrationDocId') or '') != reg_id
        or int(ownership.data.get('bindingGeneration') or -1)
        != reg.binding_generation
        or str(ownership.data.get('installationId') or '') != locked_install
    ):
        return None
    return reg


def _commit_target_update(
    storage: RecordStorage,
    *,
    path: str,
    data: dict[str, Any],
    expected_version: str,
) -> bool:
    try:
        storage.commit(
            [WriteOp(path=path, data=data, expected_version=expected_version)]
        )
        return True
    except PreconditionFailed:
        return False


def advance_push_target(
    storage: RecordStorage,
    *,
    project_id: str,
    plan: Mapping[str, Any],
    target_id: str,
    policy: PushDispatchPolicy,
    transport: PushTransport,
    claim_owner_id: str,
    clock: FixedClock | Any,
    jitter_unit: float = 0.0,
) -> AdvanceTargetResult:
    """Advance one target.

    An active unexpired claim blocks another send for **any** claim_owner_id.
    Callback fencing uses claimGeneration (+ recorded owner for apply). Owner
    name reuse is not proof an earlier attempt stopped. Genuinely uncertain
    attempts may still duplicate after lease expiry.
    """
    policy = require_push_dispatch_policy(policy)
    project_id = require_project_id(project_id)
    claim_owner_id = str(claim_owner_id or '').strip()
    if not claim_owner_id:
        raise PublicationValidationError('claim_owner_id is required.')

    android_app_id = require_android_app_id(str(plan.get('androidAppId') or ''))
    plan = validate_push_dispatch_plan_document(
        plan, project_id=project_id, android_app_id=android_app_id
    )
    dispatch_id = str(plan['pushDispatchId'])
    path = push_target_path(dispatch_id, target_id)
    stored = storage.get(path)
    if stored is None:
        raise PublicationValidationError(
            f'Missing locked push target {target_id} under {dispatch_id}.'
        )
    target = validate_push_target_document(
        stored.data, project_id=project_id, plan=plan
    )
    now = clock.now()
    now_text = format_operational_utc(now)

    status = str(target.get('status') or '')
    if status in TARGET_TERMINAL_STATUSES:
        return AdvanceTargetResult()

    if _target_expired(plan, now):
        expired = dict(target)
        expired['status'] = TARGET_EXPIRED
        expired['updatedAt'] = now_text
        expired['claimOwnerId'] = None
        expired['uncertainPending'] = False
        if _commit_target_update(
            storage, path=path, data=expired, expected_version=stored.version
        ):
            return AdvanceTargetResult(status=TARGET_EXPIRED)
        return AdvanceTargetResult()

    # Active claim with valid lease blocks everyone (including same owner).
    claim_expires_raw = target.get('claimExpiresAt')
    if status == TARGET_CLAIMED and claim_expires_raw:
        claim_expires = parse_operational_utc(
            str(claim_expires_raw), field='claimExpiresAt'
        )
        if now < claim_expires:
            return AdvanceTargetResult()

    next_raw = target.get('nextAttemptAt')
    if next_raw and status in (TARGET_PENDING, TARGET_FAILED_RETRYABLE):
        next_at = parse_operational_utc(str(next_raw), field='nextAttemptAt')
        if now < next_at:
            return AdvanceTargetResult()

    # Revalidate relationship + alert before every attempt.
    if not locked_relationship_still_authorizes(
        storage,
        patient_id=str(plan['patientId']),
        caretaker_id=str(plan['caretakerId']),
        link_id=str(plan['linkId']),
    ):
        revoked = dict(target)
        revoked['status'] = TARGET_ACCESS_REVOKED
        revoked['updatedAt'] = now_text
        revoked['claimOwnerId'] = None
        revoked['uncertainPending'] = False
        if _commit_target_update(
            storage, path=path, data=revoked, expected_version=stored.version
        ):
            return AdvanceTargetResult(status=TARGET_ACCESS_REVOKED)
        return AdvanceTargetResult()

    try:
        verify_matching_stored_alert(
            storage,
            patient_id=str(plan['patientId']),
            fall_document_id=str(plan['fallDocumentId']),
            link_id=str(plan['linkId']),
            caretaker_id=str(plan['caretakerId']),
            alert_created_at=str(plan['alertCreatedAt']),
        )
    except PublicationValidationError:
        permanent = dict(target)
        permanent['status'] = TARGET_FAILED_PERMANENT
        permanent['updatedAt'] = now_text
        permanent['lastTransportKind'] = TRANSPORT_MALFORMED
        permanent['claimOwnerId'] = None
        if _commit_target_update(
            storage, path=path, data=permanent, expected_version=stored.version
        ):
            return AdvanceTargetResult(status=TARGET_FAILED_PERMANENT)
        return AdvanceTargetResult()

    reg = _registration_matches_locked_target(
        storage, project_id=project_id, target=target
    )
    if reg is None:
        invalid = dict(target)
        invalid['status'] = TARGET_REGISTRATION_INVALID
        invalid['updatedAt'] = now_text
        invalid['claimOwnerId'] = None
        invalid['uncertainPending'] = False
        if _commit_target_update(
            storage, path=path, data=invalid, expected_version=stored.version
        ):
            return AdvanceTargetResult(status=TARGET_REGISTRATION_INVALID)
        return AdvanceTargetResult()

    # Claim (or reclaim only after lease expiry).
    claim_generation = int(target.get('claimGeneration') or 0) + 1
    attempt_count = int(target.get('attemptCount') or 0) + 1
    if attempt_count > policy.max_attempts_per_target:
        permanent = dict(target)
        permanent['status'] = TARGET_FAILED_PERMANENT
        permanent['updatedAt'] = now_text
        permanent['claimOwnerId'] = None
        if _commit_target_update(
            storage, path=path, data=permanent, expected_version=stored.version
        ):
            return AdvanceTargetResult(status=TARGET_FAILED_PERMANENT)
        return AdvanceTargetResult()

    claim_expires_at = format_operational_utc(now + policy.claim_lease)
    claimed = dict(target)
    claimed['status'] = TARGET_CLAIMED
    claimed['attemptCount'] = attempt_count
    claimed['claimOwnerId'] = claim_owner_id
    claimed['claimGeneration'] = claim_generation
    claimed['claimExpiresAt'] = claim_expires_at
    claimed['claimedBindingGeneration'] = reg.binding_generation
    claimed['uncertainPending'] = False
    claimed['updatedAt'] = now_text
    if not _commit_target_update(
        storage, path=path, data=claimed, expected_version=stored.version
    ):
        return AdvanceTargetResult()

    content = build_generic_notification_content(
        push_dispatch_id=dispatch_id,
        link_id=str(plan['linkId']),
        fall_document_id=str(plan['fallDocumentId']),
    )
    request = PushSendRequest(
        registration_token=reg.registration_token,
        content=content,
        target_id=target_id,
        push_dispatch_id=dispatch_id,
        binding_generation=reg.binding_generation,
    )
    try:
        result = transport.send(request)
    except Exception as exc:  # noqa: BLE001 — treat as uncertain; lease must elapse
        after_exc = storage.get(path)
        if after_exc is None:
            return AdvanceTargetResult(transport_called=True)
        live_exc = dict(after_exc.data)
        if (
            str(live_exc.get('claimOwnerId') or '') != claim_owner_id
            or int(live_exc.get('claimGeneration') or -1) != claim_generation
        ):
            return AdvanceTargetResult(transport_called=True)
        live_exc['lastTransportKind'] = TRANSPORT_UNCERTAIN
        live_exc['uncertainPending'] = True
        live_exc['status'] = TARGET_CLAIMED
        live_exc['updatedAt'] = format_operational_utc(clock.now())
        live_exc['lastTransportDetail'] = f'transport_exception:{type(exc).__name__}'
        _commit_target_update(
            storage,
            path=path,
            data=live_exc,
            expected_version=after_exc.version,
        )
        return AdvanceTargetResult(
            status=TARGET_CLAIMED, transport_called=True
        )

    # Re-read; only the same claim generation may apply the outcome.
    after = storage.get(path)
    if after is None:
        return AdvanceTargetResult(transport_called=True)
    live = dict(after.data)
    if (
        str(live.get('claimOwnerId') or '') != claim_owner_id
        or int(live.get('claimGeneration') or -1) != claim_generation
    ):
        # Stale callback — discard (fencing by claim generation).
        return AdvanceTargetResult(transport_called=True)

    live['lastTransportKind'] = result.kind
    live['updatedAt'] = format_operational_utc(clock.now())

    if result.kind == TRANSPORT_ACCEPTED:
        live['status'] = TARGET_ACCEPTED
        live['transportMessageName'] = result.message_name
        live['claimOwnerId'] = None
        live['uncertainPending'] = False
        if _commit_target_update(
            storage, path=path, data=live, expected_version=after.version
        ):
            return AdvanceTargetResult(
                status=TARGET_ACCEPTED, transport_called=True
            )
        return AdvanceTargetResult(transport_called=True)

    if result.kind == TRANSPORT_UNCERTAIN:
        # Leave claimed until lease expiry; recovery may retry (duplicate accept possible).
        live['uncertainPending'] = True
        live['status'] = TARGET_CLAIMED
        if _commit_target_update(
            storage, path=path, data=live, expected_version=after.version
        ):
            return AdvanceTargetResult(
                status=TARGET_CLAIMED, transport_called=True
            )
        return AdvanceTargetResult(transport_called=True)

    if result.kind == TRANSPORT_UNREGISTERED:
        # Definitive invalid-registration only — deactivate exact claimed generation.
        _deactivate_registration_if_generation(
            storage,
            owner_uid=reg.owner_uid,
            registration_doc_id=reg.registration_doc_id,
            binding_generation=int(live.get('claimedBindingGeneration') or -1),
            now=clock.now(),
        )
        live['status'] = TARGET_REGISTRATION_INVALID
        live['claimOwnerId'] = None
        live['uncertainPending'] = False
        if _commit_target_update(
            storage, path=path, data=live, expected_version=after.version
        ):
            return AdvanceTargetResult(
                status=TARGET_REGISTRATION_INVALID, transport_called=True
            )
        return AdvanceTargetResult(transport_called=True)

    if result.kind == TRANSPORT_MALFORMED:
        # Configuration/payload error — do NOT deactivate registration.
        live['status'] = TARGET_FAILED_PERMANENT
        live['claimOwnerId'] = None
        live['uncertainPending'] = False
        if _commit_target_update(
            storage, path=path, data=live, expected_version=after.version
        ):
            return AdvanceTargetResult(
                status=TARGET_FAILED_PERMANENT, transport_called=True
            )
        return AdvanceTargetResult(transport_called=True)

    # transient / rate_limited
    delay = _retry_delay(
        policy,
        attempt_count=attempt_count,
        transport_retry_after=result.retry_after,
        jitter_unit=jitter_unit,
    )
    next_at = clock.now() + delay
    expires = parse_operational_utc(str(plan['expiresAt']), field='expiresAt')
    if next_at >= expires:
        live['status'] = TARGET_EXPIRED
        live['claimOwnerId'] = None
        live['uncertainPending'] = False
    elif attempt_count >= policy.max_attempts_per_target:
        live['status'] = TARGET_FAILED_PERMANENT
        live['claimOwnerId'] = None
        live['uncertainPending'] = False
    else:
        live['status'] = TARGET_FAILED_RETRYABLE
        live['nextAttemptAt'] = format_operational_utc(next_at)
        live['claimOwnerId'] = None
        live['uncertainPending'] = False
    if _commit_target_update(
        storage, path=path, data=live, expected_version=after.version
    ):
        return AdvanceTargetResult(
            status=str(live['status']), transport_called=True
        )
    return AdvanceTargetResult(transport_called=True)


def _refresh_plan_status(
    storage: RecordStorage,
    *,
    plan: Mapping[str, Any],
    project_id: str,
    now: datetime,
) -> dict[str, Any]:
    """Terminalize only when every locked target doc is present, valid, terminal.

    Missing/invalid locked targets keep the plan open (never silently complete).
    Cap exclusions remain on the plan document.
    """
    path = push_dispatch_path(str(plan['pushDispatchId']))
    stored = storage.get(path)
    if stored is None:
        return dict(plan)
    try:
        live = validate_push_dispatch_plan_document(
            stored.data,
            project_id=project_id,
            android_app_id=str(stored.data.get('androidAppId') or ''),
        )
    except PublicationValidationError:
        return dict(stored.data)
    if str(live.get('status') or '') in PLAN_TERMINAL_STATUSES:
        return live

    target_ids = list(live.get('lockedTargetIds') or [])
    if not target_ids:
        return live

    statuses: list[str] = []
    for tid in target_ids:
        tdoc = storage.get(push_target_path(str(live['pushDispatchId']), str(tid)))
        if tdoc is None:
            # Do not mark complete when a locked target document is missing.
            return live
        try:
            validated = validate_push_target_document(
                tdoc.data, project_id=project_id, plan=live
            )
        except PublicationValidationError:
            return live
        statuses.append(str(validated.get('status') or ''))

    if not all(s in TARGET_TERMINAL_STATUSES for s in statuses):
        return live

    accepted = sum(1 for s in statuses if s == TARGET_ACCEPTED)
    if accepted == len(statuses):
        live['status'] = PLAN_STATUS_COMPLETED
    elif accepted > 0:
        live['status'] = PLAN_STATUS_COMPLETED_PARTIAL
    elif all(s == TARGET_ACCESS_REVOKED for s in statuses):
        live['status'] = PLAN_STATUS_ACCESS_REVOKED
    elif all(s == TARGET_EXPIRED for s in statuses) or (
        _target_expired(live, now)
        and all(s in (TARGET_EXPIRED, TARGET_FAILED_PERMANENT, TARGET_REGISTRATION_INVALID) for s in statuses)
        and any(s == TARGET_EXPIRED for s in statuses)
    ):
        # Prefer expired when every terminal outcome is expiry-driven.
        if all(s == TARGET_EXPIRED for s in statuses):
            live['status'] = PLAN_STATUS_EXPIRED
        else:
            live['status'] = PLAN_STATUS_FAILED
    else:
        live['status'] = PLAN_STATUS_FAILED

    try:
        storage.commit(
            [WriteOp(path=path, data=live, expected_version=stored.version)]
        )
    except PreconditionFailed:
        again = storage.get(path)
        return again.data if again is not None else live
    return live


def run_push_dispatch_sweep(
    *,
    storage: RecordStorage,
    project_id: str,
    policy: PushDispatchPolicy,
    transport: PushTransport,
    claim_owner_id: str,
    clock: FixedClock | Any,
    candidates: Iterable[CreatedAlertCandidate] | None = None,
    state_dir: str | Path | None = None,
    android_app_id: str = ANDROID_APPLICATION_ID,
    jitter_fn: Callable[[], float] | None = None,
) -> PushSweepSummary:
    """Explicit push sweep — not part of clinical processing.

    Discover created alerts, ensure plans, advance targets. Push failures never
    mutate clinical journals or inbox alert documents.
    """
    policy = require_push_dispatch_policy(policy)
    project_id = require_project_id(project_id)
    summary = PushSweepSummary()
    jitter_fn = jitter_fn or (lambda: 0.0)

    discovered: list[CreatedAlertCandidate] = []
    if candidates is not None:
        discovered.extend(candidates)
    elif state_dir is not None:
        discovered.extend(list_created_alert_candidates_from_state_dir(state_dir))

    for candidate in discovered:
        summary.candidates_seen += 1
        try:
            # Hard eligibility gates before planning.
            if candidate.alert_publication_status != ALERT_STATUS_CREATED:
                continue
            if not candidate.alerts_published:
                continue
            plan = ensure_push_dispatch_plan(
                storage,
                project_id=project_id,
                candidate=candidate,
                policy=policy,
                android_app_id=android_app_id,
                now=clock.now(),
            )
            summary.plans_ensured += 1
        except Exception as exc:  # noqa: BLE001 — sweep isolation
            summary.errors.append(
                {
                    'fall_document_id': candidate.fall_document_id,
                    'error': str(exc),
                }
            )
            continue

        if str(plan.get('status')) == PLAN_STATUS_SKIPPED_NO_REGISTRATION:
            continue

        for target_id in list(plan.get('lockedTargetIds') or []):
            try:
                result = advance_push_target(
                    storage,
                    project_id=project_id,
                    plan=plan,
                    target_id=str(target_id),
                    policy=policy,
                    transport=transport,
                    claim_owner_id=claim_owner_id,
                    clock=clock,
                    jitter_unit=jitter_fn(),
                )
                if result.transport_called:
                    summary.targets_attempted += 1
                if result.status == TARGET_ACCEPTED:
                    summary.targets_accepted += 1
            except Exception as exc:  # noqa: BLE001 — per-target isolation
                summary.errors.append(
                    {
                        'fall_document_id': candidate.fall_document_id,
                        'target_id': str(target_id),
                        'error': str(exc),
                    }
                )
                continue

        try:
            _refresh_plan_status(
                storage, plan=plan, project_id=project_id, now=clock.now()
            )
        except Exception as exc:  # noqa: BLE001
            summary.errors.append(
                {
                    'fall_document_id': candidate.fall_document_id,
                    'error': f'plan_refresh:{exc}',
                }
            )

    return summary
