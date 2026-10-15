"""Isolated Firestore :8220 processing for IM_OK, CALL_FOR_HELP, and timeout.

Prefer:

  cd backend && npm run test:fall-response-emulator

Leaves 8210/9210 and other manual stacks untouched.
"""

from __future__ import annotations

import json
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.fall_response import (
    OUTCOME_APPLIED,
    OUTCOME_TIMEOUT_APPLIED,
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    FixedClock,
)
from ai.runtime.records.fall_response_processor import (
    FallResponseProcessor,
    seed_patient_command,
)
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp

PROJECT = 'demo-efrps-accounts'
PREFERRED = '127.0.0.1:8220'
RESERVED = frozenset({8080, 9099, 8200, 9200, 8210, 9210})


def _host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip() or PREFERRED
    project, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=env
    )
    if port in RESERVED:
        raise SystemExit(
            f'Port {port} is reserved for an existing stack. Use isolated :8220.'
        )
    return format_emulator_netloc(host, port)


def _seed_case(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    install: str,
    epoch: str,
    runtime_event: str,
    clinical_start: datetime,
) -> tuple[str, dict]:
    namespace = f'{install}:{epoch}'
    fall_doc_id = document_id_for(namespace, runtime_event)
    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=runtime_event,
        started_at=clinical_start,
        peak_probability=0.88,
        positive_window_count=1,
    )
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
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == fall_doc_id
    if storage.get(f'users/{patient_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{patient_id}',
                    data={
                        'displayName': patient_id,
                        'email': f'{patient_id}@efrps.local',
                        'role': 'patient',
                        'status': 'active',
                    },
                    require_absent=True,
                )
            ]
        )
    storage.commit(
        [
            WriteOp(
                path=f'patients/{patient_id}/fallEvents/{fall_doc_id}',
                data=dict(fall.data),
                require_absent=True,
            )
        ]
    )
    return fall_doc_id, engine.export_state()


def main() -> int:
    host = _host()
    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=host)
    clinical = datetime(2026, 3, 2, 10, 0, 0, 995000)
    t0 = datetime(2026, 10, 12, 1, 0, 0, tzinfo=timezone.utc)
    summary = {'emulator': host, 'cases': []}

    with TemporaryDirectory(prefix='efrps-fall-response-e2e-') as tmp:
        # IM_OK
        clock = FixedClock(t0)
        patient = 'emu_fall_resp_im_ok'
        fall_id, state = _seed_case(
            storage,
            patient_id=patient,
            install='install_fr_imok',
            epoch='epoch_fr_imok_1',
            runtime_event='PFE_IMOK',
            clinical_start=clinical,
        )
        proc = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'im_ok',
            profile_lookup=lambda uid: storage.get(f'users/{uid}').data
            if storage.get(f'users/{uid}')
            else None,
            clock=clock,
        )
        proc.arm(
            patient_id=patient,
            fall_document_id=fall_id,
            engine_state=state,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient,
            command_id='cmd_im_ok',
            fall_document_id=fall_id,
            action='IM_OK',
            submitted_at=t0 + timedelta(seconds=2),
        )
        clock.advance(timedelta(seconds=2))
        result = proc.process_command(patient_id=patient, command_id='cmd_im_ok')
        if result.outcome != OUTCOME_APPLIED:
            raise SystemExit(f'IM_OK failed: {result.to_dict()}')
        fall = storage.get(f'patients/{patient}/fallEvents/{fall_id}')
        if fall.data.get('status') != 'DISMISSED':
            raise SystemExit(f'IM_OK status wrong: {fall.data}')
        summary['cases'].append({'action': 'IM_OK', **result.to_dict()})

        # CALL_FOR_HELP
        clock = FixedClock(t0)
        patient = 'emu_fall_resp_help'
        fall_id, state = _seed_case(
            storage,
            patient_id=patient,
            install='install_fr_help',
            epoch='epoch_fr_help_1',
            runtime_event='PFE_HELP',
            clinical_start=clinical,
        )
        proc = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'help',
            profile_lookup=lambda uid: storage.get(f'users/{uid}').data
            if storage.get(f'users/{uid}')
            else None,
            clock=clock,
        )
        proc.arm(
            patient_id=patient,
            fall_document_id=fall_id,
            engine_state=state,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient,
            command_id='cmd_help',
            fall_document_id=fall_id,
            action='CALL_FOR_HELP',
            submitted_at=t0 + timedelta(seconds=2),
        )
        clock.advance(timedelta(seconds=2))
        result = proc.process_command(patient_id=patient, command_id='cmd_help')
        if result.outcome != OUTCOME_APPLIED:
            raise SystemExit(f'CALL_FOR_HELP failed: {result.to_dict()}')
        fall = storage.get(f'patients/{patient}/fallEvents/{fall_id}')
        if fall.data.get('status') != 'EMERGENCY_USER_REQUESTED':
            raise SystemExit(f'HELP status wrong: {fall.data}')
        summary['cases'].append({'action': 'CALL_FOR_HELP', **result.to_dict()})

        # Timeout
        clock = FixedClock(t0)
        patient = 'emu_fall_resp_timeout'
        fall_id, state = _seed_case(
            storage,
            patient_id=patient,
            install='install_fr_to',
            epoch='epoch_fr_to_1',
            runtime_event='PFE_TIMEOUT',
            clinical_start=clinical,
        )
        proc = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'timeout',
            profile_lookup=lambda uid: storage.get(f'users/{uid}').data
            if storage.get(f'users/{uid}')
            else None,
            clock=clock,
        )
        proc.arm(
            patient_id=patient,
            fall_document_id=fall_id,
            engine_state=state,
            response_window=timedelta(seconds=5),
        )
        clock.advance(timedelta(seconds=6))
        result = proc.process_timeout(
            patient_id=patient, fall_document_id=fall_id
        )
        if result.outcome != OUTCOME_TIMEOUT_APPLIED:
            raise SystemExit(f'Timeout failed: {result.to_dict()}')
        fall = storage.get(f'patients/{patient}/fallEvents/{fall_id}')
        if fall.data.get('status') != 'EMERGENCY_NO_RESPONSE':
            raise SystemExit(f'Timeout status wrong: {fall.data}')
        summary['cases'].append({'action': 'NO_RESPONSE', **result.to_dict()})

        # Timeout invoked first; timely stored command must still win.
        clock = FixedClock(t0)
        patient = 'emu_fall_resp_timeout_vs_cmd'
        fall_id, state = _seed_case(
            storage,
            patient_id=patient,
            install='install_fr_tvc',
            epoch='epoch_fr_tvc_1',
            runtime_event='PFE_TVC',
            clinical_start=clinical,
        )
        proc = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'timeout_vs_cmd',
            profile_lookup=lambda uid: storage.get(f'users/{uid}').data
            if storage.get(f'users/{uid}')
            else None,
            clock=clock,
        )
        proc.arm(
            patient_id=patient,
            fall_document_id=fall_id,
            engine_state=state,
            response_window=timedelta(seconds=5),
        )
        seed_patient_command(
            storage,
            patient_id=patient,
            command_id='cmd_beats_timeout',
            fall_document_id=fall_id,
            action='IM_OK',
            submitted_at=t0 + timedelta(seconds=2),
        )
        clock.advance(timedelta(seconds=6))
        result = proc.process_timeout(
            patient_id=patient, fall_document_id=fall_id
        )
        if result.outcome != OUTCOME_APPLIED or result.action != 'IM_OK':
            raise SystemExit(f'Timeout-first arbitration failed: {result.to_dict()}')
        fall = storage.get(f'patients/{patient}/fallEvents/{fall_id}')
        if fall.data.get('status') != 'DISMISSED':
            raise SystemExit(f'Timeout-first status wrong: {fall.data}')
        summary['cases'].append(
            {'action': 'TIMEOUT_FIRST_TIMELY_WINS', **result.to_dict()}
        )

    print(json.dumps(summary, indent=2))
    print(
        'PASS: isolated fall-response emulator processed IM_OK, CALL_FOR_HELP, '
        'timeout, and timeout-first timely win.'
    )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
