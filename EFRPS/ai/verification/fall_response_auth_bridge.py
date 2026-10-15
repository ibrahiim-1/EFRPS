"""Seed/arm and process helpers for the authenticated command bridge.

Used by ``backend/scripts/run_fall_response_auth_bridge.mjs``:

1. ``seed-arm`` — privileged seed of user + POSSIBLE_FALL + arm workflow
2. ``process-verify`` — process the exact Auth SDK command id and verify
   fall, risk, and durable receipt (command must already exist in Firestore)
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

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
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    FixedClock,
    ProcessorReceiptStore,
)
from ai.runtime.records.fall_response_processor import FallResponseProcessor
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp

PROJECT = 'demo-efrps-accounts'
PATIENT = 'emu_fall_resp_auth_bridge'
INSTALL = 'install_fr_auth_bridge'
EPOCH = 'epoch_fr_auth_bridge_1'
RUNTIME_EVENT = 'PFE_AUTH_BRIDGE'
COMMAND_ID = 'cmd_auth_sdk_im_ok'
CLINICAL = datetime(2026, 3, 2, 10, 0, 0, 995000)
# Far-future arm so wall-clock Auth serverTimestamp() remains timely.
WORKFLOW_T0 = datetime(2099, 1, 1, 0, 0, 0, tzinfo=timezone.utc)


def _storage() -> EmulatorFirestoreStorage:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip() or '127.0.0.1:8220'
    _project, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=env
    )
    return EmulatorFirestoreStorage(
        project_id=PROJECT, emulator_host=format_emulator_netloc(host, port)
    )


def _profile_lookup(storage: EmulatorFirestoreStorage):
    def lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    return lookup


def cmd_seed_arm(args: argparse.Namespace) -> int:
    storage = _storage()
    namespace = f'{INSTALL}:{EPOCH}'
    fall_doc_id = document_id_for(namespace, RUNTIME_EVENT)
    engine = EFRPSPatientDecisionEngine(PATIENT)
    engine.create_possible_fall_event(
        event_id=RUNTIME_EVENT,
        started_at=CLINICAL,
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
    if storage.get(f'users/{PATIENT}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{PATIENT}',
                    data={
                        'displayName': 'Auth Bridge Patient',
                        'email': 'auth.bridge@efrps.local',
                        'role': 'patient',
                        'status': 'active',
                    },
                    require_absent=True,
                )
            ]
        )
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
    state_dir = Path(args.state_dir)
    state_dir.mkdir(parents=True, exist_ok=True)
    clock = FixedClock(WORKFLOW_T0)
    proc = FallResponseProcessor(
        storage,
        state_dir=state_dir,
        profile_lookup=_profile_lookup(storage),
        clock=clock,
    )
    proc.arm(
        patient_id=PATIENT,
        fall_document_id=fall_doc_id,
        engine_state=engine.export_state(),
        response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    )
    manifest = {
        'patient_id': PATIENT,
        'fall_document_id': fall_doc_id,
        'command_id': COMMAND_ID,
        'action': 'IM_OK',
        'state_dir': str(state_dir),
        'workflow_t0': WORKFLOW_T0.isoformat(),
        'response_window_seconds': TEST_ONLY_DEFAULT_RESPONSE_WINDOW.total_seconds(),
    }
    Path(args.manifest).write_text(
        json.dumps(manifest, indent=2) + '\n', encoding='utf-8'
    )
    print(json.dumps(manifest, indent=2))
    return 0


def cmd_process_verify(args: argparse.Namespace) -> int:
    manifest = json.loads(Path(args.manifest).read_text(encoding='utf-8'))
    storage = _storage()
    patient_id = manifest['patient_id']
    fall_document_id = manifest['fall_document_id']
    command_id = manifest['command_id']
    cmd_path = f'patients/{patient_id}/fallResponseCommands/{command_id}'
    stored = storage.get(cmd_path)
    if stored is None:
        raise SystemExit(f'Authenticated command missing at {cmd_path}')
    # Must be the Auth SDK document (not admin-seeded helper fields).
    if set(stored.data.keys()) != {
        'schemaVersion',
        'commandId',
        'patientId',
        'fallDocumentId',
        'action',
        'submittedAt',
    }:
        raise SystemExit(f'Unexpected command fields: {sorted(stored.data)}')
    if stored.data.get('commandId') != command_id:
        raise SystemExit('commandId mismatch')
    if not stored.data.get('submittedAt'):
        raise SystemExit('submittedAt missing from Auth SDK command')

    clock = FixedClock(
        datetime.fromisoformat(manifest['workflow_t0'].replace('Z', '+00:00'))
        + timedelta(seconds=5)
    )
    proc = FallResponseProcessor(
        storage,
        state_dir=manifest['state_dir'],
        profile_lookup=_profile_lookup(storage),
        clock=clock,
    )
    result = proc.process_command(patient_id=patient_id, command_id=command_id)
    if result.outcome != OUTCOME_APPLIED:
        raise SystemExit(f'process failed: {result.to_dict()}')
    fall = storage.get(f'patients/{patient_id}/fallEvents/{fall_document_id}')
    if fall is None or fall.data.get('status') != 'DISMISSED':
        raise SystemExit(f'fall not DISMISSED: {fall.data if fall else None}')
    if fall.data.get('confirmationResult') != 'IM_OK':
        raise SystemExit(f'confirmationResult wrong: {fall.data}')
    risk = storage.get(
        f'patients/{patient_id}/riskSnapshots/{result.risk_document_id}'
    )
    if risk is None:
        raise SystemExit('risk snapshot missing')
    receipt = ProcessorReceiptStore(
        Path(manifest['state_dir']) / patient_id / 'receipts'
    ).load_for(
        fall_document_id=fall_document_id,
        command_id=command_id,
        action='IM_OK',
    )
    if receipt is None or receipt.outcome != OUTCOME_APPLIED:
        raise SystemExit(f'receipt missing/wrong: {receipt}')
    if receipt.winning_command_id != command_id:
        raise SystemExit('receipt winning_command_id mismatch')
    out = {
        'ok': True,
        'command_submitted_at': stored.data.get('submittedAt'),
        'result': result.to_dict(),
        'receipt': receipt.to_dict(),
        'fall_status': fall.data.get('status'),
        'risk_document_id': result.risk_document_id,
    }
    print(json.dumps(out, indent=2))
    print('PASS: authenticated SDK command processed through Python processor.')
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='command', required=True)
    seed = sub.add_parser('seed-arm')
    seed.add_argument('--manifest', required=True)
    seed.add_argument('--state-dir', required=True)
    seed.set_defaults(func=cmd_seed_arm)
    proc = sub.add_parser('process-verify')
    proc.add_argument('--manifest', required=True)
    proc.set_defaults(func=cmd_process_verify)
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == '__main__':
    raise SystemExit(main())
