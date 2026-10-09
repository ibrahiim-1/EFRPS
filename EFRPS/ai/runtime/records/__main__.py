"""Executable local replay entrypoint.

Examples (from ``EFRPS/``):

  python -m ai.runtime.records replay \\
    --patient-id emu_patient_replay_001 \\
    --project-id demo-efrps-accounts \\
    --emulator-host 127.0.0.1:8080 \\
    --state-dir ai/evaluation/RecordPublication/replay_state \\
    --scenario demo
"""

from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime
from pathlib import Path

from ..activity_history import ActivitySegment
from ..fall_events import ConfirmableFallEvent  # noqa: F401 — reserved for scenarios
from ..patient_decision_engine import EFRPSPatientDecisionEngine
from .allocation import AllocationStore
from .emulator_storage import EmulatorFirestoreStorage, require_emulator_destination
from .errors import PublicationError, PublicationValidationError
from .projection import PatientRecordProjector
from .replay import ReplayBundleStore, prepare_and_persist_replay, publish_replay_bundle


def _demo_builder(projector: PatientRecordProjector, allocation):
    engine = EFRPSPatientDecisionEngine(patient_id=projector.patient_id)
    segments = [
        ActivitySegment(
            activity='WALKING',
            start_time=datetime(2026, 3, 15, 10, 0, 0, 123456),
            end_time=datetime(2026, 3, 15, 10, 2, 0),
        ),
        ActivitySegment(
            activity='SITTING',
            start_time=datetime(2026, 3, 15, 10, 2, 0),
            end_time=datetime(2026, 3, 15, 10, 5, 0, 5),
        ),
    ]
    for segment in segments:
        engine.add_activity_segment(
            segment.activity, segment.start_time, segment.end_time
        )
    window = projector.project_activity_window(
        interval_start=segments[0].start_time,
        interval_end=segments[-1].end_time,
        segments=segments,
    )
    pending = engine.create_possible_fall_event(
        event_id='PFE_0001',
        started_at=datetime(2026, 3, 15, 10, 6, 0, 250000),
        peak_probability=0.91,
        positive_window_count=2,
    )
    fall = projector.project_fall_event(pending)
    risk = projector.project_risk_snapshot(
        engine.calculate_risk(datetime(2026, 3, 15, 10, 7, 0))
    )
    return [window], [fall], [risk]


def _profile_lookup_from_emulator(storage: EmulatorFirestoreStorage, patient_id: str):
    stored = storage.get(f'users/{patient_id}')
    return stored.data if stored is not None else None


def cmd_replay(args: argparse.Namespace) -> int:
    require_emulator_destination(
        project_id=args.project_id, emulator_host=args.emulator_host
    )
    state_dir = Path(args.state_dir)
    allocation_store = AllocationStore(state_dir / 'allocation.json')
    bundle_store = ReplayBundleStore(state_dir / 'replay_bundle.json')
    storage = EmulatorFirestoreStorage(
        project_id=args.project_id, emulator_host=args.emulator_host
    )

    if args.scenario != 'demo':
        raise SystemExit(f'Unknown scenario {args.scenario!r}')

    bundle = prepare_and_persist_replay(
        allocation_store=allocation_store,
        bundle_store=bundle_store,
        patient_id=args.patient_id,
        install_id=args.install_id,
        fresh_allocation=args.fresh_allocation,
        build_projections=_demo_builder,
    )
    result = publish_replay_bundle(
        bundle,
        storage=storage,
        profile_lookup=lambda uid: _profile_lookup_from_emulator(storage, uid),
    )
    print(
        json.dumps(
            {
                'patient_id': bundle.patient_id,
                'namespace': bundle.binding().source_namespace,
                'written': result.written,
                'noop': result.noop,
                'updated': result.updated,
                'bundle': str(bundle_store.path),
            },
            indent=2,
        )
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog='python -m ai.runtime.records',
        description='Emulator-only patient-record publication helpers',
    )
    sub = parser.add_subparsers(dest='command', required=True)

    replay = sub.add_parser('replay', help='Persist then publish a local replay bundle')
    replay.add_argument('--patient-id', required=True)
    replay.add_argument('--project-id', default='demo-efrps-accounts')
    replay.add_argument('--emulator-host', required=True)
    replay.add_argument(
        '--state-dir',
        default='ai/evaluation/RecordPublication/replay_state',
    )
    replay.add_argument('--install-id', default=None)
    replay.add_argument('--fresh-allocation', action='store_true')
    replay.add_argument('--scenario', default='demo')
    replay.set_defaults(func=cmd_replay)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except (PublicationValidationError, PublicationError, ValueError) as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
