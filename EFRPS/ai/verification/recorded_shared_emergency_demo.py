"""Replay the catalogued SisFall training fall through the offline shared demo."""

import sys
import uuid
from tempfile import TemporaryDirectory

from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.sensor_recordings import CATALOG_FALL_TRAIN, load_catalogued_sisfall_sample
from ai.runtime.sensor_replay import run_recorded_inference
from ai.verification.shared_emergency_demo import SharedDemoRefused, run_dry_demo


def infer_recorded_fall(patient_id):
    """The same fixed training recording and frozen inference path; no substitute event."""
    sample = load_catalogued_sisfall_sample(CATALOG_FALL_TRAIN)
    inference = run_recorded_inference(sample, patient_id=patient_id)
    if (
        inference.evidence_kind != 'real_model_recorded_sensor_replay'
        or inference.processed_samples != len(sample.samples)
        or inference.inferred_windows['sisfall'] < 1
    ):
        raise SharedDemoRefused('recorded_replay_incomplete')
    return inference


def run_recorded_demo(*, clock, state_root, run_id):
    inference = None

    def engine_for_patient(patient_id):
        nonlocal inference
        inference = infer_recorded_fall(patient_id)
        return inference.engine

    ids = run_dry_demo(
        clock=clock, state_root=state_root, run_id=run_id,
        engine_for_patient=engine_for_patient,
    )
    return inference, ids


def main():
    if sys.argv[1:]:
        raise SystemExit('usage: python -m ai.verification.recorded_shared_emergency_demo')
    with TemporaryDirectory(prefix='efrps-recorded-shared-') as root:
        inference, ids = run_recorded_demo(
            clock=SystemUtcClock(), state_root=root, run_id=uuid.uuid4().hex,
        )
    print(f'evidence={inference.evidence_kind} storage=in_memory push=fake email=fake')
    print(
        f'sample={inference.sample.sample_id} samples={inference.processed_samples} '
        f'sisfall_windows={inference.inferred_windows["sisfall"]} '
        f'runtime_event={inference.engine.events[0].event_id} '
        f'response=scripted_call_for_help'
    )
    for label, value in ids.items():
        print(f'{label}={value}')
    print('shared_incident_ids=match other_hospital=denied')


if __name__ == '__main__':
    main()
