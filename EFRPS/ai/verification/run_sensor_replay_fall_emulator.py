"""One isolated first-publish + resume of the catalogued training fall.

Prefer:

  cd backend && npm run test:sensor-replay-fall-emulator

Uses a fresh temporary state directory so walking replay_state and exported
manifests under ``ai/evaluation/SensorReplay/`` are left untouched.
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

from ai.runtime.sensor_recordings import CATALOG_FALL_TRAIN, catalog_entry
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
)
from ai.runtime.sensor_replay import (
    DEFAULT_PROJECT_ID,
    require_sensor_replay_destination,
    run_selected_sensor_replay,
)


def _emulator_host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
    if not env:
        raise SystemExit(
            'FIRESTORE_EMULATOR_HOST is required '
            '(run under firebase emulators:exec / npm run test:sensor-replay-fall-emulator).'
        )
    _, host, port = require_sensor_replay_destination(
        project_id=DEFAULT_PROJECT_ID, emulator_host=env
    )
    return format_emulator_netloc(host, port)


def _summary(first: dict, second: dict) -> dict:
    comparison = first['dataset_label_comparison']
    return {
        'catalog_id': first['catalog_id'],
        'sample_id': first['input']['sample_id'],
        'selection_reason': first['input']['selection_reason'],
        'dataset_binary_label': comparison['dataset_binary_label'],
        'comparison': comparison['comparison'],
        'processed_samples': first['processed_samples'],
        'inferred_windows': first['inferred_windows'],
        'prepared_windows': first['prepared_windows'],
        'peak_fall_probability': first['peak_fall_probability'],
        'runtime_events': comparison['runtime_event_statuses'],
        'risk': (first['runtime_outputs'] or {}).get('risk'),
        'risk_available': bool(
            ((first['runtime_outputs'] or {}).get('risk') or {}).get('final_score')
            is not None
        ),
        'published_document_ids': first['published_document_ids'],
        'first_written': first['publication']['written'],
        'resume_noop': second['publication']['noop'],
        'resume_written': second['publication']['written'],
        'resume_updated': second['publication']['updated'],
        'patient_response': comparison['patient_response'],
        'emergency_outcome': comparison['emergency_outcome'],
        'notification_delivery': comparison['notification_delivery'],
        'milestone_scope': first['milestone_scope'],
    }


def main() -> int:
    host = _emulator_host()
    entry = catalog_entry(CATALOG_FALL_TRAIN, project_root=_ROOT)
    storage = EmulatorFirestoreStorage(
        project_id=DEFAULT_PROJECT_ID, emulator_host=host
    )
    with TemporaryDirectory(prefix='efrps-sensor-replay-fall-e2e-') as tmp:
        first = run_selected_sensor_replay(
            catalog_id=CATALOG_FALL_TRAIN,
            patient_id=entry.patient_id,
            install_id=entry.install_id,
            project_id=DEFAULT_PROJECT_ID,
            emulator_host=host,
            state_dir=tmp,
            seed_profile=True,
            project_root=_ROOT,
            storage=storage,
        )
        second = run_selected_sensor_replay(
            catalog_id=CATALOG_FALL_TRAIN,
            patient_id=entry.patient_id,
            install_id=entry.install_id,
            project_id=DEFAULT_PROJECT_ID,
            emulator_host=host,
            state_dir=tmp,
            seed_profile=False,
            project_root=_ROOT,
            storage=storage,
        )
        if first['evidence_kind'] != 'real_model_recorded_sensor_replay':
            raise SystemExit(f'Unexpected evidence kind: {first["evidence_kind"]}')
        if first['catalog_id'] != CATALOG_FALL_TRAIN:
            raise SystemExit(f'Unexpected catalog: {first["catalog_id"]}')
        if first['processed_samples'] != 3000:
            raise SystemExit(
                f'Expected the complete 3000-sample trial, got {first["processed_samples"]}.'
            )
        if first['patient_id'] == 'emu_patient_sensor_replay_001':
            raise SystemExit('Fall replay must not reuse the walking patient identity.')
        if not first['publication']['written']:
            raise SystemExit('First isolated fall replay wrote no documents.')
        if first['publication']['resumed_existing_bundle']:
            raise SystemExit('First isolated fall replay unexpectedly resumed a bundle.')
        if second['publication']['written'] or second['publication']['updated']:
            raise SystemExit(f'Resume created duplicates: {second["publication"]}')
        if not second['publication']['noop']:
            raise SystemExit('Resume produced no no-op document identities.')
        if not second['publication']['resumed_existing_bundle']:
            raise SystemExit('Second isolated fall replay did not reuse the persisted bundle.')
        if (
            first['published_document_ids'] != second['published_document_ids']
            or first['allocation_epoch'] != second['allocation_epoch']
            or first['runtime_outputs'] != second['runtime_outputs']
            or first['evidence_kind'] != second['evidence_kind']
        ):
            raise SystemExit('Resume changed published evidence or document IDs.')
        if first['patient_identity']['firebase_auth_provisioned']:
            raise SystemExit('Harness identity must not claim Firebase Auth.')
        comparison = first['dataset_label_comparison']['comparison']
        if comparison not in {'detected', 'missed_detection'}:
            raise SystemExit(f'Unexpected dataset-label comparison: {comparison}')
        print(json.dumps(first, indent=2))
        print(json.dumps({'isolated_fall_replay_summary': _summary(first, second)}, indent=2))
        print('PASS: isolated training-fall replay used real TFLite inference.')
        print(f'Temporary state: {tmp}')
        print(
            'Resume reused allocation '
            f'{second["allocation_epoch"]} with {len(second["publication"]["noop"])} no-ops.'
        )
        print(
            f'Dataset label comparison: {comparison}. '
            'Integration evidence on a training recording; not model accuracy, '
            'clinical validation, or hardware validation.'
        )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
