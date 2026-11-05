"""One authorized family email attempt for a completed emergency."""

from __future__ import annotations

import hashlib
import re
from collections.abc import Callable
from datetime import datetime, timedelta

from .caretaker_emergency_alerts import ACTION_TO_RESOLUTION_STATUS, format_alert_created_at
from .errors import PublicationValidationError
from .fall_response import (
    OUTCOME_APPLIED,
    OUTCOME_TIMEOUT_APPLIED,
    PROCESSOR_ONLY_ACTION,
    PROJECTION_SCHEMA_VERSION,
    PROJECTION_STATUS_COMPLETED,
    fall_path,
    parse_workflow_timestamp,
    workflow_projection_path,
)
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .timestamps import parse_naive_timestamp_text
from .validation import require_safe_patient_id

_EMAIL = re.compile(
    r"[A-Za-z0-9_+%-]+(?:\.[A-Za-z0-9_+%-]+)*@"
    r"(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}"
)
FAMILY_EMAIL_MAX_AGE = timedelta(minutes=5)


class FamilyEmailRefused(ValueError):
    """Only fixed reason codes are passed to the operator."""


def require_email_address(value: str) -> str:
    if (
        not isinstance(value, str)
        or len(value) > 254
        or _EMAIL.fullmatch(value) is None
        or len(value.split('@', 1)[0]) > 64
    ):
        raise FamilyEmailRefused('invalid_email')
    return value


def family_email_contact_path(patient_id: str) -> str:
    return f'users/{require_safe_patient_id(patient_id)}/familyEmailContacts/primary'


def family_email_attempt_path(patient_id: str, fall_document_id: str) -> str:
    key = hashlib.sha256(fall_path(patient_id, fall_document_id).encode()).hexdigest()
    return f'familyEmailAttempts/{key}'


def _resolve_recipient(
    storage: RecordStorage, *, patient_id: str, fall_document_id: str, now: datetime,
) -> str:
    workflow_doc = storage.get(workflow_projection_path(patient_id, fall_document_id))
    fall_doc = storage.get(fall_path(patient_id, fall_document_id))
    if workflow_doc is None or fall_doc is None:
        raise FamilyEmailRefused('emergency_not_ready')
    workflow, fall = workflow_doc.data, fall_doc.data
    action = workflow.get('action')
    if not isinstance(action, str) or action not in ACTION_TO_RESOLUTION_STATUS:
        raise FamilyEmailRefused('emergency_not_ready')
    outcome = OUTCOME_TIMEOUT_APPLIED if action == PROCESSOR_ONLY_ACTION else OUTCOME_APPLIED
    if (
        workflow.get('schemaVersion') != PROJECTION_SCHEMA_VERSION
        or workflow.get('status') != PROJECTION_STATUS_COMPLETED
        or workflow.get('patientId') != patient_id
        or workflow.get('fallDocumentId') != fall_document_id
        or workflow.get('outcome') != outcome
        or fall.get('patientId') != patient_id
        or fall.get('status') != ACTION_TO_RESOLUTION_STATUS[action]
        or fall.get('confirmationResult') != action
    ):
        raise FamilyEmailRefused('emergency_not_ready')
    updated_at = workflow.get('updatedAt')
    if not isinstance(updated_at, str) or not updated_at.endswith('Z'):
        raise FamilyEmailRefused('emergency_not_ready')
    try:
        fall_resolved = parse_naive_timestamp_text(fall.get('resolvedAt'))
        workflow_resolved = parse_naive_timestamp_text(workflow.get('clinicalResolvedAt'))
        age = now - parse_workflow_timestamp(updated_at)
    except (PublicationValidationError, ValueError, TypeError):
        raise FamilyEmailRefused('emergency_not_ready') from None
    if fall_resolved != workflow_resolved:
        raise FamilyEmailRefused('emergency_not_ready')
    if not timedelta(0) <= age < FAMILY_EMAIL_MAX_AGE:
        raise FamilyEmailRefused('emergency_expired')

    patient = storage.get(f'users/{patient_id}')
    contact = storage.get(family_email_contact_path(patient_id))
    if (
        patient is None
        or patient.data.get('role') != 'patient'
        or patient.data.get('status') != 'active'
        or contact is None
        or contact.data.get('patientId') != patient_id
        or contact.data.get('enabled') is not True
    ):
        raise FamilyEmailRefused('recipient_unavailable')
    return require_email_address(contact.data.get('email'))


def send_family_email_once(
    storage: RecordStorage,
    *,
    patient_id: str,
    fall_document_id: str,
    clock: Callable[[], datetime],
    send: Callable[[str], None],
) -> str:
    """Claim before invoking mail. Leave an ambiguous attempt locked."""
    path = family_email_attempt_path(patient_id, fall_document_id)
    if storage.get(path) is not None:
        raise FamilyEmailRefused('attempt_already_recorded')
    now = clock()
    recipient = _resolve_recipient(
        storage, patient_id=patient_id, fall_document_id=fall_document_id, now=now,
    )
    attempt = {
        'schemaVersion': 1,
        'status': 'claimed',
        'claimedAt': format_alert_created_at(now),
    }
    try:
        storage.commit([WriteOp(path, attempt, require_absent=True)])
    except PreconditionFailed:
        raise FamilyEmailRefused('attempt_already_recorded') from None
    claimed = storage.get(path)
    if claimed is None or claimed.data != attempt:
        raise FamilyEmailRefused('claim_unavailable')

    try:
        current_recipient = _resolve_recipient(
            storage, patient_id=patient_id, fall_document_id=fall_document_id, now=clock(),
        )
    except FamilyEmailRefused:
        current_recipient = None
    if current_recipient != recipient:
        status = 'cancelled_before_send'
    else:
        try:
            send(recipient)
        except Exception:
            # Provider may have accepted before the client lost the response.
            status = 'send_uncertain'
        else:
            status = 'accepted'
    storage.commit([WriteOp(
        path, {**attempt, 'status': status}, expected_version=claimed.version,
    )])
    return status
