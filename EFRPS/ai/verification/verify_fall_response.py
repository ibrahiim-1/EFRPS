"""Focused Stage-1 fall-response processor checks (no TFLite, no Flutter).

Run from ``EFRPS/``:

  python -m ai.verification.verify_fall_response
"""

from __future__ import annotations

import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.fall_events import STATUS_POSSIBLE_FALL
from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import (
    JOURNAL_COMPLETED,
    OUTCOME_APPLIED,
    OUTCOME_NOOP_DUPLICATE,
    OUTCOME_REJECTED_ALREADY_RESOLVED,
    OUTCOME_REJECTED_CONFLICT,
    OUTCOME_REJECTED_INVALID_TARGET,
    OUTCOME_REJECTED_LATE,
    OUTCOME_TIMEOUT_APPLIED,
    OUTCOME_TIMEOUT_NOOP_ALREADY_RESOLVED,
    PROJECTION_STATUS_ARMED,
    PROJECTION_STATUS_COMPLETED,
    PROJECTION_STATUS_PROCESSING,
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    FixedClock,
    FallResponseWorkflowStore,
    PatientEngineStore,
    ProcessorReceiptStore,
    PublicationJournalStore,
    clinical_resolved_at,
    command_is_timely,
    receipt_projection_path,
    require_response_window,
    select_winning_timely_command,
    workflow_projection_path,
    TimelyCommand,
)
from ai.runtime.records.fall_response_processor import (
    FallResponseProcessor,
    ProcessResult,
    seed_patient_command,
)
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.publisher import PatientRecordPublisher
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp

PATIENT = 'fall_resp_proc_patient_1'
INSTALL = 'install_fall_resp_proc'
EPOCH = 'epoch_fall_resp_proc_1'
NAMESPACE = f'{INSTALL}:{EPOCH}'
RUNTIME_EVENT = 'PFE_0001'
FALL_DOC = document_id_for(NAMESPACE, RUNTIME_EVENT)
CLINICAL_START = datetime(2026, 3, 2, 10, 0, 0, 995000)
WORKFLOW_T0 = datetime(2026, 10, 12, 0, 0, 0, tzinfo=timezone.utc)


def _engine_state(event_id: str = RUNTIME_EVENT, started: datetime = CLINICAL_START) -> dict:
    engine = EFRPSPatientDecisionEngine(PATIENT)
    engine.create_possible_fall_event(
        event_id=event_id,
        started_at=started,
        peak_probability=0.91,
        positive_window_count=2,
    )
    return engine.export_state()


def _seed_fall(
    storage: InMemoryRecordStorage,
    *,
    patient_id: str = PATIENT,
    install: str = INSTALL,
    epoch: str = EPOCH,
    runtime_event: str = RUNTIME_EVENT,
    clinical_start: datetime = CLINICAL_START,
    seed_user: bool = True,
    user_status: str = 'active',
    user_role: str = 'patient',
) -> str:
    namespace = f'{install}:{epoch}'
    fall_doc = document_id_for(namespace, runtime_event)
    binding = NamespaceBinding(
        patient_id=patient_id, install_id=install, allocation_epoch=epoch
    )
    allocation = AllocationState(
        patient_id=patient_id,
        install_id=install,
        allocation_epoch=epoch,
        risk_sequence=0,
    )
    projector = PatientRecordProjector(binding, allocation=allocation)
    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=runtime_event,
        started_at=clinical_start,
        peak_probability=0.91,
        positive_window_count=2,
    )
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == fall_doc
    storage.commit(
        [
            WriteOp(
                path=f'patients/{patient_id}/fallEvents/{fall_doc}',
                data=dict(fall.data),
                require_absent=True,
            )
        ]
    )
    if seed_user and storage.get(f'users/{patient_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{patient_id}',
                    data={
                        'displayName': 'Fall Resp',
                        'email': f'{patient_id}@efrps.local',
                        'role': user_role,
                        'status': user_status,
                    },
                    require_absent=True,
                )
            ]
        )
    return fall_doc


def _profile_lookup(storage: InMemoryRecordStorage):
    def lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    return lookup


def _processor(tmp: str, clock: FixedClock, storage: InMemoryRecordStorage | None = None):
    storage = storage or InMemoryRecordStorage()
    if storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}') is None:
        _seed_fall(storage)
    return FallResponseProcessor(
        storage,
        state_dir=tmp,
        profile_lookup=_profile_lookup(storage),
        clock=clock,
    ), storage


class ContractChecks(unittest.TestCase):
    def test_response_window_required_and_test_default_labeled(self):
        with self.assertRaises(PublicationValidationError):
            require_response_window(None)
        self.assertEqual(
            TEST_ONLY_DEFAULT_RESPONSE_WINDOW, timedelta(seconds=30)
        )

    def test_clinical_mapping_and_timely_policy(self):
        armed = WORKFLOW_T0
        started = CLINICAL_START
        resolved = clinical_resolved_at(
            started_at=started,
            armed_at=armed,
            workflow_now=armed + timedelta(seconds=5),
        )
        self.assertEqual(resolved, started + timedelta(seconds=5))
        deadline = armed + timedelta(seconds=30)
        self.assertTrue(
            command_is_timely(submitted_at=deadline, deadline_at=deadline)
        )
        self.assertFalse(
            command_is_timely(
                submitted_at=deadline + timedelta(milliseconds=1),
                deadline_at=deadline,
            )
        )

    def test_winning_command_order(self):
        t = WORKFLOW_T0
        winner = select_winning_timely_command(
            [
                TimelyCommand('cmd_b', 'CALL_FOR_HELP', t + timedelta(seconds=2), FALL_DOC, PATIENT),
                TimelyCommand('cmd_a', 'IM_OK', t + timedelta(seconds=1), FALL_DOC, PATIENT),
                TimelyCommand('cmd_c', 'IM_OK', t + timedelta(seconds=1), FALL_DOC, PATIENT),
            ]
        )
        self.assertEqual(winner.command_id, 'cmd_a')


class ProcessorChecks(unittest.TestCase):
    def test_im_ok_and_call_for_help(self):
        for action, status in (
            ('IM_OK', 'DISMISSED'),
            ('CALL_FOR_HELP', 'EMERGENCY_USER_REQUESTED'),
        ):
            with self.subTest(action=action), TemporaryDirectory() as tmp:
                clock = FixedClock(WORKFLOW_T0)
                proc, storage = _processor(tmp, clock)
                proc.arm(
                    patient_id=PATIENT,
                    fall_document_id=FALL_DOC,
                    engine_state=_engine_state(),
                    response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
                )
                seed_patient_command(
                    storage,
                    patient_id=PATIENT,
                    command_id=f'cmd_{action.lower()}',
                    fall_document_id=FALL_DOC,
                    action=action,
                    submitted_at=clock.now() + timedelta(seconds=2),
                )
                clock.advance(timedelta(seconds=2))
                result = proc.process_command(
                    patient_id=PATIENT, command_id=f'cmd_{action.lower()}'
                )
                self.assertEqual(result.outcome, OUTCOME_APPLIED)
                fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
                self.assertEqual(fall.data['status'], status)
                self.assertEqual(fall.data['confirmationResult'], action)
                risk = storage.get(
                    f'patients/{PATIENT}/riskSnapshots/{result.risk_document_id}'
                )
                self.assertIsNotNone(risk)
                receipt = ProcessorReceiptStore(
                    Path(tmp) / PATIENT / 'receipts'
                ).load_for(
                    fall_document_id=FALL_DOC,
                    command_id=f'cmd_{action.lower()}',
                    action=action,
                )
                self.assertIsNotNone(receipt)
                self.assertEqual(receipt.outcome, OUTCOME_APPLIED)

    def test_timeout_no_response(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=10),
            )
            clock.advance(timedelta(seconds=11))
            result = proc.process_timeout(
                patient_id=PATIENT, fall_document_id=FALL_DOC
            )
            self.assertEqual(result.outcome, OUTCOME_TIMEOUT_APPLIED)
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'EMERGENCY_NO_RESPONSE')

    def test_timeout_first_still_honors_timely_stored_command(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=10),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_timely',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=3),
            )
            clock.advance(timedelta(seconds=20))
            result = proc.process_timeout(
                patient_id=PATIENT, fall_document_id=FALL_DOC
            )
            self.assertEqual(result.outcome, OUTCOME_APPLIED)
            self.assertEqual(result.action, 'IM_OK')
            self.assertEqual(result.winning_command_id, 'cmd_timely')
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['confirmationResult'], 'IM_OK')

    def test_deadline_equality_is_timely(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=10),
            )
            deadline = WORKFLOW_T0 + timedelta(seconds=10)
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_edge',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=deadline,
            )
            clock.advance(timedelta(seconds=10))
            result = proc.process_timeout(
                patient_id=PATIENT, fall_document_id=FALL_DOC
            )
            self.assertEqual(result.outcome, OUTCOME_APPLIED)
            self.assertEqual(result.action, 'CALL_FOR_HELP')

    def test_competing_timely_commands_deterministic_winner(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_b',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_a',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            # Process later command first — closes admission and applies winner cmd_a.
            conflict = proc.process_command(patient_id=PATIENT, command_id='cmd_b')
            self.assertEqual(conflict.outcome, OUTCOME_REJECTED_CONFLICT)
            self.assertEqual(conflict.winning_command_id, 'cmd_a')
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['confirmationResult'], 'IM_OK')
            applied = proc.process_command(patient_id=PATIENT, command_id='cmd_a')
            self.assertEqual(applied.outcome, OUTCOME_NOOP_DUPLICATE)
            self.assertEqual(applied.winning_command_id, 'cmd_a')
            # Same-action non-winner must read durable winner (not empty risk).
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_a2',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1, milliseconds=500),
            )
            again = proc.process_command(patient_id=PATIENT, command_id='cmd_a2')
            self.assertIn(
                again.outcome,
                {OUTCOME_REJECTED_CONFLICT, OUTCOME_REJECTED_ALREADY_RESOLVED},
            )
            self.assertEqual(again.winning_command_id, 'cmd_a')
            self.assertEqual(again.risk_document_id, applied.risk_document_id)

    def test_duplicate_and_conflict(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_a',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_b',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            first = proc.process_command(patient_id=PATIENT, command_id='cmd_a')
            self.assertEqual(first.outcome, OUTCOME_APPLIED)
            dup = proc.process_command(patient_id=PATIENT, command_id='cmd_a')
            self.assertEqual(dup.outcome, OUTCOME_NOOP_DUPLICATE)
            conflict = proc.process_command(
                patient_id=PATIENT, command_id='cmd_b'
            )
            self.assertEqual(conflict.outcome, OUTCOME_REJECTED_CONFLICT)

    def test_late_command_rejected(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=5),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_late',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=6),
            )
            result = proc.process_command(
                patient_id=PATIENT, command_id='cmd_late'
            )
            self.assertEqual(result.outcome, OUTCOME_REJECTED_LATE)

    def test_restart_preserves_deadline(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            first = proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=30),
            )
            clock.advance(timedelta(seconds=10))
            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            resumed = proc2.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=30),
            )
            self.assertEqual(resumed.armed_at, first.armed_at)
            self.assertEqual(resumed.deadline_at, first.deadline_at)
            store = FallResponseWorkflowStore(
                Path(tmp) / PATIENT / 'workflows' / f'{FALL_DOC}.json'
            )
            self.assertEqual(store.load().deadline_at, first.deadline_at)

    def test_publication_interrupt_recovers_on_new_processor(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_ok',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_after_fall_publish = True
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_ok')
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'DISMISSED')
            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertEqual(journal.phase, 'fall_published')
            risk_before = storage.get(
                f'patients/{PATIENT}/riskSnapshots/{journal.risk_document_id}'
            )
            self.assertIsNone(risk_before)

            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            recovered = proc2.process_command(
                patient_id=PATIENT, command_id='cmd_ok'
            )
            self.assertIn(
                recovered.outcome, {OUTCOME_APPLIED, OUTCOME_NOOP_DUPLICATE}
            )
            self.assertEqual(recovered.risk_document_id, journal.risk_document_id)
            self.assertEqual(
                recovered.clinical_resolved_at, journal.clinical_resolved_at
            )
            risk = storage.get(
                f'patients/{PATIENT}/riskSnapshots/{journal.risk_document_id}'
            )
            self.assertIsNotNone(risk)
            # Retry does not mint a second risk document id.
            risks = storage.list_documents(
                f'patients/{PATIENT}/riskSnapshots'
            )
            self.assertEqual(len(risks), 1)

    def test_two_falls_later_risk_includes_both_resolutions(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall1 = _seed_fall(
                storage, runtime_event='PFE_A', clinical_start=CLINICAL_START
            )
            fall2 = _seed_fall(
                storage,
                runtime_event='PFE_B',
                clinical_start=CLINICAL_START + timedelta(minutes=5),
                seed_user=False,
            )
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            state_a = _engine_state('PFE_A', CLINICAL_START)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall1,
                engine_state=state_a,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_a',
                fall_document_id=fall1,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            r1 = proc.process_command(patient_id=PATIENT, command_id='cmd_a')
            self.assertEqual(r1.outcome, OUTCOME_APPLIED)

            state_b = _engine_state(
                'PFE_B', CLINICAL_START + timedelta(minutes=5)
            )
            clock.advance(timedelta(seconds=5))
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall2,
                engine_state=state_b,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_b',
                fall_document_id=fall2,
                action='IM_OK',
                submitted_at=clock.now() + timedelta(seconds=1),
            )
            clock.advance(timedelta(seconds=1))
            r2 = proc.process_command(patient_id=PATIENT, command_id='cmd_b')
            self.assertEqual(r2.outcome, OUTCOME_APPLIED)
            risk2 = storage.get(
                f'patients/{PATIENT}/riskSnapshots/{r2.risk_document_id}'
            )
            self.assertGreaterEqual(risk2.data.get('total_fall_events'), 2)
            engine = PatientEngineStore(
                Path(tmp) / PATIENT / 'patient_engine.json'
            ).load()
            # Internal event ids are durable fall document ids.
            statuses = {
                item['event_id']: item['status']
                for item in engine.engine_state['fall_events']
            }
            self.assertEqual(statuses[fall1], 'EMERGENCY_USER_REQUESTED')
            self.assertEqual(statuses[fall2], 'DISMISSED')
            by_runtime = {
                b.runtime_event_id: b.fall_document_id for b in engine.event_bindings
            }
            self.assertEqual(by_runtime['PFE_A'], fall1)
            self.assertEqual(by_runtime['PFE_B'], fall2)
            self.assertNotEqual(r1.risk_document_id, r2.risk_document_id)
            self.assertEqual(
                engine.namespace_risk_sequences[NAMESPACE], 2
            )

    def test_missing_inactive_mismatched_profile_writes_nothing(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            # Missing lookup rejected at construction.
            with self.assertRaises(PublicationValidationError):
                FallResponseProcessor(storage, state_dir=tmp, profile_lookup=None)

            commits_before = storage.commit_count
            # Inactive profile: arm fails before clinical writes.
            storage.commit(
                [
                    WriteOp(
                        path=f'users/{PATIENT}',
                        data={
                            'displayName': 'X',
                            'email': 'x@efrps.local',
                            'role': 'patient',
                            'status': 'inactive',
                        },
                        expected_version=storage.get(f'users/{PATIENT}').version,
                    )
                ]
            )
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            with self.assertRaises(PublicationValidationError):
                proc.arm(
                    patient_id=PATIENT,
                    fall_document_id=FALL_DOC,
                    engine_state=_engine_state(),
                    response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
                )
            # Restore active, arm, then remove profile before process.
            storage.commit(
                [
                    WriteOp(
                        path=f'users/{PATIENT}',
                        data={
                            'displayName': 'X',
                            'email': 'x@efrps.local',
                            'role': 'patient',
                            'status': 'active',
                        },
                        expected_version=storage.get(f'users/{PATIENT}').version,
                    )
                ]
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_ok',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            storage.commit(
                [
                    WriteOp(
                        path=f'users/{PATIENT}',
                        data={
                            'displayName': 'X',
                            'email': 'x@efrps.local',
                            'role': 'caretaker',
                            'status': 'active',
                        },
                        expected_version=storage.get(f'users/{PATIENT}').version,
                    )
                ]
            )
            fall_version_before = storage.get(
                f'patients/{PATIENT}/fallEvents/{FALL_DOC}'
            ).version
            result = proc.process_command(patient_id=PATIENT, command_id='cmd_ok')
            self.assertEqual(result.outcome, OUTCOME_REJECTED_INVALID_TARGET)
            fall_after = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall_after.version, fall_version_before)
            self.assertEqual(fall_after.data['status'], STATUS_POSSIBLE_FALL)
            self.assertGreaterEqual(storage.commit_count, commits_before)

    def test_stale_possible_fall_cannot_reopen_resolved(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_ok',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.process_command(patient_id=PATIENT, command_id='cmd_ok')
            binding = NamespaceBinding(
                patient_id=PATIENT, install_id=INSTALL, allocation_epoch=EPOCH
            )
            allocation = AllocationState(
                patient_id=PATIENT,
                install_id=INSTALL,
                allocation_epoch=EPOCH,
                risk_sequence=0,
            )
            projector = PatientRecordProjector(binding, allocation=allocation)
            pending = EFRPSPatientDecisionEngine.from_state(_engine_state())
            stale = projector.project_fall_event(pending.events[0])
            publisher = PatientRecordPublisher(
                storage,
                patient_id=PATIENT,
                profile_lookup=_profile_lookup(storage),
            )
            with self.assertRaises(Exception):
                publisher.publish_document(stale)

    def test_historical_clinical_clock_does_not_auto_timeout_at_arm(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            workflow = proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=60),
            )
            self.assertEqual(workflow.status, 'armed')
            early = proc.process_timeout(
                patient_id=PATIENT, fall_document_id=FALL_DOC
            )
            self.assertEqual(early.detail, 'deadline not reached')
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], STATUS_POSSIBLE_FALL)

    def test_admission_close_race_command_landed_before_close_wins(self):
        """Pause before admission close; accepted command must not be overridden."""
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=timedelta(seconds=10),
            )
            clock.advance(timedelta(seconds=11))

            def land_command_before_close():
                seed_patient_command(
                    storage,
                    patient_id=PATIENT,
                    command_id='cmd_race_win',
                    fall_document_id=FALL_DOC,
                    action='IM_OK',
                    submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
                )

            proc.test_before_admission_close = land_command_before_close
            result = proc.process_timeout(
                patient_id=PATIENT, fall_document_id=FALL_DOC
            )
            self.assertEqual(result.outcome, OUTCOME_APPLIED)
            self.assertEqual(result.winning_command_id, 'cmd_race_win')
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['confirmationResult'], 'IM_OK')
            decision = storage.get(
                f'patients/{PATIENT}/fallResponseDecisions/{FALL_DOC}'
            )
            self.assertIsNotNone(decision)

    def test_interrupt_a_then_arm_b_resume_a_resolve_b(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall_a = _seed_fall(
                storage, runtime_event='PFE_A', clinical_start=CLINICAL_START
            )
            fall_b = _seed_fall(
                storage,
                runtime_event='PFE_B',
                clinical_start=CLINICAL_START + timedelta(minutes=5),
                seed_user=False,
            )
            proc_a = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc_a.arm(
                patient_id=PATIENT,
                fall_document_id=fall_a,
                engine_state=_engine_state('PFE_A', CLINICAL_START),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_a',
                fall_document_id=fall_a,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc_a.test_fail_after_fall_publish = True
            with self.assertRaises(RuntimeError):
                proc_a.process_command(patient_id=PATIENT, command_id='cmd_a')

            # B arms while A's journal is incomplete — must resume A first.
            proc_b = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc_b.arm(
                patient_id=PATIENT,
                fall_document_id=fall_b,
                engine_state=_engine_state(
                    'PFE_B', CLINICAL_START + timedelta(minutes=5)
                ),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            engine = PatientEngineStore(
                Path(tmp) / PATIENT / 'patient_engine.json'
            ).load()
            statuses = {
                e['event_id']: e['status'] for e in engine.engine_state['fall_events']
            }
            self.assertEqual(statuses[fall_a], 'EMERGENCY_USER_REQUESTED')

            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_b',
                fall_document_id=fall_b,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            r_b = proc_b.process_command(patient_id=PATIENT, command_id='cmd_b')
            self.assertEqual(r_b.outcome, OUTCOME_APPLIED)
            engine = PatientEngineStore(
                Path(tmp) / PATIENT / 'patient_engine.json'
            ).load()
            statuses = {
                e['event_id']: e['status'] for e in engine.engine_state['fall_events']
            }
            self.assertEqual(statuses[fall_a], 'EMERGENCY_USER_REQUESTED')
            self.assertEqual(statuses[fall_b], 'DISMISSED')
            risk = storage.get(
                f'patients/{PATIENT}/riskSnapshots/{r_b.risk_document_id}'
            )
            self.assertGreaterEqual(risk.data.get('total_fall_events'), 2)

    def test_two_processors_same_patient_state(self):
        import threading

        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            barrier = threading.Barrier(2)
            results: list[ProcessResult] = []
            lock = threading.Lock()

            def worker(command_id: str, action: str, submitted_offset: float):
                proc = FallResponseProcessor(
                    storage,
                    state_dir=tmp,
                    profile_lookup=_profile_lookup(storage),
                    clock=clock,
                )
                barrier.wait()
                result = proc.process_command(
                    patient_id=PATIENT, command_id=command_id
                )
                with lock:
                    results.append(result)

            proc0 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc0.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_p1',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_p2',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            t1 = threading.Thread(
                target=worker, args=('cmd_p1', 'IM_OK', 1.0)
            )
            t2 = threading.Thread(
                target=worker, args=('cmd_p2', 'CALL_FOR_HELP', 2.0)
            )
            t1.start()
            t2.start()
            t1.join()
            t2.join()
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['confirmationResult'], 'IM_OK')
            winners = [r for r in results if r.winning_command_id == 'cmd_p1']
            self.assertTrue(winners)
            risks = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks), 1)

    def test_projection_publish_and_recover_after_interrupt(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            armed = storage.get(workflow_projection_path(PATIENT, FALL_DOC))
            self.assertIsNotNone(armed)
            self.assertEqual(armed.data['status'], PROJECTION_STATUS_ARMED)
            self.assertTrue(armed.data['responseAvailable'])

            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_proj',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_after_projection_publish = True
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_proj')

            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertEqual(journal.phase, JOURNAL_COMPLETED)
            self.assertFalse(journal.projections_published)
            # Fall/risk published; completed projection must not precede journal flag.
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'DISMISSED')

            # Simulate projection write failure: journal complete, projections gone.
            for path in (
                workflow_projection_path(PATIENT, FALL_DOC),
                receipt_projection_path(PATIENT, 'cmd_proj'),
            ):
                storage._docs.pop(path, None)
                storage._versions.pop(path, None)

            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            recovered = proc2.process_command(
                patient_id=PATIENT, command_id='cmd_proj'
            )
            self.assertIn(
                recovered.outcome, {OUTCOME_APPLIED, OUTCOME_NOOP_DUPLICATE}
            )
            wf = storage.get(workflow_projection_path(PATIENT, FALL_DOC))
            self.assertEqual(wf.data['status'], PROJECTION_STATUS_COMPLETED)
            self.assertFalse(wf.data['responseAvailable'])
            receipt = storage.get(receipt_projection_path(PATIENT, 'cmd_proj'))
            self.assertEqual(receipt.data['outcome'], OUTCOME_APPLIED)
            journal2 = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal2.projections_published)

    def test_two_falls_concurrent_processors_same_patient(self):
        """Two distinct falls for one patient must both complete under the op lock."""
        import threading

        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall_a = _seed_fall(
                storage, runtime_event='PFE_A', clinical_start=CLINICAL_START
            )
            fall_b = _seed_fall(
                storage,
                runtime_event='PFE_B',
                clinical_start=CLINICAL_START + timedelta(minutes=5),
                seed_user=False,
            )
            proc0 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc0.arm(
                patient_id=PATIENT,
                fall_document_id=fall_a,
                engine_state=_engine_state('PFE_A', CLINICAL_START),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            proc0.arm(
                patient_id=PATIENT,
                fall_document_id=fall_b,
                engine_state=_engine_state(
                    'PFE_B', CLINICAL_START + timedelta(minutes=5)
                ),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_fall_a',
                fall_document_id=fall_a,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_fall_b',
                fall_document_id=fall_b,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )

            barrier = threading.Barrier(2)
            results: dict[str, ProcessResult] = {}
            errors: dict[str, BaseException] = {}
            guard = threading.Lock()

            def worker(command_id: str):
                try:
                    proc = FallResponseProcessor(
                        storage,
                        state_dir=tmp,
                        profile_lookup=_profile_lookup(storage),
                        clock=clock,
                    )
                    barrier.wait(timeout=10)
                    result = proc.process_command(
                        patient_id=PATIENT, command_id=command_id
                    )
                    with guard:
                        results[command_id] = result
                except BaseException as exc:
                    with guard:
                        errors[command_id] = exc

            t1 = threading.Thread(target=worker, args=('cmd_fall_a',))
            t2 = threading.Thread(target=worker, args=('cmd_fall_b',))
            t1.start()
            t2.start()
            join_deadline_s = 60.0
            t1.join(timeout=join_deadline_s)
            t2.join(timeout=join_deadline_s)
            self.assertFalse(t1.is_alive(), 'worker cmd_fall_a did not finish')
            self.assertFalse(t2.is_alive(), 'worker cmd_fall_b did not finish')
            self.assertEqual(errors, {}, f'worker exceptions: {errors!r}')
            self.assertEqual(set(results), {'cmd_fall_a', 'cmd_fall_b'})
            self.assertEqual(results['cmd_fall_a'].outcome, OUTCOME_APPLIED)
            self.assertEqual(results['cmd_fall_b'].outcome, OUTCOME_APPLIED)

            for fall_id, cmd_id, action in (
                (fall_a, 'cmd_fall_a', 'CALL_FOR_HELP'),
                (fall_b, 'cmd_fall_b', 'IM_OK'),
            ):
                journal = PublicationJournalStore(
                    Path(tmp) / PATIENT / 'journals' / f'{fall_id}.json'
                ).load()
                self.assertIsNotNone(journal)
                self.assertEqual(journal.phase, JOURNAL_COMPLETED)
                receipt = ProcessorReceiptStore(
                    Path(tmp) / PATIENT / 'receipts'
                ).load_for(
                    fall_document_id=fall_id,
                    command_id=cmd_id,
                    action=action,
                )
                self.assertIsNotNone(receipt)
                self.assertEqual(receipt.outcome, OUTCOME_APPLIED)

            risk_a = results['cmd_fall_a'].risk_document_id
            risk_b = results['cmd_fall_b'].risk_document_id
            self.assertIsNotNone(risk_a)
            self.assertIsNotNone(risk_b)
            self.assertNotEqual(risk_a, risk_b)

            engine = PatientEngineStore(
                Path(tmp) / PATIENT / 'patient_engine.json'
            ).load()
            statuses = {
                item['event_id']: item['status']
                for item in engine.engine_state['fall_events']
            }
            self.assertEqual(statuses[fall_a], 'EMERGENCY_USER_REQUESTED')
            self.assertEqual(statuses[fall_b], 'DISMISSED')

            # Later-applied risk must reflect both durable resolutions.
            totals = {
                rid: storage.get(
                    f'patients/{PATIENT}/riskSnapshots/{rid}'
                ).data.get('total_fall_events')
                for rid in (risk_a, risk_b)
            }
            later_risk_id = max(totals, key=totals.get)
            self.assertGreaterEqual(totals[later_risk_id], 2)
            self.assertEqual(engine.namespace_risk_sequences[NAMESPACE], 2)

            # Restart processors and retry both — no duplicate publications.
            risks_before = storage.list_documents(
                f'patients/{PATIENT}/riskSnapshots'
            )
            self.assertEqual(len(risks_before), 2)
            retry_results: dict[str, ProcessResult] = {}
            retry_errors: dict[str, BaseException] = {}
            barrier2 = threading.Barrier(2)

            def retry_worker(command_id: str):
                try:
                    proc = FallResponseProcessor(
                        storage,
                        state_dir=tmp,
                        profile_lookup=_profile_lookup(storage),
                        clock=clock,
                    )
                    barrier2.wait(timeout=10)
                    result = proc.process_command(
                        patient_id=PATIENT, command_id=command_id
                    )
                    with guard:
                        retry_results[command_id] = result
                except BaseException as exc:
                    with guard:
                        retry_errors[command_id] = exc

            r1 = threading.Thread(target=retry_worker, args=('cmd_fall_a',))
            r2 = threading.Thread(target=retry_worker, args=('cmd_fall_b',))
            r1.start()
            r2.start()
            r1.join(timeout=join_deadline_s)
            r2.join(timeout=join_deadline_s)
            self.assertFalse(r1.is_alive())
            self.assertFalse(r2.is_alive())
            self.assertEqual(retry_errors, {})
            for cmd_id in ('cmd_fall_a', 'cmd_fall_b'):
                self.assertIn(
                    retry_results[cmd_id].outcome,
                    {OUTCOME_APPLIED, OUTCOME_NOOP_DUPLICATE},
                )
            risks_after = storage.list_documents(
                f'patients/{PATIENT}/riskSnapshots'
            )
            self.assertEqual(len(risks_after), 2)
            self.assertEqual(
                {results['cmd_fall_a'].risk_document_id, results['cmd_fall_b'].risk_document_id},
                {
                    retry_results['cmd_fall_a'].risk_document_id,
                    retry_results['cmd_fall_b'].risk_document_id,
                },
            )

    def test_identical_runtime_ids_distinct_namespaces(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall1 = _seed_fall(
                storage,
                install='install_ns_a',
                epoch='epoch_ns_a',
                runtime_event='PFE_0001',
            )
            fall2 = _seed_fall(
                storage,
                install='install_ns_b',
                epoch='epoch_ns_b',
                runtime_event='PFE_0001',
                seed_user=False,
            )
            self.assertNotEqual(fall1, fall2)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            state = _engine_state('PFE_0001', CLINICAL_START)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall1,
                engine_state=state,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_ns_a',
                fall_document_id=fall1,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            r1 = proc.process_command(patient_id=PATIENT, command_id='cmd_ns_a')
            self.assertEqual(r1.outcome, OUTCOME_APPLIED)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall2,
                engine_state=state,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_ns_b',
                fall_document_id=fall2,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            r2 = proc.process_command(patient_id=PATIENT, command_id='cmd_ns_b')
            self.assertEqual(r2.outcome, OUTCOME_APPLIED)
            engine = PatientEngineStore(
                Path(tmp) / PATIENT / 'patient_engine.json'
            ).load()
            self.assertEqual(len(engine.event_bindings), 2)
            self.assertEqual(
                {b.runtime_event_id for b in engine.event_bindings}, {'PFE_0001'}
            )
            self.assertEqual(
                {b.fall_document_id for b in engine.event_bindings},
                {fall1, fall2},
            )
            risk = storage.get(
                f'patients/{PATIENT}/riskSnapshots/{r2.risk_document_id}'
            )
            self.assertGreaterEqual(risk.data.get('total_fall_events'), 2)
            fall_a = storage.get(f'patients/{PATIENT}/fallEvents/{fall1}')
            fall_b = storage.get(f'patients/{PATIENT}/fallEvents/{fall2}')
            self.assertEqual(fall_a.data['runtimeEventId'], 'PFE_0001')
            self.assertEqual(fall_b.data['runtimeEventId'], 'PFE_0001')
            self.assertNotEqual(
                fall_a.data['sourceNamespace'], fall_b.data['sourceNamespace']
            )

    def test_journal_create_interrupt_and_concurrent_resume(self):
        import threading

        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            proc, storage = _processor(tmp, clock)
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_j',
                fall_document_id=FALL_DOC,
                action='IM_OK',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_during_journal_create = True
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_j')

            barrier = threading.Barrier(2)
            outcomes: list[str] = []

            def resume_worker():
                p = FallResponseProcessor(
                    storage,
                    state_dir=tmp,
                    profile_lookup=_profile_lookup(storage),
                    clock=clock,
                )
                barrier.wait()
                result = p.process_command(
                    patient_id=PATIENT, command_id='cmd_j'
                )
                outcomes.append(result.outcome)

            threads = [
                threading.Thread(target=resume_worker),
                threading.Thread(target=resume_worker),
            ]
            for t in threads:
                t.start()
            for t in threads:
                t.join()
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'DISMISSED')
            self.assertTrue(
                any(
                    o in {OUTCOME_APPLIED, OUTCOME_NOOP_DUPLICATE} for o in outcomes
                )
            )
            risks = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks), 1)


if __name__ == '__main__':
    unittest.main(verbosity=2)
