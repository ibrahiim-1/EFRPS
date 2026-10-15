"""Caretaker emergency alert publication (Stage 1, emulator-only).

Creates a durable Firestore alert after an authoritative emergency fall
resolution. Does **not** mean push delivered, viewed, acknowledged, or help
dispatched. Client writes are denied by Security Rules.

Path: ``relationships/{linkId}/emergencyAlerts/{fallDocumentId}``

Intended caretaker list query (bounded)::

    collection('relationships').doc(linkId).collection('emergencyAlerts')
      .orderBy('createdAt', 'desc')
      .limit(20)

List authorization is relationship-path-scoped; payload integrity for list
results is the trusted publisher's responsibility (rules are not filters).
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Mapping, Optional

from ..fall_events import (
    SERIOUS_STATUSES,
    STATUS_EMERGENCY_NO_RESPONSE,
    STATUS_EMERGENCY_USER,
)
from .errors import PublicationValidationError
from .fall_response import (
    PROCESSOR_ONLY_ACTION,
    require_safe_document_id,
)
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .validation import require_safe_patient_id

ALERT_SCHEMA_VERSION = 1

# Journal / local publication outcomes (separate from clinical workflow).
ALERT_STATUS_CREATED = 'created'
ALERT_STATUS_SKIPPED_NON_EMERGENCY = 'skipped_non_emergency'
ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER = 'skipped_no_eligible_caretaker'

ALERT_TERMINAL_STATUSES = frozenset(
    {
        ALERT_STATUS_CREATED,
        ALERT_STATUS_SKIPPED_NON_EMERGENCY,
        ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER,
    }
)

EMERGENCY_ACTIONS = frozenset({'CALL_FOR_HELP', PROCESSOR_ONLY_ACTION})

ACTION_TO_RESOLUTION_STATUS = {
    'CALL_FOR_HELP': STATUS_EMERGENCY_USER,
    PROCESSOR_ONLY_ACTION: STATUS_EMERGENCY_NO_RESPONSE,
}

# Bound for Security Rules list (must match firestore.rules).
EMERGENCY_ALERT_LIST_LIMIT = 20

# Fixed six-digit UTC fraction so string DESC order matches time order.
_ALERT_CREATED_AT_RE = re.compile(
    r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$'
)


def format_alert_created_at(value: datetime) -> str:
    """Operational UTC timestamp with fixed microsecond precision."""
    if not isinstance(value, datetime):
        raise PublicationValidationError('createdAt must be a datetime.')
    if value.tzinfo is None:
        raise PublicationValidationError('createdAt must be timezone-aware UTC.')
    utc = value.astimezone(timezone.utc)
    return utc.strftime('%Y-%m-%dT%H:%M:%S.%f') + 'Z'


def validate_alert_created_at(text: str, *, field: str = 'createdAt') -> str:
    if not isinstance(text, str) or not text:
        raise PublicationValidationError(f'{field} is required.')
    if _ALERT_CREATED_AT_RE.fullmatch(text) is None:
        raise PublicationValidationError(
            f'{field} must be YYYY-MM-DDTHH:MM:SS.ffffffZ (fixed six-digit UTC).'
        )
    # Calendar validity.
    try:
        datetime.strptime(text, '%Y-%m-%dT%H:%M:%S.%fZ').replace(tzinfo=timezone.utc)
    except ValueError as exc:
        raise PublicationValidationError(f'{field} is not a valid UTC instant.') from exc
    return text


def emergency_alert_path(link_id: str, fall_document_id: str) -> str:
    link_id = require_safe_document_id(link_id, field='linkId')
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return f'relationships/{link_id}/emergencyAlerts/{fall_document_id}'


def emergency_alerts_collection_path(link_id: str) -> str:
    link_id = require_safe_document_id(link_id, field='linkId')
    return f'relationships/{link_id}/emergencyAlerts'


@dataclass(frozen=True)
class EligibleCaretakerRecipient:
    """Recipient locked at first successful eligibility evaluation."""

    patient_id: str
    caretaker_id: str
    link_id: str


@dataclass(frozen=True)
class AlertPublicationPlan:
    """Recipient / skip locked onto the journal before Firestore writes."""

    status: str
    patient_id: str
    fall_document_id: str
    caretaker_id: str | None = None
    link_id: str | None = None
    created_at: str | None = None
    detail: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            'status': self.status,
            'patient_id': self.patient_id,
            'fall_document_id': self.fall_document_id,
            'caretaker_id': self.caretaker_id,
            'link_id': self.link_id,
            'created_at': self.created_at,
            'detail': self.detail,
        }


AlertPublicationResult = AlertPublicationPlan


def validate_alert_publication_fields(
    *,
    alerts_published: Any,
    alert_publication_status: Any,
    alert_link_id: Any,
    alert_caretaker_id: Any,
    alert_created_at: Any,
) -> None:
    """Fail closed on unknown/incomplete/contradictory journal alert state."""
    if not isinstance(alerts_published, bool):
        raise PublicationValidationError(
            'alerts_published must be a boolean.'
        )
    status = alert_publication_status
    if status is not None and not isinstance(status, str):
        raise PublicationValidationError(
            'alert_publication_status must be a string or null.'
        )
    if status is not None and status not in ALERT_TERMINAL_STATUSES:
        raise PublicationValidationError(
            f'Unknown alert_publication_status {status!r}.'
        )
    if alert_link_id is not None and not isinstance(alert_link_id, str):
        raise PublicationValidationError('alert_link_id must be a string or null.')
    if alert_caretaker_id is not None and not isinstance(alert_caretaker_id, str):
        raise PublicationValidationError(
            'alert_caretaker_id must be a string or null.'
        )
    if alert_created_at is not None:
        if not isinstance(alert_created_at, str):
            raise PublicationValidationError(
                'alert_created_at must be a string or null.'
            )
        validate_alert_created_at(alert_created_at, field='alert_created_at')

    if status == ALERT_STATUS_CREATED:
        if not alert_link_id or not alert_caretaker_id:
            raise PublicationValidationError(
                'created alert status requires alert_link_id and alert_caretaker_id.'
            )
        if not alert_created_at:
            raise PublicationValidationError(
                'created alert status requires alert_created_at on the plan.'
            )
    elif status in (
        ALERT_STATUS_SKIPPED_NON_EMERGENCY,
        ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER,
    ):
        if alert_link_id is not None or alert_caretaker_id is not None:
            raise PublicationValidationError(
                'skipped alert status must not bind link/caretaker.'
            )
        if alert_created_at is not None:
            raise PublicationValidationError(
                'skipped alert status must not set alert_created_at.'
            )

    if alerts_published and status is None:
        raise PublicationValidationError(
            'alerts_published requires a terminal alert_publication_status.'
        )
    if status is None and (
        alert_link_id is not None
        or alert_caretaker_id is not None
        or alert_created_at is not None
    ):
        raise PublicationValidationError(
            'Alert binding fields require alert_publication_status.'
        )


def is_emergency_resolution_action(action: str) -> bool:
    return str(action or '').upper() in EMERGENCY_ACTIONS


def resolution_status_for_action(action: str) -> str:
    action = str(action or '').upper()
    status = ACTION_TO_RESOLUTION_STATUS.get(action)
    if status is None or status not in SERIOUS_STATUSES:
        raise PublicationValidationError(
            f'action {action!r} is not an emergency resolution for alerts.'
        )
    return status


def build_emergency_alert_payload(
    *,
    patient_id: str,
    fall_document_id: str,
    caretaker_id: str,
    link_id: str,
    action: str,
    clinical_resolved_at: str,
    created_at: datetime | str,
) -> dict[str, Any]:
    """Minimal alert envelope — no risk score or clinical narrative dump."""
    patient_id = require_safe_patient_id(patient_id)
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    caretaker_id = require_safe_patient_id(caretaker_id)
    link_id = require_safe_document_id(link_id, field='linkId')
    action = str(action or '').upper()
    resolution_status = resolution_status_for_action(action)
    clinical_resolved_at = str(clinical_resolved_at or '').strip()
    if not clinical_resolved_at:
        raise PublicationValidationError('clinicalResolvedAt is required.')
    if isinstance(created_at, datetime):
        created_utc = format_alert_created_at(created_at)
    else:
        created_utc = validate_alert_created_at(str(created_at))
    return {
        'schemaVersion': ALERT_SCHEMA_VERSION,
        'alertId': fall_document_id,
        'fallDocumentId': fall_document_id,
        'patientId': patient_id,
        'caretakerId': caretaker_id,
        'linkId': link_id,
        'resolutionStatus': resolution_status,
        'resolutionAction': action,
        # Clinical occurrence timeline (naive / clinical string from fall).
        'clinicalResolvedAt': clinical_resolved_at,
        # Operational publish time (fixed-precision UTC; locked on plan).
        'createdAt': created_utc,
    }


def _profile_is_active(role: str, data: Mapping[str, Any] | None) -> bool:
    if data is None:
        return False
    return (
        str(data.get('role') or '') == role
        and str(data.get('status') or '') == 'active'
    )


def select_eligible_caretaker_recipient(
    storage: RecordStorage,
    *,
    patient_id: str,
) -> EligibleCaretakerRecipient | None:
    """Evaluate eligibility once from live profiles + link state + relationship.

    Pending unlink retains the active link (same as clinical record access).
    """
    patient_id = require_safe_patient_id(patient_id)
    patient = storage.get(f'users/{patient_id}')
    if patient is None or not _profile_is_active('patient', patient.data):
        return None

    state_doc = storage.get(f'patientLinkState/{patient_id}')
    if state_doc is None:
        return None
    state = state_doc.data
    phase = str(state.get('phase') or '')
    if phase not in ('linked', 'pending_unlink'):
        return None
    link_id = str(state.get('activeLinkId') or '').strip()
    caretaker_id = str(state.get('activeCaretakerId') or '').strip()
    if not link_id or not caretaker_id:
        return None
    if str(state.get('patientId') or '') != patient_id:
        return None

    caretaker = storage.get(f'users/{caretaker_id}')
    if caretaker is None or not _profile_is_active('caretaker', caretaker.data):
        return None

    rel_doc = storage.get(f'relationships/{link_id}')
    if rel_doc is None:
        return None
    rel = rel_doc.data
    if str(rel.get('status') or '') != 'active':
        return None
    if str(rel.get('linkId') or '') != link_id:
        return None
    if str(rel.get('patientId') or '') != patient_id:
        return None
    if str(rel.get('caretakerId') or '') != caretaker_id:
        return None

    return EligibleCaretakerRecipient(
        patient_id=patient_id,
        caretaker_id=caretaker_id,
        link_id=link_id,
    )


def plan_caretaker_emergency_alert(
    storage: RecordStorage,
    *,
    patient_id: str,
    fall_document_id: str,
    action: str,
    prior_status: str | None = None,
    prior_link_id: str | None = None,
    prior_caretaker_id: str | None = None,
    prior_created_at: str | None = None,
    created_at: datetime | str | None = None,
) -> AlertPublicationPlan:
    """Decide and lock recipient/skip. Does not write alert documents."""
    patient_id = require_safe_patient_id(patient_id)
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    action = str(action or '').upper()

    if prior_status in ALERT_TERMINAL_STATUSES:
        return AlertPublicationPlan(
            status=str(prior_status),
            patient_id=patient_id,
            fall_document_id=fall_document_id,
            caretaker_id=prior_caretaker_id,
            link_id=prior_link_id,
            created_at=prior_created_at,
            detail='already locked; refusing retarget',
        )

    if not is_emergency_resolution_action(action):
        return AlertPublicationPlan(
            status=ALERT_STATUS_SKIPPED_NON_EMERGENCY,
            patient_id=patient_id,
            fall_document_id=fall_document_id,
            detail=f'action {action!r} is not an emergency resolution',
        )

    recipient = select_eligible_caretaker_recipient(storage, patient_id=patient_id)
    if recipient is None:
        return AlertPublicationPlan(
            status=ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER,
            patient_id=patient_id,
            fall_document_id=fall_document_id,
            detail='no active patient/caretaker/relationship eligibility',
        )

    if created_at is None:
        raise PublicationValidationError(
            'created_at is required when locking a created alert plan.'
        )
    if isinstance(created_at, datetime):
        locked_created = format_alert_created_at(created_at)
    else:
        locked_created = validate_alert_created_at(str(created_at))

    return AlertPublicationPlan(
        status=ALERT_STATUS_CREATED,
        patient_id=patient_id,
        fall_document_id=fall_document_id,
        caretaker_id=recipient.caretaker_id,
        link_id=recipient.link_id,
        created_at=locked_created,
    )


def _payloads_conflict(existing: Mapping[str, Any], expected: Mapping[str, Any]) -> bool:
    keys = (
        'schemaVersion',
        'alertId',
        'fallDocumentId',
        'patientId',
        'caretakerId',
        'linkId',
        'resolutionStatus',
        'resolutionAction',
        'clinicalResolvedAt',
        'createdAt',
    )
    for key in keys:
        if existing.get(key) != expected.get(key):
            return True
    return False


def _validate_existing_alert_for_noop(existing: Mapping[str, Any], path: str) -> None:
    """Refuse identical-noop when stored createdAt is missing/malformed."""
    raw = existing.get('createdAt')
    if raw is None:
        raise PublicationValidationError(
            f'Emergency alert at {path} is missing createdAt; refusing noop.'
        )
    try:
        validate_alert_created_at(str(raw))
    except PublicationValidationError as exc:
        raise PublicationValidationError(
            f'Emergency alert at {path} has malformed createdAt; refusing noop.'
        ) from exc


def create_or_confirm_emergency_alert(
    storage: RecordStorage,
    *,
    payload: Mapping[str, Any],
) -> None:
    """Create-once alert with identical-noop; conflicting content fails closed."""
    link_id = require_safe_document_id(str(payload['linkId']), field='linkId')
    fall_document_id = require_safe_document_id(
        str(payload['fallDocumentId']), field='fallDocumentId'
    )
    path = emergency_alert_path(link_id, fall_document_id)
    data = dict(payload)
    validate_alert_created_at(str(data.get('createdAt') or ''))
    existing = storage.get(path)
    if existing is not None:
        _validate_existing_alert_for_noop(existing.data, path)
        if _payloads_conflict(existing.data, data):
            raise PublicationValidationError(
                f'Emergency alert conflict at {path}: existing content differs.'
            )
        return
    try:
        storage.commit([WriteOp(path=path, data=data, require_absent=True)])
    except PreconditionFailed:
        again = storage.get(path)
        if again is None:
            raise
        _validate_existing_alert_for_noop(again.data, path)
        if _payloads_conflict(again.data, data):
            raise PublicationValidationError(
                f'Emergency alert race conflict at {path}: content differs.'
            )


def execute_locked_emergency_alert(
    storage: RecordStorage,
    *,
    plan: AlertPublicationPlan,
    action: str,
    clinical_resolved_at: str,
) -> AlertPublicationResult:
    """Write the alert document using a journal-locked plan (no re-eligibility)."""
    if plan.status != ALERT_STATUS_CREATED:
        return plan
    if not plan.link_id or not plan.caretaker_id:
        raise PublicationValidationError(
            'Locked created plan is missing linkId/caretakerId.'
        )
    if not plan.created_at:
        raise PublicationValidationError(
            'Locked created plan is missing created_at.'
        )
    payload = build_emergency_alert_payload(
        patient_id=plan.patient_id,
        fall_document_id=plan.fall_document_id,
        caretaker_id=plan.caretaker_id,
        link_id=plan.link_id,
        action=action,
        clinical_resolved_at=clinical_resolved_at,
        created_at=plan.created_at,
    )
    create_or_confirm_emergency_alert(storage, payload=payload)
    return plan


def publish_caretaker_emergency_alert_for_journal(
    storage: RecordStorage,
    *,
    patient_id: str,
    fall_document_id: str,
    action: str,
    clinical_resolved_at: str,
    prior_status: str | None = None,
    prior_link_id: str | None = None,
    prior_caretaker_id: str | None = None,
    prior_created_at: str | None = None,
    created_at: datetime | str | None = None,
) -> AlertPublicationResult:
    """Plan (honor prior lock) then execute. Prefer processor two-phase lock."""
    plan = plan_caretaker_emergency_alert(
        storage,
        patient_id=patient_id,
        fall_document_id=fall_document_id,
        action=action,
        prior_status=prior_status,
        prior_link_id=prior_link_id,
        prior_caretaker_id=prior_caretaker_id,
        prior_created_at=prior_created_at,
        created_at=created_at,
    )
    return execute_locked_emergency_alert(
        storage,
        plan=plan,
        action=action,
        clinical_resolved_at=clinical_resolved_at,
    )
