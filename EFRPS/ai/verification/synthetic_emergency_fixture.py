"""Shared synthetic help request driven through the real fall processor."""

from datetime import datetime, timedelta
from tempfile import TemporaryDirectory

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import NamespaceBinding
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import OUTCOME_APPLIED, fall_path
from ai.runtime.records.fall_response_processor import FallResponseProcessor, seed_patient_command
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp


def prepare_synthetic_emergency(
    storage, *, patient_id, run_id, install_id, clock, additional_writes=(),
) -> str:
    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=f'PFE_{run_id}', started_at=datetime(2026, 3, 2, 10),
        peak_probability=0.9, positive_window_count=1,
    )
    binding = NamespaceBinding(
        patient_id=patient_id, install_id=install_id, allocation_epoch=f'epoch_{run_id}',
    )
    fall = PatientRecordProjector(binding).project_fall_event(engine.events[0])
    storage.commit([
        WriteOp(f'users/{patient_id}', {'role': 'patient', 'status': 'active'}, require_absent=True),
        WriteOp(fall_path(patient_id, fall.document_id), dict(fall.data), require_absent=True),
        *additional_writes,
    ])

    def profile_lookup(owner: str):
        stored = storage.get(f'users/{owner}')
        return stored.data if stored else None

    with TemporaryDirectory(prefix='efrps-synthetic-emergency-') as state_dir:
        processor = FallResponseProcessor(
            storage, state_dir=state_dir, profile_lookup=profile_lookup, clock=clock,
        )
        processor.arm(
            patient_id=patient_id, fall_document_id=fall.document_id,
            engine_state=engine.export_state(), response_window=timedelta(seconds=30),
        )
        command_id = f'cmd_{run_id}'
        seed_patient_command(
            storage, patient_id=patient_id, command_id=command_id,
            fall_document_id=fall.document_id, action='CALL_FOR_HELP', submitted_at=clock.now(),
        )
        result = processor.process_command(patient_id=patient_id, command_id=command_id)
        if result.outcome != OUTCOME_APPLIED:
            raise PublicationValidationError('fixture_not_ready')
    return fall.document_id
