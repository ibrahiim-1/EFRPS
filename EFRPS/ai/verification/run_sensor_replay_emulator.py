"""One isolated disposable Firestore invocation of recorded-sensor replay.

Prefer:

  cd backend && npm run test:sensor-replay-emulator

That script starts Firestore on :8210 and runs this module twice. Each
invocation uses a fresh temporary state directory so user replay_state and
exported manifests under ``ai/evaluation/SensorReplay/`` are left untouched.
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
)
from ai.runtime.sensor_replay import (
    DEFAULT_INSTALL_ID,
    DEFAULT_PATIENT_ID,
    DEFAULT_PROJECT_ID,
    require_sensor_replay_destination,
    run_selected_sensor_replay,
)


def _emulator_host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
    if not env:
        raise SystemExit(
            'FIRESTORE_EMULATOR_HOST is required '
            '(run under firebase emulators:exec / npm run test:sensor-replay-emulator).'
        )
    _, host, port = require_sensor_replay_destination(
        project_id=DEFAULT_PROJECT_ID, emulator_host=env
    )
    return format_emulator_netloc(host, port)


def main() -> int:
    host = _emulator_host()
    storage = EmulatorFirestoreStorage(
        project_id=DEFAULT_PROJECT_ID, emulator_host=host
    )
    with TemporaryDirectory(prefix='efrps-sensor-replay-e2e-') as tmp:
        first = run_selected_sensor_replay(
            patient_id=DEFAULT_PATIENT_ID,
            install_id=DEFAULT_INSTALL_ID,
            project_id=DEFAULT_PROJECT_ID,
            emulator_host=host,
            state_dir=tmp,
            seed_profile=True,
            project_root=_ROOT,
            storage=storage,
        )
        second = run_selected_sensor_replay(
            patient_id=DEFAULT_PATIENT_ID,
            install_id=DEFAULT_INSTALL_ID,
            project_id=DEFAULT_PROJECT_ID,
            emulator_host=host,
            state_dir=tmp,
            seed_profile=False,
            project_root=_ROOT,
            storage=storage,
        )
        if first['evidence_kind'] != 'real_model_recorded_sensor_replay':
            raise SystemExit(f'Unexpected evidence kind: {first["evidence_kind"]}')
        if not first['publication']['written']:
            raise SystemExit('First isolated replay wrote no documents.')
        if first['publication']['resumed_existing_bundle']:
            raise SystemExit('First isolated replay unexpectedly resumed a bundle.')
        if second['publication']['written'] or second['publication']['updated']:
            raise SystemExit(f'Resume created duplicates: {second["publication"]}')
        if not second['publication']['noop']:
            raise SystemExit('Resume produced no no-op document identities.')
        if not second['publication']['resumed_existing_bundle']:
            raise SystemExit('Second isolated replay did not reuse the persisted bundle.')
        if (
            first['published_document_ids'] != second['published_document_ids']
            or first['allocation_epoch'] != second['allocation_epoch']
            or first['runtime_outputs'] != second['runtime_outputs']
            or first['evidence_kind'] != second['evidence_kind']
        ):
            raise SystemExit('Resume changed published evidence or document IDs.')
        if first['patient_identity']['firebase_auth_provisioned']:
            raise SystemExit('Harness identity must not claim Firebase Auth.')
        print(json.dumps(first, indent=2))
        print('PASS: isolated recorded-sensor replay used real TFLite inference.')
        print(f'Temporary state: {tmp}')
        print(
            'Resume reused allocation '
            f'{second["allocation_epoch"]} with {len(second["publication"]["noop"])} no-ops.'
        )
        print(
            'Evidence kind: '
            f'{first["evidence_kind"]}. Harness Firestore users document only; '
            'not Auth login or UI verification.'
        )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
