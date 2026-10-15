"""Focused Stage-2 worker projection checks (no Flutter UI, no TFLite).

Requires Firestore :8230 with setup completed. Arms ``im_ok`` if needed, seeds
a command, runs the worker once, and asserts fall/risk/workflow/receipt
projections. Auth SDK path is covered by
``backend/scripts/run_fall_response_ui_auth_verify.mjs``.
"""

from __future__ import annotations

import json
import os
import sys
from datetime import timedelta
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import (
    OUTCOME_APPLIED,
    OUTCOME_NOOP_DUPLICATE,
    PROJECTION_STATUS_COMPLETED,
    FixedClock,
    FallResponseWorkflowStore,
    parse_workflow_timestamp,
    receipt_projection_path,
    workflow_projection_path,
)
from ai.runtime.records.fall_response_processor import (
    FallResponseProcessor,
    seed_patient_command,
)
from ai.runtime.records.fall_response_worker import (
    require_worker_destination,
    run_once,
)
from ai.verification.fall_response_ui_arm import arm_scenario
from ai.verification.fall_response_ui_demo import (
    PROCESSOR_STATE_DIR,
    PROJECT,
    load_manifest,
)

COMMAND_ID = 'cmd_ui_verify_im_ok'


def main() -> int:
    manifest = load_manifest()
    if manifest is None:
        print('ERROR: run setup:fall-response-ui first', file=sys.stderr)
        return 2
    fs = require_worker_destination(
        os.environ.get('FIRESTORE_EMULATOR_HOST')
        or str(manifest.get('firestore') or '127.0.0.1:8230')
    )
    patient_id = str(manifest['patient_uid'])
    scenarios = manifest['scenarios']
    fall_id = str(scenarios['im_ok']['fall_document_id'])
    state_dir = Path(manifest.get('processor_state_dir') or PROCESSOR_STATE_DIR)

    if not scenarios['im_ok'].get('armed'):
        arm_scenario(
            scenario_key='im_ok',
            response_window_seconds=86400.0,
            firestore_host=fs,
        )

    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=fs)

    def profile_lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    workflow = FallResponseWorkflowStore(
        state_dir / patient_id / 'workflows' / f'{fall_id}.json'
    ).load()
    if workflow is None:
        print('ERROR: workflow missing after arm', file=sys.stderr)
        return 1
    armed_at = parse_workflow_timestamp(workflow.armed_at)
    submitted = armed_at + timedelta(seconds=1)
    if storage.get(f'patients/{patient_id}/fallResponseCommands/{COMMAND_ID}') is None:
        seed_patient_command(
            storage,
            patient_id=patient_id,
            command_id=COMMAND_ID,
            fall_document_id=fall_id,
            action='IM_OK',
            submitted_at=submitted,
        )

    processor = FallResponseProcessor(
        storage,
        state_dir=state_dir,
        profile_lookup=profile_lookup,
        clock=FixedClock(submitted),
    )
    run_once(processor, storage, state_dir=state_dir, patient_ids=[patient_id])
    result = processor.process_command(patient_id=patient_id, command_id=COMMAND_ID)
    if result.outcome not in {OUTCOME_APPLIED, OUTCOME_NOOP_DUPLICATE}:
        print(json.dumps(result.to_dict(), indent=2))
        print('FAIL: expected applied', file=sys.stderr)
        return 1

    fall = storage.get(f'patients/{patient_id}/fallEvents/{fall_id}')
    risk = storage.get(
        f'patients/{patient_id}/riskSnapshots/{result.risk_document_id}'
    )
    wf_proj = storage.get(workflow_projection_path(patient_id, fall_id))
    receipt = storage.get(receipt_projection_path(patient_id, COMMAND_ID))
    ok = (
        fall is not None
        and fall.data.get('status') == 'DISMISSED'
        and risk is not None
        and wf_proj is not None
        and wf_proj.data.get('status') == PROJECTION_STATUS_COMPLETED
        and receipt is not None
        and receipt.data.get('outcome') == OUTCOME_APPLIED
    )
    print(
        json.dumps(
            {
                'ok': ok,
                'result': result.to_dict(),
                'fall_status': None if fall is None else fall.data.get('status'),
                'risk_document_id': result.risk_document_id,
                'workflow_status': None if wf_proj is None else wf_proj.data.get('status'),
                'receipt_outcome': None if receipt is None else receipt.data.get('outcome'),
            },
            indent=2,
        )
    )
    if not ok:
        print('FAIL: missing confirmed projections', file=sys.stderr)
        return 1
    print('PASS: worker processed command to confirmed fall/risk/receipt projections.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
