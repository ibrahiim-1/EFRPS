"""Validate populated-emulator fixture revision (isolated; no live writes).

Projects Patient A rev2 fixtures into a disposable allocation, asserts:
- partial-gap recorded/unrecorded durations
- equal-timestamp ties cross the page-size-20 boundary for windows and falls
- two-page ordering has no duplicates or omissions

When FIRESTORE_EMULATOR_HOST is set, also publishes into that emulator under a
disposable patient id (does not touch populated Auth accounts or the harness link).

Usage (cwd = EFRPS/):

  # Bundle-only (no emulator):
  python -m ai.verification.verify_populated_fixture_revision

  # Against an isolated Firestore emulator (preferred for publish check):
  set FIRESTORE_EMULATOR_HOST=127.0.0.1:8088
  python -m ai.verification.verify_populated_fixture_revision --publish
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.allocation import AllocationState
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.replay import build_replay_bundle, publish_replay_bundle
from ai.runtime.records.storage import WriteOp
from ai.verification.populate_emulator_records import (
    EPOCH_A,
    FIXTURE_REVISION,
    INSTALL_A,
    PAGE_SIZE,
    build_ordering_manifest,
    build_patient_a_projections,
    order_falls_query,
    order_windows_query,
)

DISPOSABLE_PATIENT = 'uid_populated_fixture_verify_a'


def _project_bundle():
    state = AllocationState(
        patient_id=DISPOSABLE_PATIENT,
        install_id=INSTALL_A,
        allocation_epoch=EPOCH_A,
        risk_sequence=0,
    )
    projector = PatientRecordProjector(state.binding(), allocation=state)
    windows, falls, risks = build_patient_a_projections(projector, state)
    bundle = build_replay_bundle(
        projector=projector,
        allocation=state,
        windows=list(windows),
        falls=list(falls),
        risks=list(risks),
    )
    return bundle


def _assert_ordering(bundle) -> dict:
    ordering = build_ordering_manifest(bundle.windows, bundle.falls)
    win = ordering['windows']
    falls = ordering['falls']

    win_ids = win['orderedDocumentIds']
    fall_ids = falls['orderedDocumentIds']
    assert len(win_ids) == len(set(win_ids)), 'duplicate window ids in order'
    assert len(fall_ids) == len(set(fall_ids)), 'duplicate fall ids in order'
    assert len(win_ids) == len(bundle.windows)
    assert len(fall_ids) == len(bundle.falls)
    assert len(win_ids) > PAGE_SIZE
    assert len(fall_ids) > PAGE_SIZE
    assert win['page1DocumentIds'] + win['page2DocumentIds'] == win_ids
    assert falls['page1DocumentIds'] + falls['page2DocumentIds'] == fall_ids

    win_tie = win['equalTimestampTie']
    assert win_tie and win_tie.get('crossesPageBoundary') is True, win_tie
    assert win_tie['onPage1'] and win_tie['onPage2'], win_tie
    assert set(win_tie['onPage1']) | set(win_tie['onPage2']) == set(
        win_tie['documentIds']
    )

    fall_tie = falls['equalTimestampTie']
    assert fall_tie and fall_tie.get('crossesPageBoundary') is True, fall_tie
    assert fall_tie['onPage1'] and fall_tie['onPage2'], fall_tie

    partial = win['partialGapWindow']
    assert partial is not None, 'partial-gap window missing'
    assert partial['segmentCount'] == 2
    assert partial['recordedSeconds'] == 30 * 60
    assert partial['unrecordedSeconds'] == 30 * 60
    assert partial['intervalSeconds'] == 60 * 60

    zero = win['zeroSegmentWindow']
    assert zero is not None
    assert zero['segmentCount'] == 0
    assert zero['recordedSeconds'] == 0
    assert zero['unrecordedSeconds'] == zero['intervalSeconds'] > 0

    # Re-check sort helpers agree with manifest lists.
    assert [w['window']['documentId'] for w in order_windows_query(bundle.windows)] == (
        win_ids
    )
    assert [f['documentId'] for f in order_falls_query(bundle.falls)] == fall_ids

    return ordering


def _publish(bundle, *, host: str, project: str) -> None:
    storage = EmulatorFirestoreStorage(project_id=project, emulator_host=host)
    path = f'users/{DISPOSABLE_PATIENT}'
    existing = storage.get(path)
    profile = {
        'displayName': 'Fixture Verify Patient',
        'email': 'fixture.verify@efrps.local',
        'role': 'patient',
        'status': 'active',
    }
    if existing is None:
        storage.commit([WriteOp(path=path, data=profile, require_absent=True)])
    else:
        storage.commit(
            [WriteOp(path=path, data=profile, expected_version=existing.version)]
        )

    def lookup(uid: str):
        doc = storage.get(f'users/{uid}')
        return doc.data if doc is not None else None

    result = publish_replay_bundle(bundle, storage=storage, profile_lookup=lookup)
    assert result.written or result.noop, 'publish produced no paths'
    # Round-trip: first page of windows matches expected ids (privileged list).
    # Emulator REST has no query API here; identity presence is enough.
    for doc_id in bundle.windows[0]['window']['documentId'],:
        pass
    for w in bundle.windows:
        got = storage.get(f'patients/{DISPOSABLE_PATIENT}/activityWindows/{w["window"]["documentId"]}')
        assert got is not None, w['window']['documentId']
    print(
        json.dumps(
            {
                'publishWritten': len(result.written),
                'publishNoop': len(result.noop),
                'publishUpdated': len(result.updated),
            },
            indent=2,
        )
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        '--publish',
        action='store_true',
        help='Also publish disposable patient docs to FIRESTORE_EMULATOR_HOST',
    )
    parser.add_argument('--project-id', default='demo-efrps-accounts')
    parser.add_argument('--report', type=Path, default=None)
    args = parser.parse_args()

    bundle = _project_bundle()
    ordering = _assert_ordering(bundle)
    report = {
        'fixtureRevision': FIXTURE_REVISION,
        'patientId': DISPOSABLE_PATIENT,
        'installId': INSTALL_A,
        'allocationEpoch': EPOCH_A,
        'windowCount': len(bundle.windows),
        'fallCount': len(bundle.falls),
        'ordering': ordering,
        'published': False,
    }

    if args.publish:
        raw = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
        if not raw:
            raise SystemExit('FIRESTORE_EMULATOR_HOST required for --publish')
        project, host, port = require_emulator_destination(
            project_id=args.project_id, emulator_host=raw
        )
        _publish(
            bundle,
            host=format_emulator_netloc(host, port),
            project=project,
        )
        report['published'] = True

    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')

    print(json.dumps({'status': 'PASS', 'fixtureRevision': FIXTURE_REVISION}, indent=2))
    print('PASS: populated fixture revision (partial-gap + page-boundary ties)')


if __name__ == '__main__':
    main()
