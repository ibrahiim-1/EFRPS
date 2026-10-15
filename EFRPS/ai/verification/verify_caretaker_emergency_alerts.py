"""Stage-1 caretaker emergency alert checks (in-memory; no Flutter/FCM).

Run from ``EFRPS/``:

  python -m ai.verification.verify_caretaker_emergency_alerts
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

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.caretaker_emergency_alerts import (
    ALERT_STATUS_CREATED,
    ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER,
    ALERT_STATUS_SKIPPED_NON_EMERGENCY,
    build_emergency_alert_payload,
    create_or_confirm_emergency_alert,
    emergency_alert_path,
    format_alert_created_at,
    plan_caretaker_emergency_alert,
    publish_caretaker_emergency_alert_for_journal,
    select_eligible_caretaker_recipient,
    validate_alert_created_at,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import (
    JOURNAL_COMPLETED,
    OUTCOME_APPLIED,
    OUTCOME_NOOP_DUPLICATE,
    OUTCOME_TIMEOUT_APPLIED,
    PROCESSOR_ONLY_ACTION,
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    FixedClock,
    PublicationJournal,
    PublicationJournalStore,
)
from ai.runtime.records.fall_response_processor import (
    FallResponseProcessor,
    seed_patient_command,
)
from ai.runtime.records.fall_response_worker import run_once
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp

PATIENT = 'cea_patient_1'
CARETAKER = 'cea_caretaker_1'
LINK_ID = 'rel_cea_1'
INSTALL = 'install_cea'
EPOCH = 'epoch_cea_1'
NAMESPACE = f'{INSTALL}:{EPOCH}'
RUNTIME_EVENT = 'PFE_CEA_1'
FALL_DOC = document_id_for(NAMESPACE, RUNTIME_EVENT)
CLINICAL_START = datetime(2026, 3, 2, 10, 0, 0, 995000)
WORKFLOW_T0 = datetime(2026, 10, 15, 12, 0, 0, tzinfo=timezone.utc)
CLINICAL_RESOLVED = '2026-03-02T10:00:05.995000'


def _seed_profiles(
    storage: InMemoryRecordStorage,
    *,
    patient_id: str = PATIENT,
    caretaker_id: str = CARETAKER,
    patient_status: str = 'active',
    caretaker_status: str = 'active',
) -> None:
    if storage.get(f'users/{patient_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{patient_id}',
                    data={
                        'displayName': 'CEA Patient',
                        'email': f'{patient_id}@efrps.local',
                        'role': 'patient',
                        'status': patient_status,
                    },
                    require_absent=True,
                )
            ]
        )
    if storage.get(f'users/{caretaker_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{caretaker_id}',
                    data={
                        'displayName': 'CEA Care',
                        'email': f'{caretaker_id}@efrps.local',
                        'role': 'caretaker',
                        'status': caretaker_status,
                    },
                    require_absent=True,
                )
            ]
        )


def _seed_link(
    storage: InMemoryRecordStorage,
    *,
    patient_id: str = PATIENT,
    caretaker_id: str = CARETAKER,
    link_id: str = LINK_ID,
    phase: str = 'linked',
    rel_status: str = 'active',
) -> None:
    storage.commit(
        [
            WriteOp(
                path=f'relationships/{link_id}',
                data={
                    'linkId': link_id,
                    'patientId': patient_id,
                    'caretakerId': caretaker_id,
                    'status': rel_status,
                    'sourceLinkRequestId': f'lr_{link_id}',
                },
                require_absent=True,
            )
        ]
    )
    storage.commit(
        [
            WriteOp(
                path=f'patientLinkState/{patient_id}',
                data={
                    'patientId': patient_id,
                    'phase': phase,
                    'activeLinkId': link_id,
                    'activeCaretakerId': caretaker_id,
                    'pendingLinkRequestId': None,
                    'pendingUnlinkRequestId': None,
                },
                require_absent=True,
            )
        ]
    )


def _seed_fall(storage: InMemoryRecordStorage, *, seed_user: bool = True) -> str:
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
    engine = EFRPSPatientDecisionEngine(PATIENT)
    engine.create_possible_fall_event(
        event_id=RUNTIME_EVENT,
        started_at=CLINICAL_START,
        peak_probability=0.91,
        positive_window_count=2,
    )
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == FALL_DOC
    storage.commit(
        [
            WriteOp(
                path=f'patients/{PATIENT}/fallEvents/{FALL_DOC}',
                data=dict(fall.data),
                require_absent=True,
            )
        ]
    )
    if seed_user:
        _seed_profiles(storage)
    return FALL_DOC


def _engine_state() -> dict:
    engine = EFRPSPatientDecisionEngine(PATIENT)
    engine.create_possible_fall_event(
        event_id=RUNTIME_EVENT,
        started_at=CLINICAL_START,
        peak_probability=0.91,
        positive_window_count=2,
    )
    return engine.export_state()


def _profile_lookup(storage: InMemoryRecordStorage):
    def lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    return lookup


class EligibilityAndPlanTests(unittest.TestCase):
    def test_emergency_actions_plan_created_when_eligible(self):
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        _seed_link(storage)
        for action in ('CALL_FOR_HELP', PROCESSOR_ONLY_ACTION):
            plan = plan_caretaker_emergency_alert(
                storage,
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                action=action,
                created_at=WORKFLOW_T0,
            )
            self.assertEqual(plan.status, ALERT_STATUS_CREATED)
            self.assertEqual(plan.link_id, LINK_ID)
            self.assertEqual(plan.caretaker_id, CARETAKER)
            self.assertEqual(plan.created_at, format_alert_created_at(WORKFLOW_T0))

    def test_dismissed_and_non_emergency_skipped(self):
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        _seed_link(storage)
        plan = plan_caretaker_emergency_alert(
            storage,
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            action='IM_OK',
        )
        self.assertEqual(plan.status, ALERT_STATUS_SKIPPED_NON_EMERGENCY)
        self.assertIsNone(plan.link_id)

    def test_eligibility_independent_of_risk_score(self):
        """No risk field is consulted; link eligibility alone gates creation."""
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        _seed_link(storage)
        recipient = select_eligible_caretaker_recipient(storage, patient_id=PATIENT)
        self.assertIsNotNone(recipient)
        plan = plan_caretaker_emergency_alert(
            storage,
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            action='CALL_FOR_HELP',
            created_at=WORKFLOW_T0,
        )
        self.assertEqual(plan.status, ALERT_STATUS_CREATED)

    def test_pending_unlink_still_eligible(self):
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        _seed_link(storage, phase='pending_unlink')
        recipient = select_eligible_caretaker_recipient(storage, patient_id=PATIENT)
        self.assertIsNotNone(recipient)
        self.assertEqual(recipient.link_id, LINK_ID)

    def test_no_eligible_caretaker_skipped(self):
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        plan = plan_caretaker_emergency_alert(
            storage,
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            action='CALL_FOR_HELP',
        )
        self.assertEqual(plan.status, ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER)

    def test_inconsistent_link_state_not_eligible(self):
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        _seed_link(storage)
        # Break relationship caretaker binding.
        rel = storage.get(f'relationships/{LINK_ID}')
        assert rel is not None
        storage._docs[f'relationships/{LINK_ID}'] = {
            **rel.data,
            'caretakerId': 'cea_other_care',
        }
        self.assertIsNone(
            select_eligible_caretaker_recipient(storage, patient_id=PATIENT)
        )


class DuplicateConflictTests(unittest.TestCase):
    def test_create_once_identical_noop_and_conflict(self):
        storage = InMemoryRecordStorage()
        payload = build_emergency_alert_payload(
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            caretaker_id=CARETAKER,
            link_id=LINK_ID,
            action='CALL_FOR_HELP',
            clinical_resolved_at=CLINICAL_RESOLVED,
            created_at=WORKFLOW_T0,
        )
        create_or_confirm_emergency_alert(storage, payload=payload)
        create_or_confirm_emergency_alert(storage, payload=payload)
        path = emergency_alert_path(LINK_ID, FALL_DOC)
        self.assertIsNotNone(storage.get(path))

        conflict = dict(payload)
        conflict['resolutionAction'] = PROCESSOR_ONLY_ACTION
        conflict['resolutionStatus'] = 'EMERGENCY_NO_RESPONSE'
        with self.assertRaises(PublicationValidationError):
            create_or_confirm_emergency_alert(storage, payload=conflict)

    def test_prior_lock_refuses_retarget(self):
        storage = InMemoryRecordStorage()
        _seed_profiles(storage)
        # First lock: no caretaker → skip.
        first = publish_caretaker_emergency_alert_for_journal(
            storage,
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            action='CALL_FOR_HELP',
            clinical_resolved_at=CLINICAL_RESOLVED,
            created_at=WORKFLOW_T0,
        )
        self.assertEqual(first.status, ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER)
        # Later link a caretaker — prior skip must not create.
        _seed_link(storage)
        second = publish_caretaker_emergency_alert_for_journal(
            storage,
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            action='CALL_FOR_HELP',
            clinical_resolved_at=CLINICAL_RESOLVED,
            prior_status=first.status,
            prior_link_id=first.link_id,
            prior_caretaker_id=first.caretaker_id,
            created_at=WORKFLOW_T0,
        )
        self.assertEqual(second.status, ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER)
        self.assertIsNone(storage.get(emergency_alert_path(LINK_ID, FALL_DOC)))


class ProcessorIntegrationTests(unittest.TestCase):
    def test_call_for_help_creates_alert(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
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
                command_id='cmd_help',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            result = proc.process_command(patient_id=PATIENT, command_id='cmd_help')
            self.assertEqual(result.outcome, OUTCOME_APPLIED)
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'EMERGENCY_USER_REQUESTED')
            alert = storage.get(emergency_alert_path(LINK_ID, FALL_DOC))
            self.assertIsNotNone(alert)
            self.assertEqual(alert.data['caretakerId'], CARETAKER)
            self.assertEqual(alert.data['linkId'], LINK_ID)
            self.assertEqual(alert.data['fallDocumentId'], FALL_DOC)
            self.assertNotIn('riskScore', alert.data)
            self.assertNotIn('peakFallProbability', alert.data)
            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal.alerts_published)
            self.assertEqual(journal.alert_publication_status, ALERT_STATUS_CREATED)
            self.assertEqual(journal.phase, JOURNAL_COMPLETED)

    def test_timeout_no_response_creates_alert(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                engine_state=_engine_state(),
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            clock.advance(TEST_ONLY_DEFAULT_RESPONSE_WINDOW + timedelta(seconds=1))
            result = proc.process_timeout(
                patient_id=PATIENT, fall_document_id=FALL_DOC
            )
            self.assertEqual(result.outcome, OUTCOME_TIMEOUT_APPLIED)
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'EMERGENCY_NO_RESPONSE')
            alert = storage.get(emergency_alert_path(LINK_ID, FALL_DOC))
            self.assertIsNotNone(alert)
            self.assertEqual(alert.data['resolutionStatus'], 'EMERGENCY_NO_RESPONSE')

    def test_im_ok_skips_alert(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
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
            result = proc.process_command(patient_id=PATIENT, command_id='cmd_ok')
            self.assertEqual(result.outcome, OUTCOME_APPLIED)
            self.assertIsNone(storage.get(emergency_alert_path(LINK_ID, FALL_DOC)))
            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal.alerts_published)
            self.assertEqual(
                journal.alert_publication_status, ALERT_STATUS_SKIPPED_NON_EMERGENCY
            )

    def test_crash_after_clinical_before_alert_recovers(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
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
                command_id='cmd_crash',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_after_projection_publish = True
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_crash')

            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertEqual(journal.phase, JOURNAL_COMPLETED)
            self.assertFalse(journal.projections_published)
            self.assertFalse(journal.alerts_published)
            fall = storage.get(f'patients/{PATIENT}/fallEvents/{FALL_DOC}')
            self.assertEqual(fall.data['status'], 'EMERGENCY_USER_REQUESTED')
            self.assertIsNone(storage.get(emergency_alert_path(LINK_ID, FALL_DOC)))

            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            recovered = proc2.process_command(
                patient_id=PATIENT, command_id='cmd_crash'
            )
            self.assertIn(
                recovered.outcome, {OUTCOME_APPLIED, OUTCOME_NOOP_DUPLICATE}
            )
            alert = storage.get(emergency_alert_path(LINK_ID, FALL_DOC))
            self.assertIsNotNone(alert)
            journal2 = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal2.projections_published)
            self.assertTrue(journal2.alerts_published)
            # Clinical resolution not undone or duplicated.
            risks = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks), 1)

    def test_crash_after_alert_publish_recovers_without_duplicate(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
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
                command_id='cmd_alert_crash',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_after_alert_publish = True
            with self.assertRaises(RuntimeError):
                proc.process_command(
                    patient_id=PATIENT, command_id='cmd_alert_crash'
                )
            path = emergency_alert_path(LINK_ID, FALL_DOC)
            self.assertIsNotNone(storage.get(path))
            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal.projections_published)
            self.assertFalse(journal.alerts_published)
            self.assertEqual(journal.alert_publication_status, ALERT_STATUS_CREATED)

            # Relink to a different link — locked recipient must not retarget.
            storage._docs.pop(f'relationships/{LINK_ID}', None)
            storage._versions.pop(f'relationships/{LINK_ID}', None)
            storage._docs.pop(f'patientLinkState/{PATIENT}', None)
            storage._versions.pop(f'patientLinkState/{PATIENT}', None)
            new_link = 'rel_cea_2'
            _seed_link(storage, link_id=new_link)

            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc2.process_command(patient_id=PATIENT, command_id='cmd_alert_crash')
            self.assertIsNotNone(storage.get(path))
            self.assertIsNone(storage.get(emergency_alert_path(new_link, FALL_DOC)))
            journal2 = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal2.alerts_published)
            self.assertEqual(journal2.alert_link_id, LINK_ID)

    def test_skip_lock_survives_later_link(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            # No relationship at resolution time.
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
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
                command_id='cmd_skip',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_after_alert_lock = True
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_skip')
            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertEqual(
                journal.alert_publication_status,
                ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER,
            )
            self.assertFalse(journal.alerts_published)

            _seed_link(storage)
            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc2.process_command(patient_id=PATIENT, command_id='cmd_skip')
            self.assertIsNone(storage.get(emergency_alert_path(LINK_ID, FALL_DOC)))
            journal2 = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            self.assertTrue(journal2.alerts_published)
            self.assertEqual(
                journal2.alert_publication_status,
                ALERT_STATUS_SKIPPED_NO_ELIGIBLE_CARETAKER,
            )


def _fail_emergency_alert_writes(ops):
    for op in ops:
        if 'emergencyAlerts' in op.path:
            raise RuntimeError('injected: emergencyAlerts write failed')


def _seed_named_fall(
    storage: InMemoryRecordStorage,
    *,
    runtime_event: str,
    clinical_start: datetime,
    seed_user: bool = True,
) -> tuple[str, dict]:
    fall_doc = document_id_for(NAMESPACE, runtime_event)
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
    engine = EFRPSPatientDecisionEngine(PATIENT)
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
                path=f'patients/{PATIENT}/fallEvents/{fall_doc}',
                data=dict(fall.data),
                require_absent=True,
            )
        ]
    )
    if seed_user:
        _seed_profiles(storage)
    return fall_doc, engine.export_state()


class AlertIsolationTests(unittest.TestCase):
    """Alert write failures must not block another fall's clinical progress."""

    def test_second_fall_command_progresses_while_first_alert_fails(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall_a, state_a = _seed_named_fall(
                storage, runtime_event='PFE_ISO_A', clinical_start=CLINICAL_START
            )
            fall_b, state_b = _seed_named_fall(
                storage,
                runtime_event='PFE_ISO_B',
                clinical_start=CLINICAL_START + timedelta(minutes=5),
                seed_user=False,
            )
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall_a,
                engine_state=state_a,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall_b,
                engine_state=state_b,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_iso_a',
                fall_document_id=fall_a,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_iso_b',
                fall_document_id=fall_b,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            storage.fail_before_commit = _fail_emergency_alert_writes
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_iso_a')
            fall_a_doc = storage.get(f'patients/{PATIENT}/fallEvents/{fall_a}')
            self.assertEqual(fall_a_doc.data['status'], 'EMERGENCY_USER_REQUESTED')
            self.assertIsNone(storage.get(emergency_alert_path(LINK_ID, fall_a)))

            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_iso_b')
            fall_b_doc = storage.get(f'patients/{PATIENT}/fallEvents/{fall_b}')
            self.assertEqual(fall_b_doc.data['status'], 'EMERGENCY_USER_REQUESTED')
            self.assertIsNone(storage.get(emergency_alert_path(LINK_ID, fall_b)))

            risks = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks), 2)

            storage.fail_before_commit = None
            recovered = proc.retry_pending_alerts_for_patient(PATIENT)
            self.assertEqual(recovered['completed'], 2)
            self.assertEqual(recovered['errors'], [])
            self.assertIsNotNone(storage.get(emergency_alert_path(LINK_ID, fall_a)))
            self.assertIsNotNone(storage.get(emergency_alert_path(LINK_ID, fall_b)))
            risks_after = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks_after), 2)

    def test_timeout_progresses_while_other_alert_fails(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall_a, state_a = _seed_named_fall(
                storage, runtime_event='PFE_TO_A', clinical_start=CLINICAL_START
            )
            fall_b, state_b = _seed_named_fall(
                storage,
                runtime_event='PFE_TO_B',
                clinical_start=CLINICAL_START + timedelta(minutes=5),
                seed_user=False,
            )
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall_a,
                engine_state=state_a,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall_b,
                engine_state=state_b,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_to_a',
                fall_document_id=fall_a,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            storage.fail_before_commit = _fail_emergency_alert_writes
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_to_a')
            clock.advance(TEST_ONLY_DEFAULT_RESPONSE_WINDOW + timedelta(seconds=1))
            with self.assertRaises(RuntimeError):
                proc.process_timeout(patient_id=PATIENT, fall_document_id=fall_b)
            fall_b_doc = storage.get(f'patients/{PATIENT}/fallEvents/{fall_b}')
            self.assertEqual(fall_b_doc.data['status'], 'EMERGENCY_NO_RESPONSE')
            risks = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks), 2)
            storage.fail_before_commit = None
            recovered = proc.retry_pending_alerts_for_patient(PATIENT)
            self.assertEqual(recovered['completed'], 2)
            self.assertIsNotNone(storage.get(emergency_alert_path(LINK_ID, fall_a)))
            self.assertIsNotNone(storage.get(emergency_alert_path(LINK_ID, fall_b)))

    def test_worker_processes_second_fall_then_recovers_alerts(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            fall_a, state_a = _seed_named_fall(
                storage, runtime_event='PFE_WK_A', clinical_start=CLINICAL_START
            )
            fall_b, state_b = _seed_named_fall(
                storage,
                runtime_event='PFE_WK_B',
                clinical_start=CLINICAL_START + timedelta(minutes=5),
                seed_user=False,
            )
            _seed_link(storage)
            state_dir = Path(tmp)
            proc = FallResponseProcessor(
                storage,
                state_dir=state_dir,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall_a,
                engine_state=state_a,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            proc.arm(
                patient_id=PATIENT,
                fall_document_id=fall_b,
                engine_state=state_b,
                response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_wk_a',
                fall_document_id=fall_a,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            seed_patient_command(
                storage,
                patient_id=PATIENT,
                command_id='cmd_wk_b',
                fall_document_id=fall_b,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=2),
            )
            storage.fail_before_commit = _fail_emergency_alert_writes
            summary1 = run_once(
                proc, storage, state_dir=state_dir, patient_ids=[PATIENT]
            )
            self.assertTrue(any(e.get('phase') == 'command' for e in summary1['errors']))
            fall_a_doc = storage.get(f'patients/{PATIENT}/fallEvents/{fall_a}')
            fall_b_doc = storage.get(f'patients/{PATIENT}/fallEvents/{fall_b}')
            self.assertEqual(fall_a_doc.data['status'], 'EMERGENCY_USER_REQUESTED')
            self.assertEqual(fall_b_doc.data['status'], 'EMERGENCY_USER_REQUESTED')
            storage.fail_before_commit = None
            summary2 = run_once(
                proc, storage, state_dir=state_dir, patient_ids=[PATIENT]
            )
            alert_errors = [
                e for e in summary2.get('errors') or [] if e.get('phase') == 'alert'
            ]
            self.assertEqual(alert_errors, [])
            self.assertIsNotNone(storage.get(emergency_alert_path(LINK_ID, fall_a)))
            self.assertIsNotNone(storage.get(emergency_alert_path(LINK_ID, fall_b)))
            risks = storage.list_documents(f'patients/{PATIENT}/riskSnapshots')
            self.assertEqual(len(risks), 2)


class JournalAlertBindingTests(unittest.TestCase):
    def _completed_journal(self, **overrides) -> PublicationJournal:
        base = dict(
            version=1,
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            action='CALL_FOR_HELP',
            winning_command_id='cmd_x',
            clinical_resolved_at=CLINICAL_RESOLVED,
            risk_document_id='risk_x',
            risk_sequence=1,
            source_namespace=NAMESPACE,
            fall_payload={'patientId': PATIENT},
            risk_payload={'patientId': PATIENT},
            engine_state_after={'events': []},
            engine_version_before=0,
            engine_version_after=1,
            outcome=OUTCOME_APPLIED,
            phase=JOURNAL_COMPLETED,
            projections_published=True,
            alerts_published=False,
            alert_publication_status=ALERT_STATUS_CREATED,
            alert_link_id=LINK_ID,
            alert_caretaker_id=CARETAKER,
            alert_created_at=format_alert_created_at(WORKFLOW_T0),
        )
        base.update(overrides)
        return PublicationJournal(**base)

    def test_conflicting_binding_save_rejected(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / 'journal.json'
            store = PublicationJournalStore(path)
            journal = self._completed_journal()
            # Bootstrap via try_create then advance is hard; write completed file.
            path.write_text(
                __import__('json').dumps(journal.to_dict(), indent=2) + '\n',
                encoding='utf-8',
            )
            loaded = store.load()
            self.assertIsNotNone(loaded)
            mutated = self._completed_journal(
                alert_link_id='rel_other',
                alert_caretaker_id='cea_other',
                alerts_published=True,
            )
            with self.assertRaises(PublicationValidationError):
                store.save(mutated)
            again = store.load()
            self.assertEqual(again.alert_link_id, LINK_ID)
            self.assertEqual(again.alert_caretaker_id, CARETAKER)
            self.assertFalse(again.alerts_published)

    def test_identical_alerts_published_retry_ok(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / 'journal.json'
            store = PublicationJournalStore(path)
            journal = self._completed_journal()
            path.write_text(
                __import__('json').dumps(journal.to_dict(), indent=2) + '\n',
                encoding='utf-8',
            )
            done = self._completed_journal(alerts_published=True)
            store.save(done)
            store.save(done)
            loaded = store.load()
            self.assertTrue(loaded.alerts_published)
            self.assertEqual(loaded.alert_link_id, LINK_ID)

    def test_malformed_persisted_alert_state_fails_closed(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / 'journal.json'
            store = PublicationJournalStore(path)
            journal = self._completed_journal()
            raw = journal.to_dict()
            raw['alert_publication_status'] = 'not_a_real_status'
            path.write_text(
                __import__('json').dumps(raw, indent=2) + '\n', encoding='utf-8'
            )
            with self.assertRaises(PublicationValidationError):
                store.load()

            raw = journal.to_dict()
            raw['alert_publication_status'] = ALERT_STATUS_CREATED
            raw['alert_link_id'] = None
            path.write_text(
                __import__('json').dumps(raw, indent=2) + '\n', encoding='utf-8'
            )
            with self.assertRaises(PublicationValidationError):
                store.load()

            raw = journal.to_dict()
            raw['alerts_published'] = 'yes'
            path.write_text(
                __import__('json').dumps(raw, indent=2) + '\n', encoding='utf-8'
            )
            with self.assertRaises(PublicationValidationError):
                store.load()

    def test_string_false_alerts_published_rejected_without_mutation(self):
        """Direct malformed write: string \"false\" must not coerce or mutate."""
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / 'journal.json'
            store = PublicationJournalStore(path)
            journal = self._completed_journal()
            path.write_text(
                __import__('json').dumps(journal.to_dict(), indent=2) + '\n',
                encoding='utf-8',
            )
            before = path.read_text(encoding='utf-8')
            # Bypass dataclass typing to simulate a corrupted in-memory object.
            object.__setattr__(journal, 'alerts_published', 'false')
            with self.assertRaises(PublicationValidationError):
                store.save(journal)
            self.assertEqual(path.read_text(encoding='utf-8'), before)
            loaded = store.load()
            self.assertIsNotNone(loaded)
            self.assertIs(loaded.alerts_published, False)
            self.assertEqual(loaded.alert_link_id, LINK_ID)

            object.__setattr__(journal, 'alerts_published', False)
            object.__setattr__(journal, 'projections_published', 'true')
            with self.assertRaises(PublicationValidationError):
                store.save(journal)
            self.assertEqual(path.read_text(encoding='utf-8'), before)

            with self.assertRaises(PublicationValidationError):
                store.try_create(journal)
            self.assertEqual(path.read_text(encoding='utf-8'), before)


class CreatedAtOrderingTests(unittest.TestCase):
    def test_fixed_fraction_sort_order(self):
        whole = format_alert_created_at(
            datetime(2026, 10, 15, 12, 0, 0, tzinfo=timezone.utc)
        )
        later_frac = format_alert_created_at(
            datetime(2026, 10, 15, 12, 0, 0, 500000, tzinfo=timezone.utc)
        )
        earlier_frac = format_alert_created_at(
            datetime(2026, 10, 15, 12, 0, 0, 1, tzinfo=timezone.utc)
        )
        self.assertEqual(whole, '2026-10-15T12:00:00.000000Z')
        self.assertEqual(later_frac, '2026-10-15T12:00:00.500000Z')
        # Descending string order must match time order.
        ordered = sorted([whole, later_frac, earlier_frac], reverse=True)
        self.assertEqual(ordered, [later_frac, earlier_frac, whole])

    def test_equal_timestamps_identical_noop(self):
        storage = InMemoryRecordStorage()
        created = format_alert_created_at(WORKFLOW_T0)
        payload = build_emergency_alert_payload(
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            caretaker_id=CARETAKER,
            link_id=LINK_ID,
            action='CALL_FOR_HELP',
            clinical_resolved_at=CLINICAL_RESOLVED,
            created_at=created,
        )
        create_or_confirm_emergency_alert(storage, payload=payload)
        create_or_confirm_emergency_alert(storage, payload=dict(payload))
        self.assertEqual(
            storage.get(emergency_alert_path(LINK_ID, FALL_DOC)).data['createdAt'],
            created,
        )

    def test_malformed_existing_created_at_refuses_noop(self):
        storage = InMemoryRecordStorage()
        payload = build_emergency_alert_payload(
            patient_id=PATIENT,
            fall_document_id=FALL_DOC,
            caretaker_id=CARETAKER,
            link_id=LINK_ID,
            action='CALL_FOR_HELP',
            clinical_resolved_at=CLINICAL_RESOLVED,
            created_at=WORKFLOW_T0,
        )
        create_or_confirm_emergency_alert(storage, payload=payload)
        path = emergency_alert_path(LINK_ID, FALL_DOC)
        bad = dict(storage.get(path).data)
        bad['createdAt'] = '2026-10-15T12:00:00Z'  # missing fixed fraction
        storage._docs[path] = bad
        with self.assertRaises(PublicationValidationError):
            create_or_confirm_emergency_alert(storage, payload=payload)

    def test_retry_uses_locked_created_at(self):
        with TemporaryDirectory() as tmp:
            clock = FixedClock(WORKFLOW_T0)
            storage = InMemoryRecordStorage()
            _seed_fall(storage)
            _seed_link(storage)
            proc = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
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
                command_id='cmd_ts',
                fall_document_id=FALL_DOC,
                action='CALL_FOR_HELP',
                submitted_at=WORKFLOW_T0 + timedelta(seconds=1),
            )
            proc.test_fail_after_alert_publish = True
            with self.assertRaises(RuntimeError):
                proc.process_command(patient_id=PATIENT, command_id='cmd_ts')
            journal = PublicationJournalStore(
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            ).load()
            locked = journal.alert_created_at
            self.assertEqual(locked, format_alert_created_at(WORKFLOW_T0))
            validate_alert_created_at(locked)
            # Advance clock; retry must keep locked createdAt.
            clock.advance(timedelta(hours=1))
            # Remove alert doc to force rewrite with plan timestamp.
            path = emergency_alert_path(LINK_ID, FALL_DOC)
            storage._docs.pop(path, None)
            storage._versions.pop(path, None)
            journal.alerts_published = False
            # Persist alerts_published=false again for retry path via ensure.
            # Journal already has lock; clear published flag on disk.
            raw = journal.to_dict()
            raw['alerts_published'] = False
            (Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json').write_text(
                __import__('json').dumps(raw, indent=2) + '\n', encoding='utf-8'
            )
            proc2 = FallResponseProcessor(
                storage,
                state_dir=tmp,
                profile_lookup=_profile_lookup(storage),
                clock=clock,
            )
            proc2.retry_pending_alerts_for_patient(PATIENT)
            alert = storage.get(path)
            self.assertIsNotNone(alert)
            self.assertEqual(alert.data['createdAt'], locked)


def main() -> int:
    suite = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    return 0 if result.wasSuccessful() else 1


if __name__ == '__main__':
    raise SystemExit(main())
