"""Publish a Stage-1 caretaker emergency alert via the trusted publisher path.

Harness seeds users/relationships. This process arms a fall, resolves
CALL_FOR_HELP through FallResponseProcessor, and emits a JSON manifest.

Usage (cwd = EFRPS/, FIRESTORE_EMULATOR_HOST set):

  python -m ai.verification.publish_caretaker_emergency_alert_records --manifest PATH
"""

from __future__ import annotations

import argparse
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
from ai.runtime.records.caretaker_emergency_alerts import emergency_alert_path
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.fall_response import (
    OUTCOME_APPLIED,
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
PATIENT = 'emu_cea_auth_patient_1'
CARETAKER = 'emu_cea_auth_care_1'
OTHER = 'emu_cea_auth_other_1'
LINK_ID = 'rel_cea_auth_1'
INSTALL = 'install_cea_auth'
EPOCH = 'epoch_cea_auth_1'
RUNTIME_EVENT = 'PFE_CEA_AUTH'


def _host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
    if not env:
        raise SystemExit('FIRESTORE_EMULATOR_HOST is required')
    _, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=env
    )
    return format_emulator_netloc(host, port)


def _ensure_user(
    storage: EmulatorFirestoreStorage, uid: str, role: str, email: str, name: str
) -> None:
    path = f'users/{uid}'
    payload = {
        'displayName': name,
        'email': email,
        'role': role,
        'status': 'active',
    }
    existing = storage.get(path)
    if existing is None:
        storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
    else:
        storage.commit(
            [WriteOp(path=path, data=payload, expected_version=existing.version)]
        )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('--manifest', required=True, type=Path)
    args = parser.parse_args()

    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=_host())
    _ensure_user(
        storage,
        PATIENT,
        'patient',
        'cea.auth.patient@example.com',
        'CEA Auth Patient',
    )
    _ensure_user(
        storage,
        CARETAKER,
        'caretaker',
        'cea.auth.care@example.com',
        'CEA Auth Care',
    )
    _ensure_user(
        storage,
        OTHER,
        'patient',
        'cea.auth.other@example.com',
        'CEA Auth Other',
    )

    namespace = f'{INSTALL}:{EPOCH}'
    fall_doc_id = document_id_for(namespace, RUNTIME_EVENT)
    clinical = datetime(2026, 3, 2, 10, 0, 0, 995000)
    engine = EFRPSPatientDecisionEngine(PATIENT)
    engine.create_possible_fall_event(
        event_id=RUNTIME_EVENT,
        started_at=clinical,
        peak_probability=0.9,
        positive_window_count=1,
    )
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
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == fall_doc_id
    if storage.get(f'patients/{PATIENT}/fallEvents/{fall_doc_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'patients/{PATIENT}/fallEvents/{fall_doc_id}',
                    data=dict(fall.data),
                    require_absent=True,
                )
            ]
        )

    # Relationship must already be present (JS harness seeds it).
    if storage.get(f'relationships/{LINK_ID}') is None:
        raise SystemExit(f'Missing relationship {LINK_ID}; seed harness first.')

    t0 = datetime(2026, 10, 15, 16, 0, 0, tzinfo=timezone.utc)
    with TemporaryDirectory(prefix='efrps-cea-auth-') as tmp:
        proc = FallResponseProcessor(
            storage,
            state_dir=tmp,
            profile_lookup=lambda uid: (
                storage.get(f'users/{uid}').data
                if storage.get(f'users/{uid}')
                else None
            ),
            clock=FixedClock(t0),
        )
        proc.arm(
            patient_id=PATIENT,
            fall_document_id=fall_doc_id,
            engine_state=engine.export_state(),
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=PATIENT,
            command_id='cmd_cea_auth_help',
            fall_document_id=fall_doc_id,
            action='CALL_FOR_HELP',
            submitted_at=t0 + timedelta(seconds=1),
        )
        result = proc.process_command(
            patient_id=PATIENT, command_id='cmd_cea_auth_help'
        )
        if result.outcome != OUTCOME_APPLIED:
            raise SystemExit(f'Unexpected outcome: {result.to_dict()}')

    alert_path = emergency_alert_path(LINK_ID, fall_doc_id)
    alert = storage.get(alert_path)
    if alert is None:
        raise SystemExit(f'Alert missing at {alert_path}')

    manifest = {
        'meta': {
            'source': 'FallResponseProcessor+caretaker_emergency_alerts',
            'patientId': PATIENT,
            'caretakerId': CARETAKER,
            'linkId': LINK_ID,
            'emulator': _host(),
        },
        'fallDocumentId': fall_doc_id,
        'alertPath': alert_path,
        'alert': dict(alert.data),
    }
    args.manifest.parent.mkdir(parents=True, exist_ok=True)
    args.manifest.write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    print(json.dumps({'ok': True, 'alertPath': alert_path}, sort_keys=True))


if __name__ == '__main__':
    main()
