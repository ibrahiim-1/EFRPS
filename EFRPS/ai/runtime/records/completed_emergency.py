"""Read a published emergency from matching trusted processor records."""

from dataclasses import dataclass
from datetime import datetime

from .caretaker_emergency_alerts import ACTION_TO_RESOLUTION_STATUS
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
from .storage import RecordStorage
from .timestamps import parse_naive_timestamp_text


@dataclass(frozen=True)
class CompletedEmergency:
    reason: str
    completed_at: datetime


def read_completed_emergency(
    storage: RecordStorage, *, patient_id: str, fall_document_id: str,
) -> CompletedEmergency:
    workflow_doc = storage.get(workflow_projection_path(patient_id, fall_document_id))
    fall_doc = storage.get(fall_path(patient_id, fall_document_id))
    if workflow_doc is None or fall_doc is None:
        raise PublicationValidationError('emergency_not_ready')
    workflow, fall = workflow_doc.data, fall_doc.data
    action = workflow.get('action')
    if not isinstance(action, str) or action not in ACTION_TO_RESOLUTION_STATUS:
        raise PublicationValidationError('emergency_not_ready')
    reason = ACTION_TO_RESOLUTION_STATUS[action]
    outcome = OUTCOME_TIMEOUT_APPLIED if action == PROCESSOR_ONLY_ACTION else OUTCOME_APPLIED
    updated_at = workflow.get('updatedAt')
    if (
        workflow.get('schemaVersion') != PROJECTION_SCHEMA_VERSION
        or workflow.get('status') != PROJECTION_STATUS_COMPLETED
        or workflow.get('patientId') != patient_id
        or workflow.get('fallDocumentId') != fall_document_id
        or workflow.get('outcome') != outcome
        or fall.get('patientId') != patient_id
        or fall.get('status') != reason
        or fall.get('confirmationResult') != action
        or not isinstance(updated_at, str)
        or not updated_at.endswith('Z')
    ):
        raise PublicationValidationError('emergency_not_ready')
    try:
        fall_resolved = parse_naive_timestamp_text(fall.get('resolvedAt'))
        workflow_resolved = parse_naive_timestamp_text(workflow.get('clinicalResolvedAt'))
        completed_at = parse_workflow_timestamp(updated_at)
    except (ValueError, TypeError):
        raise PublicationValidationError('emergency_not_ready') from None
    if fall_resolved != workflow_resolved:
        raise PublicationValidationError('emergency_not_ready')
    return CompletedEmergency(reason=reason, completed_at=completed_at)
