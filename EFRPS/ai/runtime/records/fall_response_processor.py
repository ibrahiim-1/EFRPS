"""Trusted emulator processor for patient fall-response commands and timeouts.

Admission closes via a Firestore create-only decision document. Command clients
cannot submit after close (rules). Local journals recover publication; patient
engine CAS records which durable decisions were applied.
"""

from __future__ import annotations

from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Callable, Iterator, Mapping, Optional

from ..fall_events import (
    FINAL_STATUSES,
    STATUS_POSSIBLE_FALL,
    ConfirmableFallEvent,
    FallConfirmationEngine,
)
from ..patient_decision_engine import EFRPSPatientDecisionEngine
from .allocation import AllocationState, NamespaceBinding
from .caretaker_emergency_alerts import (
    ALERT_STATUS_CREATED,
    ALERT_TERMINAL_STATUSES,
    execute_locked_emergency_alert,
    plan_caretaker_emergency_alert,
    validate_alert_publication_fields,
)
from .errors import PublicationConflictError, PublicationValidationError
from .fall_response import (
    DECISION_ADMISSION_CLOSED,
    DECISION_SCHEMA_VERSION,
    JOURNAL_COMPLETED,
    JOURNAL_DECIDED,
    JOURNAL_FALL_PUBLISHED,
    JOURNAL_RISK_PUBLISHED,
    JOURNAL_VERSION,
    OUTCOME_APPLIED,
    OUTCOME_NOOP_DUPLICATE,
    OUTCOME_REJECTED_ALREADY_RESOLVED,
    OUTCOME_REJECTED_CONFLICT,
    OUTCOME_REJECTED_INVALID_TARGET,
    OUTCOME_REJECTED_LATE,
    OUTCOME_TIMEOUT_APPLIED,
    OUTCOME_TIMEOUT_NOOP_ALREADY_RESOLVED,
    PROCESSOR_ONLY_ACTION,
    PROJECTION_SCHEMA_VERSION,
    PROJECTION_STATUS_ARMED,
    PROJECTION_STATUS_COMPLETED,
    PROJECTION_STATUS_ORDER,
    PROJECTION_STATUS_PROCESSING,
    RECEIPT_VERSION,
    WORKFLOW_ARMED,
    WORKFLOW_RESOLVED,
    WORKFLOW_VERSION,
    EventBinding,
    FallResponseWorkflow,
    FallResponseWorkflowStore,
    PatientEngineRecord,
    PatientEngineStore,
    PatientOperationLock,
    ProcessorReceipt,
    ProcessorReceiptStore,
    PublicationJournal,
    PublicationJournalStore,
    SystemUtcClock,
    TimelyCommand,
    WorkflowClock,
    clinical_resolved_at,
    command_is_timely,
    command_path,
    commands_collection_path,
    decision_fingerprint,
    decision_path,
    fall_path,
    format_workflow_timestamp,
    parse_clinical_naive,
    parse_workflow_timestamp,
    receipt_projection_path,
    require_response_window,
    require_safe_document_id,
    select_winning_timely_command,
    timeout_receipt_id,
    validate_patient_command_payload,
    workflow_projection_path,
)
from .projection import PatientRecordProjector, ProjectedDocument
from .publisher import PatientRecordPublisher
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .validation import require_safe_patient_id, validate_active_patient_profile


@dataclass
class ProcessResult:
    outcome: str
    action: str | None = None
    command_id: str | None = None
    fall_document_id: str | None = None
    clinical_resolved_at: str | None = None
    risk_document_id: str | None = None
    detail: str | None = None
    winning_command_id: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            'outcome': self.outcome,
            'action': self.action,
            'command_id': self.command_id,
            'fall_document_id': self.fall_document_id,
            'clinical_resolved_at': self.clinical_resolved_at,
            'risk_document_id': self.risk_document_id,
            'detail': self.detail,
            'winning_command_id': self.winning_command_id,
        }


def _namespace_parts(source_namespace: str) -> tuple[str, str]:
    if ':' not in source_namespace:
        raise PublicationValidationError(
            f'Invalid sourceNamespace {source_namespace!r}.'
        )
    install_id, allocation_epoch = source_namespace.split(':', 1)
    return install_id, allocation_epoch


def seed_patient_command(
    storage: RecordStorage,
    *,
    patient_id: str,
    command_id: str,
    fall_document_id: str,
    action: str,
    submitted_at: datetime,
) -> str:
    """Privileged test/emulator helper to insert a command document."""
    patient_id = require_safe_patient_id(patient_id)
    payload = validate_patient_command_payload(
        {
            'schemaVersion': 1,
            'commandId': command_id,
            'patientId': patient_id,
            'fallDocumentId': fall_document_id,
            'action': action,
            'submittedAt': format_workflow_timestamp(submitted_at),
        },
        expected_patient_id=patient_id,
        expected_command_id=command_id,
    )
    path = command_path(patient_id, command_id)
    storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
    return path


def _event_from_arm_state(
    arm_engine_state: Mapping[str, Any], *, runtime_event_id: str
) -> ConfirmableFallEvent:
    arm_engine = EFRPSPatientDecisionEngine.from_state(arm_engine_state)
    arm_matches = [e for e in arm_engine.events if e.event_id == runtime_event_id]
    if len(arm_matches) != 1:
        raise PublicationValidationError(
            f'Arm engine_state must contain unique runtime event {runtime_event_id!r}.'
        )
    if arm_matches[0].status != STATUS_POSSIBLE_FALL:
        raise PublicationValidationError('Arm engine event must be POSSIBLE_FALL.')
    return deepcopy(arm_matches[0])


def _merge_engine_for_arm(
    *,
    patient_id: str,
    existing: PatientEngineRecord | None,
    arm_engine_state: Mapping[str, Any],
    fall_document_id: str,
    runtime_event_id: str,
    source_namespace: str,
    source_record_key: str,
) -> tuple[PatientEngineRecord, int]:
    """Merge an armed pending fall using fall_document_id as internal event id."""
    if str(arm_engine_state.get('patient_id')) != patient_id:
        raise PublicationValidationError(
            'engine_state.patient_id must match the Auth patient UID.'
        )
    pending = _event_from_arm_state(
        arm_engine_state, runtime_event_id=runtime_event_id
    )
    # Internal unique identity = durable Firestore fall document id.
    internal = ConfirmableFallEvent(
        event_id=fall_document_id,
        started_at=pending.started_at,
        peak_fall_probability=pending.peak_fall_probability,
        positive_window_count=pending.positive_window_count,
        status=pending.status,
        resolved_at=pending.resolved_at,
        confirmation_result=pending.confirmation_result,
    )
    binding = EventBinding(
        fall_document_id=fall_document_id,
        runtime_event_id=runtime_event_id,
        source_namespace=source_namespace,
        source_record_key=source_record_key,
    )

    if existing is None:
        engine = EFRPSPatientDecisionEngine(patient_id)
        engine.events = [internal]
        return (
            PatientEngineRecord(
                version=1,
                patient_id=patient_id,
                engine_state=engine.export_state(),
                namespace_risk_sequences={},
                event_bindings=[binding],
                applied_decision_ids=[],
            ),
            0,
        )

    if existing.patient_id != patient_id:
        raise PublicationValidationError('Patient engine record patient_id mismatch.')
    base = EFRPSPatientDecisionEngine.from_state(existing.engine_state)
    kept: list[ConfirmableFallEvent] = []
    replaced = False
    for event in base.events:
        if event.event_id == fall_document_id:
            if event.status in FINAL_STATUSES:
                raise PublicationValidationError(
                    f'Cannot re-arm already final fall document {fall_document_id!r}.'
                )
            kept.append(internal)
            replaced = True
        else:
            kept.append(event)
    if not replaced:
        kept.append(internal)
    base.events = kept
    bindings = [
        b for b in existing.event_bindings if b.fall_document_id != fall_document_id
    ]
    bindings.append(binding)
    return (
        PatientEngineRecord(
            version=existing.version + 1,
            patient_id=patient_id,
            engine_state=base.export_state(),
            namespace_risk_sequences=dict(existing.namespace_risk_sequences),
            event_bindings=bindings,
            applied_decision_ids=list(existing.applied_decision_ids),
        ),
        existing.version,
    )


def _publishable_event(
    internal: ConfirmableFallEvent, *, source_record_key: str
) -> ConfirmableFallEvent:
    """Map internal fall_document_id event onto published runtime/source keys."""
    return ConfirmableFallEvent(
        event_id=source_record_key,
        started_at=internal.started_at,
        peak_fall_probability=internal.peak_fall_probability,
        positive_window_count=internal.positive_window_count,
        status=internal.status,
        resolved_at=internal.resolved_at,
        confirmation_result=internal.confirmation_result,
    )


class FallResponseProcessor:
    def __init__(
        self,
        storage: RecordStorage,
        *,
        state_dir: str | Path,
        profile_lookup: Callable[[str], Optional[Mapping]] | None = None,
        clock: WorkflowClock | None = None,
        allow_missing_profile_lookup: bool = False,
    ):
        if profile_lookup is None and not allow_missing_profile_lookup:
            raise PublicationValidationError(
                'profile_lookup is required for fall-response processing '
                '(active Patient check cannot be silently disabled).'
            )
        if allow_missing_profile_lookup and profile_lookup is None:
            raise PublicationValidationError(
                'allow_missing_profile_lookup is not supported for the '
                'fall-response processor; pass an explicit profile_lookup.'
            )
        self.storage = storage
        self.state_dir = Path(state_dir)
        self.state_dir.mkdir(parents=True, exist_ok=True)
        self.profile_lookup = profile_lookup
        self.clock = clock or SystemUtcClock()
        self.test_fail_after_fall_publish = False
        self.test_fail_after_risk_publish = False
        self.test_fail_during_journal_create = False
        self.test_fail_after_projection_publish = False
        self.test_fail_after_alert_lock = False
        self.test_fail_after_alert_publish = False
        # Labeled hook: runs immediately before Firestore admission close.
        self.test_before_admission_close: Callable[[], None] | None = None
        self._patient_op_locks: dict[str, PatientOperationLock] = {}

    def _patient_operation_lock(self, patient_id: str) -> PatientOperationLock:
        patient_id = require_safe_patient_id(patient_id)
        lock = self._patient_op_locks.get(patient_id)
        if lock is None:
            lock = PatientOperationLock(
                self.state_dir / patient_id / 'patient_operation.lock'
            )
            self._patient_op_locks[patient_id] = lock
        return lock

    @contextmanager
    def _patient_operation(self, patient_id: str) -> Iterator[None]:
        """Serialize recover/decide/publish/complete for one patient (single host)."""
        with self._patient_operation_lock(patient_id).hold():
            yield

    def _require_active_profile(self, patient_id: str) -> None:
        if self.profile_lookup is None:
            raise PublicationValidationError('profile_lookup is required.')
        validate_active_patient_profile(self.profile_lookup(patient_id))

    def _workflow_store(
        self, patient_id: str, fall_document_id: str
    ) -> FallResponseWorkflowStore:
        safe = require_safe_patient_id(patient_id)
        fall_document_id = require_safe_document_id(
            fall_document_id, field='fallDocumentId'
        )
        return FallResponseWorkflowStore(
            self.state_dir / safe / 'workflows' / f'{fall_document_id}.json'
        )

    def _journal_store(
        self, patient_id: str, fall_document_id: str
    ) -> PublicationJournalStore:
        safe = require_safe_patient_id(patient_id)
        fall_document_id = require_safe_document_id(
            fall_document_id, field='fallDocumentId'
        )
        return PublicationJournalStore(
            self.state_dir / safe / 'journals' / f'{fall_document_id}.json'
        )

    def _engine_store(self, patient_id: str) -> PatientEngineStore:
        return PatientEngineStore(
            self.state_dir / require_safe_patient_id(patient_id) / 'patient_engine.json'
        )

    def _receipt_store(self, patient_id: str) -> ProcessorReceiptStore:
        return ProcessorReceiptStore(
            self.state_dir / require_safe_patient_id(patient_id) / 'receipts'
        )

    def _publisher(self, patient_id: str) -> PatientRecordPublisher:
        if self.profile_lookup is None:
            raise PublicationValidationError('profile_lookup is required.')
        return PatientRecordPublisher(
            self.storage,
            patient_id=patient_id,
            profile_lookup=self.profile_lookup,
            allow_missing_profile_lookup=False,
        )

    def _upsert_projection(self, path: str, payload: Mapping[str, Any]) -> None:
        """Idempotent privileged projection write (create or replace)."""
        data = dict(payload)
        existing = self.storage.get(path)
        if existing is not None:
            prior = existing.data
            # Never downgrade workflow projection status.
            if path.rsplit('/', 2)[-2] == 'fallResponseWorkflows':
                old_status = str(prior.get('status') or '')
                new_status = str(data.get('status') or '')
                old_rank = PROJECTION_STATUS_ORDER.get(old_status, -1)
                new_rank = PROJECTION_STATUS_ORDER.get(new_status, -1)
                if old_rank > new_rank:
                    return
                if (
                    old_status == PROJECTION_STATUS_COMPLETED
                    and new_status == PROJECTION_STATUS_COMPLETED
                    and prior.get('outcome') == data.get('outcome')
                    and prior.get('winningCommandId') == data.get('winningCommandId')
                    and prior.get('riskDocumentId') == data.get('riskDocumentId')
                    and prior.get('action') == data.get('action')
                    and prior.get('clinicalResolvedAt') == data.get('clinicalResolvedAt')
                    and prior.get('deadlineAt') == data.get('deadlineAt')
                ):
                    return
            elif (
                prior.get('outcome') == data.get('outcome')
                and prior.get('action') == data.get('action')
                and prior.get('winningCommandId') == data.get('winningCommandId')
                and prior.get('riskDocumentId') == data.get('riskDocumentId')
                and prior.get('detail') == data.get('detail')
                and prior.get('fallDocumentId') == data.get('fallDocumentId')
            ):
                return
            try:
                self.storage.commit(
                    [
                        WriteOp(
                            path=path,
                            data=data,
                            expected_version=existing.version,
                        )
                    ]
                )
            except PreconditionFailed:
                # Lost race: re-read and retry once with latest version.
                raced = self.storage.get(path)
                if raced is None:
                    self.storage.commit(
                        [WriteOp(path=path, data=data, require_absent=True)]
                    )
                    return
                self.storage.commit(
                    [
                        WriteOp(
                            path=path,
                            data=data,
                            expected_version=raced.version,
                        )
                    ]
                )
            return
        try:
            self.storage.commit(
                [WriteOp(path=path, data=data, require_absent=True)]
            )
        except PreconditionFailed:
            raced = self.storage.get(path)
            if raced is None:
                raise
            self.storage.commit(
                [
                    WriteOp(
                        path=path,
                        data=data,
                        expected_version=raced.version,
                    )
                ]
            )

    def _publish_workflow_projection(
        self,
        workflow: FallResponseWorkflow,
        *,
        status: str,
        outcome: str | None = None,
        action: str | None = None,
        winning_command_id: str | None = None,
        risk_document_id: str | None = None,
        clinical_resolved_at: str | None = None,
    ) -> None:
        if status == PROJECTION_STATUS_COMPLETED:
            journal = self._journal_store(
                workflow.patient_id, workflow.fall_document_id
            ).load()
            if journal is None or journal.phase != JOURNAL_COMPLETED:
                raise PublicationValidationError(
                    'Refusing completed workflow projection before journal completion.'
                )
        response_available = status == PROJECTION_STATUS_ARMED
        payload = {
            'schemaVersion': PROJECTION_SCHEMA_VERSION,
            'patientId': workflow.patient_id,
            'fallDocumentId': workflow.fall_document_id,
            'status': status,
            'responseAvailable': response_available,
            'deadlineAt': workflow.deadline_at,
            'armedAt': workflow.armed_at,
            'outcome': outcome,
            'action': action,
            'winningCommandId': winning_command_id,
            'riskDocumentId': risk_document_id,
            'clinicalResolvedAt': clinical_resolved_at,
            'updatedAt': format_workflow_timestamp(self.clock.now()),
        }
        self._upsert_projection(
            workflow_projection_path(
                workflow.patient_id, workflow.fall_document_id
            ),
            payload,
        )

    def _publish_receipt_projection(self, receipt: ProcessorReceipt) -> None:
        receipt_id = (
            receipt.command_id
            if receipt.command_id
            else timeout_receipt_id(receipt.fall_document_id)
        )
        payload = {
            'schemaVersion': PROJECTION_SCHEMA_VERSION,
            'patientId': receipt.patient_id,
            'fallDocumentId': receipt.fall_document_id,
            'commandId': receipt.command_id,
            'receiptId': receipt_id,
            'action': receipt.action,
            'outcome': receipt.outcome,
            'clinicalResolvedAt': receipt.clinical_resolved_at,
            'riskDocumentId': receipt.risk_document_id,
            'winningCommandId': receipt.winning_command_id,
            'detail': receipt.detail,
            'updatedAt': format_workflow_timestamp(self.clock.now()),
        }
        self._upsert_projection(
            receipt_projection_path(receipt.patient_id, receipt_id), payload
        )

    def _publish_command_receipt_projection(
        self,
        *,
        patient_id: str,
        fall_document_id: str,
        command_id: str | None,
        action: str,
        outcome: str,
        winning_command_id: str | None = None,
        risk_document_id: str | None = None,
        clinical_resolved_at: str | None = None,
        detail: str | None = None,
    ) -> None:
        receipt = ProcessorReceipt(
            version=RECEIPT_VERSION,
            patient_id=patient_id,
            fall_document_id=fall_document_id,
            command_id=command_id,
            action=action,
            outcome=outcome,
            clinical_resolved_at=clinical_resolved_at or '',
            risk_document_id=risk_document_id or '',
            winning_command_id=winning_command_id,
            detail=detail,
        )
        self._receipt_store(patient_id).save(receipt)
        self._publish_receipt_projection(receipt)

    def _publish_completed_projections(
        self, workflow: FallResponseWorkflow, journal: PublicationJournal
    ) -> None:
        """Publish completed workflow + winner/loser receipts after journal complete."""
        if journal.phase != JOURNAL_COMPLETED:
            raise PublicationValidationError(
                'Completed projections require a completed journal.'
            )
        self._publish_workflow_projection(
            workflow,
            status=PROJECTION_STATUS_COMPLETED,
            outcome=journal.outcome,
            action=journal.action,
            winning_command_id=journal.winning_command_id,
            risk_document_id=journal.risk_document_id,
            clinical_resolved_at=journal.clinical_resolved_at,
        )
        # Winner / timeout receipt.
        self._publish_command_receipt_projection(
            patient_id=journal.patient_id,
            fall_document_id=journal.fall_document_id,
            command_id=journal.winning_command_id,
            action=journal.action,
            outcome=journal.outcome,
            winning_command_id=journal.winning_command_id,
            risk_document_id=journal.risk_document_id,
            clinical_resolved_at=journal.clinical_resolved_at,
        )
        # Losing timely commands (same closed admission set).
        deadline_at = parse_workflow_timestamp(workflow.deadline_at)
        timely = self.list_timely_commands(
            patient_id=workflow.patient_id,
            fall_document_id=workflow.fall_document_id,
            deadline_at=deadline_at,
        )
        for cmd in timely:
            if cmd.command_id == journal.winning_command_id:
                continue
            self._publish_command_receipt_projection(
                patient_id=journal.patient_id,
                fall_document_id=journal.fall_document_id,
                command_id=cmd.command_id,
                action=cmd.action,
                outcome=OUTCOME_REJECTED_CONFLICT,
                winning_command_id=journal.winning_command_id,
                risk_document_id=journal.risk_document_id,
                clinical_resolved_at=journal.clinical_resolved_at,
                detail=f'winning command is {journal.winning_command_id!r}',
            )
        if self.test_fail_after_projection_publish:
            self.test_fail_after_projection_publish = False
            raise RuntimeError('labeled fault: interrupted after projection publish')
        journal.projections_published = True
        self._journal_store(journal.patient_id, journal.fall_document_id).save(
            journal
        )

    def _ensure_caretaker_emergency_alert(self, journal: PublicationJournal) -> None:
        """Publish or skip a caretaker emergency alert after clinical completion.

        Alert outcome is separate from clinical workflow / projections. Recipient
        or skip is locked onto the journal before the Firestore alert write so
        retries cannot retarget a new caretaker after relink. Operational
        ``createdAt`` is locked with the plan for retry identity.
        """
        if journal.phase != JOURNAL_COMPLETED:
            return
        if journal.alerts_published:
            return
        store = self._journal_store(journal.patient_id, journal.fall_document_id)
        # Reload under store to honor fail-closed validation of persisted state.
        journal = store.load() or journal
        if journal.alerts_published:
            return

        if journal.alert_publication_status not in ALERT_TERMINAL_STATUSES:
            plan = plan_caretaker_emergency_alert(
                self.storage,
                patient_id=journal.patient_id,
                fall_document_id=journal.fall_document_id,
                action=journal.action,
                created_at=self.clock.now(),
            )
            validate_alert_publication_fields(
                alerts_published=False,
                alert_publication_status=plan.status,
                alert_link_id=plan.link_id,
                alert_caretaker_id=plan.caretaker_id,
                alert_created_at=plan.created_at,
            )
            journal.alert_publication_status = plan.status
            journal.alert_link_id = plan.link_id
            journal.alert_caretaker_id = plan.caretaker_id
            journal.alert_created_at = plan.created_at
            store.save(journal)
            if self.test_fail_after_alert_lock:
                self.test_fail_after_alert_lock = False
                raise RuntimeError('labeled fault: interrupted after alert lock')
        else:
            plan = plan_caretaker_emergency_alert(
                self.storage,
                patient_id=journal.patient_id,
                fall_document_id=journal.fall_document_id,
                action=journal.action,
                prior_status=journal.alert_publication_status,
                prior_link_id=journal.alert_link_id,
                prior_caretaker_id=journal.alert_caretaker_id,
                prior_created_at=journal.alert_created_at,
            )

        if plan.status == ALERT_STATUS_CREATED:
            execute_locked_emergency_alert(
                self.storage,
                plan=plan,
                action=journal.action,
                clinical_resolved_at=journal.clinical_resolved_at,
            )
            if self.test_fail_after_alert_publish:
                self.test_fail_after_alert_publish = False
                raise RuntimeError('labeled fault: interrupted after alert publish')

        journal.alerts_published = True
        journal.alert_publication_status = plan.status
        journal.alert_link_id = plan.link_id
        journal.alert_caretaker_id = plan.caretaker_id
        journal.alert_created_at = plan.created_at
        store.save(journal)

    def _ensure_alert_for_fall(
        self, patient_id: str, fall_document_id: str
    ) -> None:
        """Retry pending alert publication for one fall only (not clinical)."""
        journal = self._journal_store(patient_id, fall_document_id).load()
        if journal is None or journal.phase != JOURNAL_COMPLETED:
            return
        if journal.alerts_published:
            return
        self._ensure_caretaker_emergency_alert(journal)

    def retry_pending_alerts_for_patient(self, patient_id: str) -> dict[str, Any]:
        """Best-effort alert retries; never part of mandatory clinical resume.

        Returns ``{attempted, completed, errors}``. Clinical journals/engine are
        not modified. Failures remain observable and retryable.
        """
        patient_id = require_safe_patient_id(patient_id)
        with self._patient_operation(patient_id):
            return self._retry_pending_alerts_unlocked(patient_id)

    def _retry_pending_alerts_unlocked(self, patient_id: str) -> dict[str, Any]:
        attempted = 0
        completed = 0
        errors: list[dict[str, Any]] = []
        journals_dir = self.state_dir / patient_id / 'journals'
        if not journals_dir.is_dir():
            return {'attempted': 0, 'completed': 0, 'errors': []}
        for path in sorted(journals_dir.glob('*.json')):
            if path.name.endswith('.lock') or '.tmp' in path.name:
                continue
            fall_document_id = path.stem
            try:
                journal = self._journal_store(patient_id, fall_document_id).load()
            except PublicationValidationError as exc:
                errors.append(
                    {
                        'fall_document_id': fall_document_id,
                        'error': str(exc),
                    }
                )
                continue
            if journal is None or journal.phase != JOURNAL_COMPLETED:
                continue
            if journal.alerts_published:
                continue
            attempted += 1
            try:
                self._ensure_caretaker_emergency_alert(journal)
                completed += 1
            except Exception as exc:  # noqa: BLE001 — alert must not halt sweep
                errors.append(
                    {
                        'fall_document_id': fall_document_id,
                        'error': str(exc),
                    }
                )
        return {
            'attempted': attempted,
            'completed': completed,
            'errors': errors,
        }

    def _ensure_projections_for_workflow(
        self, workflow: FallResponseWorkflow
    ) -> None:
        """Repair client projections after interruption (idempotent)."""
        journal = self._journal_store(
            workflow.patient_id, workflow.fall_document_id
        ).load()
        if journal is not None and journal.phase == JOURNAL_COMPLETED:
            if not journal.projections_published:
                self._publish_completed_projections(workflow, journal)
            return
        decision = self.storage.get(
            decision_path(workflow.patient_id, workflow.fall_document_id)
        )
        if decision is not None:
            self._publish_workflow_projection(
                workflow, status=PROJECTION_STATUS_PROCESSING
            )
            return
        if workflow.status == WORKFLOW_ARMED:
            self._publish_workflow_projection(
                workflow, status=PROJECTION_STATUS_ARMED
            )

    def resume_outstanding_for_patient(self, patient_id: str) -> list[ProcessResult]:
        """Resume incomplete journals before incompatible arm/new decisions."""
        patient_id = require_safe_patient_id(patient_id)
        with self._patient_operation(patient_id):
            return self._resume_outstanding_unlocked(patient_id)

    def _resume_outstanding_unlocked(self, patient_id: str) -> list[ProcessResult]:
        results: list[ProcessResult] = []
        journals_dir = self.state_dir / patient_id / 'journals'
        workflows_dir = self.state_dir / patient_id / 'workflows'
        if journals_dir.is_dir():
            for path in sorted(journals_dir.glob('*.json')):
                if path.name.endswith('.lock') or '.tmp' in path.name:
                    continue
                fall_document_id = path.stem
                store = self._journal_store(patient_id, fall_document_id)
                try:
                    journal = store.load()
                except PublicationValidationError:
                    raise
                if journal is None:
                    continue
                workflow = self._workflow_store(patient_id, fall_document_id).load()
                if workflow is None:
                    raise PublicationValidationError(
                        f'Outstanding journal for {fall_document_id} has no workflow.'
                    )
                if journal.phase == JOURNAL_COMPLETED:
                    # Clinical projections only — alert retries are separate so
                    # one fall's alert failure cannot block another fall.
                    if not journal.projections_published:
                        self._publish_completed_projections(workflow, journal)
                    continue
                results.append(self._resume_journal(workflow))
        # Repair armed/processing projections even when no journal exists yet.
        if workflows_dir.is_dir():
            for path in sorted(workflows_dir.glob('*.json')):
                if path.name.endswith('.lock') or '.tmp' in path.name:
                    continue
                workflow = FallResponseWorkflowStore(path).load()
                if workflow is None:
                    continue
                self._ensure_projections_for_workflow(workflow)
        return results

    def arm(
        self,
        *,
        patient_id: str,
        fall_document_id: str,
        engine_state: Mapping[str, Any],
        response_window: timedelta | None = None,
        armed_at: datetime | None = None,
    ) -> FallResponseWorkflow:
        patient_id = require_safe_patient_id(patient_id)
        fall_document_id = require_safe_document_id(
            fall_document_id, field='fallDocumentId'
        )
        with self._patient_operation(patient_id):
            self._require_active_profile(patient_id)
            self._resume_outstanding_unlocked(patient_id)
            window = require_response_window(response_window)
            now = self.clock.now()
            if armed_at is not None and (armed_at.tzinfo is None or armed_at > now):
                raise PublicationValidationError('Invalid processor arm time.')
            path = fall_path(patient_id, fall_document_id)
            stored = self.storage.get(path)
            if stored is None:
                raise PublicationValidationError(
                    f'Fall document missing at {path}; cannot arm response workflow.'
                )
            data = stored.data
            if data.get('patientId') != patient_id:
                raise PublicationValidationError('Fall document patientId mismatch.')
            if data.get('status') != STATUS_POSSIBLE_FALL:
                raise PublicationValidationError(
                    f'Only POSSIBLE_FALL can be armed; status={data.get("status")!r}.'
                )
            store = self._workflow_store(patient_id, fall_document_id)
            existing = store.load()
            if existing is not None:
                if existing.status == WORKFLOW_RESOLVED:
                    raise PublicationValidationError(
                        'Workflow already resolved; refusing to re-arm or reset deadline.'
                    )
                self._ensure_projections_for_workflow(existing)
                return existing

            source_namespace = str(data['sourceNamespace'])
            install_id, allocation_epoch = _namespace_parts(source_namespace)
            runtime_event_id = str(
                data.get('runtimeEventId') or data['sourceRecordKey']
            )
            source_record_key = str(data['sourceRecordKey'])
            engine_store = self._engine_store(patient_id)
            patient_record = engine_store.load()
            merged, prior_version = _merge_engine_for_arm(
                patient_id=patient_id,
                existing=patient_record,
                arm_engine_state=engine_state,
                fall_document_id=fall_document_id,
                runtime_event_id=runtime_event_id,
                source_namespace=source_namespace,
                source_record_key=source_record_key,
            )
            if not engine_store.save_if_version(
                merged, expected_version=prior_version
            ):
                raise PublicationValidationError(
                    'Patient engine version conflict while arming; retry.'
                )

            armed_at = self.clock.now() if armed_at is None else armed_at
            deadline_at = armed_at + window
            workflow = FallResponseWorkflow(
                version=WORKFLOW_VERSION,
                patient_id=patient_id,
                fall_document_id=fall_document_id,
                runtime_event_id=runtime_event_id,
                source_namespace=source_namespace,
                source_record_key=source_record_key,
                install_id=install_id,
                allocation_epoch=allocation_epoch,
                clinical_started_at=str(data['startedAt']),
                peak_fall_probability=float(data['peakFallProbability']),
                positive_window_count=int(data['positiveWindowCount']),
                armed_at=format_workflow_timestamp(armed_at),
                deadline_at=format_workflow_timestamp(deadline_at),
                response_window_seconds=float(window.total_seconds()),
                status=WORKFLOW_ARMED,
                engine_version_at_arm=merged.version,
            )
            store.save(workflow)
            self._publish_workflow_projection(
                workflow, status=PROJECTION_STATUS_ARMED
            )
            return workflow

    def _current_fall(self, workflow: FallResponseWorkflow) -> Mapping[str, Any] | None:
        stored = self.storage.get(
            fall_path(workflow.patient_id, workflow.fall_document_id)
        )
        return None if stored is None else stored.data

    def _validate_workflow_binding(
        self, workflow: FallResponseWorkflow, fall_data: Mapping[str, Any]
    ) -> None:
        if workflow.version != WORKFLOW_VERSION:
            raise PublicationValidationError('Unsupported workflow version.')
        if fall_data.get('patientId') != workflow.patient_id:
            raise PublicationValidationError('Fall patientId does not match workflow.')
        if fall_data.get('sourceNamespace') != workflow.source_namespace:
            raise PublicationValidationError(
                'Fall sourceNamespace does not match workflow binding.'
            )
        runtime = str(
            fall_data.get('runtimeEventId') or fall_data.get('sourceRecordKey')
        )
        if runtime != workflow.runtime_event_id:
            raise PublicationValidationError(
                'Fall runtime event id does not match workflow.'
            )
        if str(fall_data.get('sourceRecordKey')) != workflow.source_record_key:
            raise PublicationValidationError(
                'Fall sourceRecordKey does not match workflow.'
            )

    def list_timely_commands(
        self, *, patient_id: str, fall_document_id: str, deadline_at: datetime
    ) -> list[TimelyCommand]:
        patient_id = require_safe_patient_id(patient_id)
        fall_document_id = require_safe_document_id(
            fall_document_id, field='fallDocumentId'
        )
        timely: list[TimelyCommand] = []
        for command_id, stored in self.storage.list_documents(
            commands_collection_path(patient_id)
        ):
            try:
                command = validate_patient_command_payload(
                    stored.data,
                    expected_patient_id=patient_id,
                    expected_command_id=command_id,
                )
            except PublicationValidationError:
                continue
            if command['fallDocumentId'] != fall_document_id:
                continue
            submitted_at = parse_workflow_timestamp(command['submittedAt'])
            if command_is_timely(submitted_at=submitted_at, deadline_at=deadline_at):
                timely.append(
                    TimelyCommand(
                        command_id=command['commandId'],
                        action=command['action'],
                        submitted_at=submitted_at,
                        fall_document_id=fall_document_id,
                        patient_id=patient_id,
                    )
                )
        return timely

    def _close_admission(self, workflow: FallResponseWorkflow) -> Mapping[str, Any]:
        """Server-side admission close (Firestore create-only decision doc).

        After this succeeds, client command creates for the fall are denied by
        rules. Commands accepted before close remain listable and must be
        included in arbitration.
        """
        if self.test_before_admission_close is not None:
            hook = self.test_before_admission_close
            self.test_before_admission_close = None
            hook()

        path = decision_path(workflow.patient_id, workflow.fall_document_id)
        existing = self.storage.get(path)
        if existing is not None:
            self._publish_workflow_projection(
                workflow, status=PROJECTION_STATUS_PROCESSING
            )
            return existing.data
        payload = {
            'schemaVersion': DECISION_SCHEMA_VERSION,
            'patientId': workflow.patient_id,
            'fallDocumentId': workflow.fall_document_id,
            'phase': DECISION_ADMISSION_CLOSED,
            'closedAt': format_workflow_timestamp(self.clock.now()),
            'sourceNamespace': workflow.source_namespace,
            'runtimeEventId': workflow.runtime_event_id,
        }
        try:
            self.storage.commit(
                [WriteOp(path=path, data=payload, require_absent=True)]
            )
        except PreconditionFailed:
            raced = self.storage.get(path)
            if raced is None:
                raise
            self._publish_workflow_projection(
                workflow, status=PROJECTION_STATUS_PROCESSING
            )
            return raced.data
        stored = self.storage.get(path)
        if stored is None:
            raise PublicationValidationError('Admission close write missing on read-back.')
        self._publish_workflow_projection(
            workflow, status=PROJECTION_STATUS_PROCESSING
        )
        return stored.data

    def _result_from_durable(
        self,
        workflow: FallResponseWorkflow,
        *,
        requested_command_id: str | None = None,
        timeout_request: bool = False,
    ) -> ProcessResult:
        journal = self._journal_store(
            workflow.patient_id, workflow.fall_document_id
        ).load()
        if journal is not None and journal.phase != JOURNAL_COMPLETED:
            return self._resume_journal(workflow)

        winner_id = workflow.applied_command_id
        if journal is not None:
            winner_id = journal.winning_command_id

        if timeout_request:
            if workflow.applied_action == PROCESSOR_ONLY_ACTION:
                return ProcessResult(
                    outcome=OUTCOME_TIMEOUT_NOOP_ALREADY_RESOLVED,
                    action=PROCESSOR_ONLY_ACTION,
                    fall_document_id=workflow.fall_document_id,
                    clinical_resolved_at=workflow.clinical_resolved_at,
                    risk_document_id=workflow.risk_document_id,
                    winning_command_id=None,
                )
            return ProcessResult(
                outcome=OUTCOME_TIMEOUT_NOOP_ALREADY_RESOLVED,
                action=workflow.applied_action,
                fall_document_id=workflow.fall_document_id,
                clinical_resolved_at=workflow.clinical_resolved_at,
                risk_document_id=workflow.risk_document_id,
                detail='already resolved by patient response',
                winning_command_id=winner_id,
            )

        if requested_command_id is not None and winner_id == requested_command_id:
            return ProcessResult(
                outcome=OUTCOME_NOOP_DUPLICATE,
                action=workflow.applied_action,
                command_id=requested_command_id,
                fall_document_id=workflow.fall_document_id,
                clinical_resolved_at=workflow.clinical_resolved_at,
                risk_document_id=workflow.risk_document_id,
                winning_command_id=winner_id,
            )
        if requested_command_id is not None and winner_id != requested_command_id:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_CONFLICT,
                action=None,
                command_id=requested_command_id,
                fall_document_id=workflow.fall_document_id,
                clinical_resolved_at=workflow.clinical_resolved_at,
                risk_document_id=workflow.risk_document_id,
                detail=f'winning command is {winner_id!r}',
                winning_command_id=winner_id,
            )
        return ProcessResult(
            outcome=OUTCOME_REJECTED_ALREADY_RESOLVED,
            action=workflow.applied_action,
            command_id=requested_command_id,
            fall_document_id=workflow.fall_document_id,
            clinical_resolved_at=workflow.clinical_resolved_at,
            risk_document_id=workflow.risk_document_id,
            winning_command_id=winner_id,
        )

    def _build_decision_journal(
        self,
        workflow: FallResponseWorkflow,
        *,
        action: str,
        winning_command_id: str | None,
        clinical_resolved: datetime,
        outcome: str,
        fall_version: str,
    ) -> PublicationJournal:
        engine_store = self._engine_store(workflow.patient_id)
        record = engine_store.load()
        if record is None:
            raise PublicationValidationError(
                'Authoritative patient engine missing; cannot resolve.'
            )
        engine = EFRPSPatientDecisionEngine.from_state(record.engine_state)
        matching = [
            event
            for event in engine.events
            if event.event_id == workflow.fall_document_id
        ]
        if len(matching) != 1:
            raise PublicationValidationError(
                f'Engine state missing unique fall document '
                f'{workflow.fall_document_id!r}.'
            )
        if matching[0].status in FINAL_STATUSES:
            raise PublicationConflictError(
                'Engine event already final before decision journal create.'
            )
        FallConfirmationEngine().resolve(matching[0], action, clinical_resolved)

        sequences = dict(record.namespace_risk_sequences)
        next_seq = int(sequences.get(workflow.source_namespace, 0)) + 1
        allocation = AllocationState(
            patient_id=workflow.patient_id,
            install_id=workflow.install_id,
            allocation_epoch=workflow.allocation_epoch,
            risk_sequence=next_seq - 1,
        )
        binding = NamespaceBinding(
            patient_id=workflow.patient_id,
            install_id=workflow.install_id,
            allocation_epoch=workflow.allocation_epoch,
        )
        projector = PatientRecordProjector(binding, allocation=allocation)
        publishable = _publishable_event(
            matching[0], source_record_key=workflow.source_record_key
        )
        fall_doc = projector.project_fall_event(publishable)
        if fall_doc.document_id != workflow.fall_document_id:
            raise PublicationValidationError(
                'Projected fall document id does not match armed fallDocumentId.'
            )
        if fall_doc.data.get('runtimeEventId') != workflow.runtime_event_id:
            raise PublicationValidationError('Published runtimeEventId mismatch.')
        if fall_doc.data.get('sourceNamespace') != workflow.source_namespace:
            raise PublicationValidationError('Published sourceNamespace mismatch.')
        risk_snapshot = engine.calculate_risk(clinical_resolved)
        risk_doc = projector.project_risk_snapshot(risk_snapshot, sequence=next_seq)
        return PublicationJournal(
            version=JOURNAL_VERSION,
            patient_id=workflow.patient_id,
            fall_document_id=workflow.fall_document_id,
            action=action,
            winning_command_id=winning_command_id,
            clinical_resolved_at=clinical_resolved.isoformat(),
            risk_document_id=risk_doc.document_id,
            risk_sequence=next_seq,
            source_namespace=workflow.source_namespace,
            fall_payload=deepcopy(fall_doc.data),
            risk_payload=deepcopy(risk_doc.data),
            engine_state_after=engine.export_state(),
            engine_version_before=record.version,
            engine_version_after=record.version + 1,
            outcome=outcome,
            phase=JOURNAL_DECIDED,
            expected_fall_version=fall_version,
        )

    def _publish_fall_from_journal(self, journal: PublicationJournal) -> None:
        self._require_active_profile(journal.patient_id)
        publisher = self._publisher(journal.patient_id)
        fall_doc = ProjectedDocument(
            collection='fallEvents',
            document_id=journal.fall_document_id,
            data=deepcopy(journal.fall_payload),
        )
        try:
            result = publisher.publish_document(fall_doc)
        except PublicationConflictError:
            existing = self.storage.get(
                fall_path(journal.patient_id, journal.fall_document_id)
            )
            if existing is None:
                raise
            if existing.data.get('confirmationResult') == journal.action and (
                existing.data.get('status') in FINAL_STATUSES
            ):
                return
            raise
        if not (result.updated or result.written or result.noop):
            raise PublicationValidationError('Unexpected empty fall publish result.')

    def _publish_risk_from_journal(self, journal: PublicationJournal) -> None:
        self._require_active_profile(journal.patient_id)
        publisher = self._publisher(journal.patient_id)
        risk_doc = ProjectedDocument(
            collection='riskSnapshots',
            document_id=journal.risk_document_id,
            data=deepcopy(journal.risk_payload),
        )
        result = publisher.publish_document(risk_doc)
        if not (result.written or result.noop):
            raise PublicationValidationError('Unexpected empty risk publish result.')

    def _complete_journal(
        self, workflow: FallResponseWorkflow, journal: PublicationJournal
    ) -> ProcessResult:
        engine_store = self._engine_store(workflow.patient_id)
        record = engine_store.load()
        decision_id = decision_fingerprint(journal)
        sequences = dict(record.namespace_risk_sequences) if record else {}
        sequences[journal.source_namespace] = max(
            int(sequences.get(journal.source_namespace, 0)),
            journal.risk_sequence,
        )
        bindings = list(record.event_bindings) if record else []
        applied = list(record.applied_decision_ids) if record else []
        next_record = PatientEngineRecord(
            version=journal.engine_version_after,
            patient_id=journal.patient_id,
            engine_state=deepcopy(journal.engine_state_after),
            namespace_risk_sequences=sequences,
            event_bindings=bindings,
            applied_decision_ids=applied,
        )
        ok = engine_store.apply_decision(
            expected_version=journal.engine_version_before,
            next_record=next_record,
            decision_id=decision_id,
            require_event_final=(journal.fall_document_id, journal.action),
        )
        if not ok:
            current = engine_store.load()
            if current is None or decision_id not in current.applied_decision_ids:
                raise PublicationValidationError(
                    'Failed to persist authoritative patient engine after resolution.'
                )

        # Verify resolution is present before marking journal completed.
        verified = engine_store.load()
        if verified is None or decision_id not in verified.applied_decision_ids:
            raise PublicationValidationError(
                'Refusing journal completion: decision missing from engine record.'
            )

        workflow.status = WORKFLOW_RESOLVED
        workflow.outcome = journal.outcome
        workflow.applied_action = journal.action
        workflow.applied_command_id = journal.winning_command_id
        workflow.clinical_resolved_at = journal.clinical_resolved_at
        workflow.risk_document_id = journal.risk_document_id
        self._workflow_store(workflow.patient_id, workflow.fall_document_id).save(
            workflow
        )

        receipt = ProcessorReceipt(
            version=RECEIPT_VERSION,
            patient_id=journal.patient_id,
            fall_document_id=journal.fall_document_id,
            command_id=journal.winning_command_id,
            action=journal.action,
            outcome=journal.outcome,
            clinical_resolved_at=journal.clinical_resolved_at,
            risk_document_id=journal.risk_document_id,
            winning_command_id=journal.winning_command_id,
        )
        self._receipt_store(journal.patient_id).save(receipt)

        journal.phase = JOURNAL_COMPLETED
        self._journal_store(journal.patient_id, journal.fall_document_id).save(
            journal
        )
        # Client projections only after the journal is durably completed.
        self._publish_completed_projections(workflow, journal)
        # Alert publication is post-clinical for this fall only.
        self._ensure_caretaker_emergency_alert(journal)
        return ProcessResult(
            outcome=journal.outcome,
            action=journal.action,
            command_id=journal.winning_command_id,
            fall_document_id=journal.fall_document_id,
            clinical_resolved_at=journal.clinical_resolved_at,
            risk_document_id=journal.risk_document_id,
            winning_command_id=journal.winning_command_id,
        )

    def _resume_journal(self, workflow: FallResponseWorkflow) -> ProcessResult:
        store = self._journal_store(workflow.patient_id, workflow.fall_document_id)
        journal = store.load()
        if journal is None:
            raise PublicationValidationError('Missing journal during resume.')
        if journal.phase == JOURNAL_COMPLETED:
            workflow = (
                self._workflow_store(
                    workflow.patient_id, workflow.fall_document_id
                ).load()
                or workflow
            )
            if not journal.projections_published:
                self._publish_completed_projections(workflow, journal)
            # This fall only — not other patients' outstanding alerts.
            if not journal.alerts_published:
                journal = store.load() or journal
                self._ensure_caretaker_emergency_alert(journal)
            return self._result_from_durable(workflow)

        if journal.phase == JOURNAL_DECIDED:
            self._publish_fall_from_journal(journal)
            journal.phase = JOURNAL_FALL_PUBLISHED
            store.save(journal)
            if self.test_fail_after_fall_publish:
                self.test_fail_after_fall_publish = False
                raise RuntimeError('labeled fault: interrupted after fall publish')

        journal = store.load()
        assert journal is not None
        if journal.phase == JOURNAL_FALL_PUBLISHED:
            self._publish_risk_from_journal(journal)
            journal.phase = JOURNAL_RISK_PUBLISHED
            store.save(journal)
            if self.test_fail_after_risk_publish:
                self.test_fail_after_risk_publish = False
                raise RuntimeError('labeled fault: interrupted after risk publish')

        journal = store.load()
        assert journal is not None
        if journal.phase == JOURNAL_RISK_PUBLISHED:
            return self._complete_journal(workflow, journal)
        if journal.phase == JOURNAL_COMPLETED:
            workflow = (
                self._workflow_store(
                    workflow.patient_id, workflow.fall_document_id
                ).load()
                or workflow
            )
            return self._result_from_durable(workflow)
        raise PublicationValidationError(f'Unknown journal phase {journal.phase!r}.')

    def _arbitrate_closed_admission(
        self, workflow: FallResponseWorkflow
    ) -> ProcessResult:
        """List+decide only after Firestore admission close (stable command set)."""
        journal_existing = self._journal_store(
            workflow.patient_id, workflow.fall_document_id
        ).load()
        if journal_existing is not None:
            return self._resume_journal(workflow)

        fall_stored = self.storage.get(
            fall_path(workflow.patient_id, workflow.fall_document_id)
        )
        if fall_stored is None:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_INVALID_TARGET,
                fall_document_id=workflow.fall_document_id,
                detail='fall document missing',
            )
        self._validate_workflow_binding(workflow, fall_stored.data)
        if fall_stored.data.get('status') in FINAL_STATUSES:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_ALREADY_RESOLVED,
                action=fall_stored.data.get('confirmationResult'),
                fall_document_id=workflow.fall_document_id,
                winning_command_id=workflow.applied_command_id,
            )

        deadline_at = parse_workflow_timestamp(workflow.deadline_at)
        timely = self.list_timely_commands(
            patient_id=workflow.patient_id,
            fall_document_id=workflow.fall_document_id,
            deadline_at=deadline_at,
        )
        winner = select_winning_timely_command(timely)
        armed_at = parse_workflow_timestamp(workflow.armed_at)
        started_at = parse_clinical_naive(workflow.clinical_started_at)
        if winner is not None:
            workflow_anchor = (
                winner.submitted_at if winner.submitted_at >= armed_at else armed_at
            )
            clinical_resolved = clinical_resolved_at(
                started_at=started_at,
                armed_at=armed_at,
                workflow_now=workflow_anchor,
            )
            action = winner.action
            command_id = winner.command_id
            outcome = OUTCOME_APPLIED
        else:
            now = self.clock.now()
            if now < deadline_at:
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_INVALID_TARGET,
                    fall_document_id=workflow.fall_document_id,
                    detail='deadline not reached and no timely command',
                )
            clinical_resolved = clinical_resolved_at(
                started_at=started_at,
                armed_at=armed_at,
                workflow_now=now,
            )
            action = PROCESSOR_ONLY_ACTION
            command_id = None
            outcome = OUTCOME_TIMEOUT_APPLIED

        candidate = self._build_decision_journal(
            workflow,
            action=action,
            winning_command_id=command_id,
            clinical_resolved=clinical_resolved,
            outcome=outcome,
            fall_version=fall_stored.version,
        )
        if self.test_fail_during_journal_create:
            self.test_fail_during_journal_create = False
            raise RuntimeError('labeled fault: interrupted during journal create')
        journal = self._journal_store(
            workflow.patient_id, workflow.fall_document_id
        ).try_create(candidate)
        if (
            journal.action != candidate.action
            or journal.winning_command_id != candidate.winning_command_id
            or journal.clinical_resolved_at != candidate.clinical_resolved_at
        ):
            return self._resume_journal(workflow)
        return self._resume_journal(workflow)

    def process_command(
        self,
        *,
        patient_id: str,
        command_id: str,
    ) -> ProcessResult:
        patient_id = require_safe_patient_id(patient_id)
        command_id = require_safe_document_id(command_id, field='commandId')
        try:
            self._require_active_profile(patient_id)
        except PublicationValidationError as exc:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_INVALID_TARGET,
                command_id=command_id,
                detail=str(exc),
            )

        cmd_stored = self.storage.get(command_path(patient_id, command_id))
        if cmd_stored is None:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_INVALID_TARGET,
                command_id=command_id,
                detail='command document missing',
            )
        try:
            command = validate_patient_command_payload(
                cmd_stored.data,
                expected_patient_id=patient_id,
                expected_command_id=command_id,
            )
        except PublicationValidationError as exc:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_INVALID_TARGET,
                command_id=command_id,
                detail=str(exc),
            )

        fall_document_id = command['fallDocumentId']
        with self._patient_operation(patient_id):
            self._resume_outstanding_unlocked(patient_id)
            store = self._workflow_store(patient_id, fall_document_id)
            workflow = store.load()
            if workflow is None:
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_INVALID_TARGET,
                    command_id=command_id,
                    fall_document_id=fall_document_id,
                    detail='workflow not armed',
                )
            if workflow.patient_id != patient_id:
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_INVALID_TARGET,
                    command_id=command_id,
                    fall_document_id=fall_document_id,
                    detail='workflow patient mismatch',
                )

            journal = self._journal_store(patient_id, fall_document_id).load()
            if journal is not None and journal.phase != JOURNAL_COMPLETED:
                return self._resume_journal(workflow)
            if workflow.status == WORKFLOW_RESOLVED:
                # Retry this fall's pending alert only (post-clinical).
                self._ensure_alert_for_fall(patient_id, fall_document_id)
                return self._result_from_durable(
                    workflow, requested_command_id=command_id
                )

            deadline_at = parse_workflow_timestamp(workflow.deadline_at)
            submitted_at = parse_workflow_timestamp(command['submittedAt'])
            if not command_is_timely(
                submitted_at=submitted_at, deadline_at=deadline_at
            ):
                self._publish_command_receipt_projection(
                    patient_id=patient_id,
                    fall_document_id=fall_document_id,
                    command_id=command_id,
                    action=command['action'],
                    outcome=OUTCOME_REJECTED_LATE,
                    detail='submittedAt after deadlineAt',
                )
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_LATE,
                    action=command['action'],
                    command_id=command_id,
                    fall_document_id=fall_document_id,
                    detail='submittedAt after deadlineAt',
                )

            # Close admission (server), then arbitrate the stable accepted set.
            self._close_admission(workflow)
            result = self._arbitrate_closed_admission(workflow)
            if (
                result.outcome == OUTCOME_APPLIED
                and result.winning_command_id != command_id
            ):
                # Loser receipt is also published with completed projections.
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_CONFLICT,
                    action=command['action'],
                    command_id=command_id,
                    fall_document_id=fall_document_id,
                    clinical_resolved_at=result.clinical_resolved_at,
                    risk_document_id=result.risk_document_id,
                    detail=f'winning command is {result.winning_command_id!r}',
                    winning_command_id=result.winning_command_id,
                )
            if result.outcome == OUTCOME_APPLIED:
                result.command_id = command_id
            return result

    def process_timeout(
        self,
        *,
        patient_id: str,
        fall_document_id: str,
    ) -> ProcessResult:
        patient_id = require_safe_patient_id(patient_id)
        fall_document_id = require_safe_document_id(
            fall_document_id, field='fallDocumentId'
        )
        try:
            self._require_active_profile(patient_id)
        except PublicationValidationError as exc:
            return ProcessResult(
                outcome=OUTCOME_REJECTED_INVALID_TARGET,
                fall_document_id=fall_document_id,
                detail=str(exc),
            )

        with self._patient_operation(patient_id):
            self._resume_outstanding_unlocked(patient_id)
            store = self._workflow_store(patient_id, fall_document_id)
            workflow = store.load()
            if workflow is None:
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_INVALID_TARGET,
                    fall_document_id=fall_document_id,
                    detail='workflow not armed',
                )

            journal = self._journal_store(patient_id, fall_document_id).load()
            if journal is not None and journal.phase != JOURNAL_COMPLETED:
                return self._resume_journal(workflow)
            if workflow.status == WORKFLOW_RESOLVED:
                self._ensure_alert_for_fall(patient_id, fall_document_id)
                return self._result_from_durable(workflow, timeout_request=True)

            now = self.clock.now()
            deadline_at = parse_workflow_timestamp(workflow.deadline_at)
            if now < deadline_at:
                return ProcessResult(
                    outcome=OUTCOME_REJECTED_INVALID_TARGET,
                    fall_document_id=fall_document_id,
                    detail='deadline not reached',
                )

            # Admission close is the server boundary; then list the closed set.
            self._close_admission(workflow)
            return self._arbitrate_closed_admission(workflow)

    def process_due(
        self,
        *,
        patient_id: str,
        fall_document_id: str,
        command_ids: list[str] | None = None,
    ) -> list[ProcessResult]:
        """Process when due: timely responses may close admission before deadline.

        After deadline, ``process_timeout`` closes admission then arbitrates.
        ``command_ids`` is ignored; discovery after close is authoritative.
        """
        del command_ids
        patient_id = require_safe_patient_id(patient_id)
        fall_document_id = require_safe_document_id(
            fall_document_id, field='fallDocumentId'
        )
        with self._patient_operation(patient_id):
            workflow = self._workflow_store(patient_id, fall_document_id).load()
            if workflow is None:
                return [
                    ProcessResult(
                        outcome=OUTCOME_REJECTED_INVALID_TARGET,
                        fall_document_id=fall_document_id,
                        detail='workflow not armed',
                    )
                ]
            deadline_at = parse_workflow_timestamp(workflow.deadline_at)
            if self.clock.now() < deadline_at:
                timely = self.list_timely_commands(
                    patient_id=patient_id,
                    fall_document_id=fall_document_id,
                    deadline_at=deadline_at,
                )
                winner = select_winning_timely_command(timely)
                if winner is None:
                    return [
                        ProcessResult(
                            outcome=OUTCOME_REJECTED_INVALID_TARGET,
                            fall_document_id=fall_document_id,
                            detail='deadline not reached',
                        )
                    ]
                # Reentrant patient lock: process_command holds the same lock.
                return [
                    self.process_command(
                        patient_id=patient_id, command_id=winner.command_id
                    )
                ]
            return [
                self.process_timeout(
                    patient_id=patient_id, fall_document_id=fall_document_id
                )
            ]
