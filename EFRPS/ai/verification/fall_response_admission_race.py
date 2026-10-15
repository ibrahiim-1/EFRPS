"""Coordinated admission-close race: Auth SDK command vs timeout.

1. ``prepare`` — seed user/fall, arm workflow past deadline readiness
2. ``run-timeout`` — pause before admission close (sync files), then timeout
3. Between pause and resume, the Node bridge submits an Auth SDK command

Verifies the accepted timely response cannot be silently overridden by timeout.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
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
    FixedClock,
)
from ai.runtime.records.fall_response_processor import FallResponseProcessor
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp

PROJECT = 'demo-efrps-accounts'
PATIENT = 'emu_fall_resp_adm_race'
INSTALL = 'install_fr_adm_race'
EPOCH = 'epoch_fr_adm_race_1'
RUNTIME_EVENT = 'PFE_ADM_RACE'
COMMAND_ID = 'cmd_auth_beats_timeout'
CLINICAL = datetime(2026, 3, 2, 10, 0, 0, 995000)
# Far-future workflow clock so wall-clock Auth serverTimestamp() stays timely
# while FixedClock can still advance past the deadline for timeout eligibility.
WORKFLOW_T0 = datetime(2099, 1, 1, 0, 0, 0, tzinfo=timezone.utc)
WINDOW = timedelta(days=1)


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


def cmd_prepare(args: argparse.Namespace) -> int:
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
                        'displayName': 'Admission Race Patient',
                        'email': 'adm.race@efrps.local',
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
        response_window=WINDOW,
    )
    sync_dir = Path(args.sync_dir)
    sync_dir.mkdir(parents=True, exist_ok=True)
    for name in ('paused.json', 'resume.json', 'done.json'):
        path = sync_dir / name
        if path.exists():
            path.unlink()
    manifest = {
        'patient_id': PATIENT,
        'fall_document_id': fall_doc_id,
        'command_id': COMMAND_ID,
        'state_dir': str(state_dir),
        'sync_dir': str(sync_dir),
        'workflow_t0': WORKFLOW_T0.isoformat(),
        'window_seconds': WINDOW.total_seconds(),
    }
    Path(args.manifest).write_text(
        json.dumps(manifest, indent=2) + '\n', encoding='utf-8'
    )
    print(json.dumps(manifest, indent=2))
    return 0


def cmd_run_timeout(args: argparse.Namespace) -> int:
    manifest = json.loads(Path(args.manifest).read_text(encoding='utf-8'))
    storage = _storage()
    sync_dir = Path(manifest['sync_dir'])
    paused = sync_dir / 'paused.json'
    resume = sync_dir / 'resume.json'
    clock = FixedClock(WORKFLOW_T0 + WINDOW + timedelta(seconds=1))
    proc = FallResponseProcessor(
        storage,
        state_dir=manifest['state_dir'],
        profile_lookup=_profile_lookup(storage),
        clock=clock,
    )

    def pause_for_auth_submit():
        paused.write_text(
            json.dumps({'paused': True}) + '\n', encoding='utf-8'
        )
        deadline = time.monotonic() + 60.0
        while not resume.is_file():
            if time.monotonic() >= deadline:
                raise SystemExit('Timed out waiting for Auth SDK resume signal.')
            time.sleep(0.05)

    proc.test_before_admission_close = pause_for_auth_submit
    result = proc.process_timeout(
        patient_id=manifest['patient_id'],
        fall_document_id=manifest['fall_document_id'],
    )
    if result.outcome != OUTCOME_APPLIED or result.action != 'IM_OK':
        raise SystemExit(f'Timeout overrode accepted command: {result.to_dict()}')
    if result.winning_command_id != manifest['command_id']:
        raise SystemExit(
            f'Wrong winner {result.winning_command_id!r}; '
            f'expected {manifest["command_id"]!r}'
        )
    fall = storage.get(
        f'patients/{manifest["patient_id"]}/fallEvents/{manifest["fall_document_id"]}'
    )
    if fall is None or fall.data.get('confirmationResult') != 'IM_OK':
        raise SystemExit(f'Fall not IM_OK: {fall.data if fall else None}')
    out = {'ok': True, 'result': result.to_dict()}
    (sync_dir / 'done.json').write_text(
        json.dumps(out, indent=2) + '\n', encoding='utf-8'
    )
    print(json.dumps(out, indent=2))
    print('PASS: Auth SDK command accepted before admission close beat timeout.')
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='command', required=True)
    prep = sub.add_parser('prepare')
    prep.add_argument('--manifest', required=True)
    prep.add_argument('--state-dir', required=True)
    prep.add_argument('--sync-dir', required=True)
    prep.set_defaults(func=cmd_prepare)
    run = sub.add_parser('run-timeout')
    run.add_argument('--manifest', required=True)
    run.set_defaults(func=cmd_run_timeout)
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == '__main__':
    raise SystemExit(main())
