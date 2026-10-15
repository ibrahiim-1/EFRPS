"""Explicitly arm one fall-response UI demo scenario.

Does not re-arm on reload or worker restart. Requires an explicit test-only
response window (production duration remains unresolved).
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import timedelta
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import (
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    require_response_window,
)
from ai.runtime.records.fall_response_processor import FallResponseProcessor
from ai.runtime.records.fall_response_worker import require_worker_destination
from ai.verification.fall_response_ui_demo import (
    MANIFEST_PATH,
    PROCESSOR_STATE_DIR,
    PROJECT,
    SCENARIOS,
    load_manifest,
    save_manifest,
)
from ai.verification.populate_emulator_records import PROJECT as _PROJECT

assert PROJECT == _PROJECT


def _engine_state_for_fall(
    storage: EmulatorFirestoreStorage, *, patient_id: str, fall_document_id: str
) -> dict:
    stored = storage.get(f'patients/{patient_id}/fallEvents/{fall_document_id}')
    if stored is None:
        raise PublicationValidationError(f'Fall {fall_document_id} missing.')
    data = stored.data
    runtime = str(data.get('runtimeEventId') or data['sourceRecordKey'])
    started = data['startedAt']
    # Clinical timestamps on documents may omit microseconds padding.
    from datetime import datetime

    clinical_start = datetime.fromisoformat(str(started))
    if clinical_start.tzinfo is not None:
        raise PublicationValidationError('clinical startedAt must be naive.')
    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=runtime,
        started_at=clinical_start,
        peak_probability=float(data.get('peakFallProbability') or 0.91),
        positive_window_count=int(data.get('positiveWindowCount') or 2),
    )
    return engine.export_state()


def arm_scenario(
    *,
    scenario_key: str,
    response_window_seconds: float,
    firestore_host: str | None = None,
) -> dict:
    manifest = load_manifest()
    if manifest is None:
        raise PublicationValidationError(
            f'Missing {MANIFEST_PATH}. Run setup first.'
        )
    key = scenario_key.strip().lower().replace('-', '_')
    scenarios = manifest.get('scenarios') or {}
    if key not in scenarios:
        allowed = ', '.join(sorted(scenarios) or [s['key'] for s in SCENARIOS])
        raise PublicationValidationError(
            f'Unknown scenario {scenario_key!r}. Allowed: {allowed}.'
        )
    entry = scenarios[key]
    fall_document_id = str(entry['fall_document_id'])
    patient_id = str(manifest['patient_uid'])
    fs = require_worker_destination(
        firestore_host
        or os.environ.get('FIRESTORE_EMULATOR_HOST')
        or str(manifest.get('firestore') or '127.0.0.1:8230')
    )
    window = require_response_window(timedelta(seconds=float(response_window_seconds)))

    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=fs)

    def profile_lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    processor = FallResponseProcessor(
        storage,
        state_dir=Path(manifest.get('processor_state_dir') or PROCESSOR_STATE_DIR),
        profile_lookup=profile_lookup,
    )
    engine_state = _engine_state_for_fall(
        storage, patient_id=patient_id, fall_document_id=fall_document_id
    )
    workflow = processor.arm(
        patient_id=patient_id,
        fall_document_id=fall_document_id,
        engine_state=engine_state,
        response_window=window,
    )
    entry['armed'] = True
    entry['armed_at'] = workflow.armed_at
    entry['deadline_at'] = workflow.deadline_at
    entry['response_window_seconds'] = workflow.response_window_seconds
    scenarios[key] = entry
    manifest['scenarios'] = scenarios
    save_manifest(manifest)
    return {
        'scenario': key,
        'patient_id': patient_id,
        'fall_document_id': fall_document_id,
        'armed_at': workflow.armed_at,
        'deadline_at': workflow.deadline_at,
        'response_window_seconds': workflow.response_window_seconds,
        'label': entry.get('label'),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Arm one fall-response UI scenario (explicit window required).'
    )
    parser.add_argument(
        'scenario',
        choices=[s['key'] for s in SCENARIOS],
        help='im_ok | call_for_help | timeout',
    )
    parser.add_argument(
        '--response-window-seconds',
        type=float,
        required=True,
        help=(
            'Explicit test-only window. Example: '
            f'{TEST_ONLY_DEFAULT_RESPONSE_WINDOW.total_seconds():.0f}'
        ),
    )
    parser.add_argument('--firestore-host', default=None)
    args = parser.parse_args(argv)
    try:
        result = arm_scenario(
            scenario_key=args.scenario,
            response_window_seconds=args.response_window_seconds,
            firestore_host=args.firestore_host,
        )
    except PublicationValidationError as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2
    print(json.dumps(result, indent=2))
    print('PASS: scenario armed. Countdown starts now for this fall only.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
