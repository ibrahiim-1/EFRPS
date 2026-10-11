"""Provision disposable Auth-emulator accounts and publish synthetic records.

Local-only. Validates loopback Auth + Firestore emulator endpoints and an
allowed demo project before any network call. Clinical documents are written
exclusively through PatientRecordPublisher + EmulatorFirestoreStorage.

Usage (emulators already running, cwd = EFRPS/):

  set FIRESTORE_EMULATOR_HOST=127.0.0.1:8080
  set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099
  python -m ai.verification.populate_emulator_records

Or via backend: npm run setup:populated-records
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Optional

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.activity_history import ActivitySegment
from ai.runtime.fall_events import ConfirmableFallEvent
from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, AllocationStore
from ai.runtime.records.emulator_storage import (
    ALLOWED_DEMO_PROJECTS,
    EmulatorFirestoreStorage,
    FirestoreTimestamp,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.projection import PatientRecordProjector, WindowBundle
from ai.runtime.records.replay import (
    ReplayBundleStore,
    build_replay_bundle,
    prepare_and_persist_replay,
    publish_replay_bundle,
)
from ai.runtime.records.storage import WriteOp

PROJECT = 'demo-efrps-accounts'
DEFAULT_FIRESTORE = '127.0.0.1:8080'
DEFAULT_AUTH = '127.0.0.1:9099'
STATE_DIR = _ROOT / 'ai' / 'evaluation' / 'RecordPublication' / 'populated_emulator_state'
MANIFEST_PATH = STATE_DIR / 'expected_results_manifest.json'

# Local-only disposable credentials (never production).
ACCOUNTS = {
    'patient_a': {
        'email': 'patient.a@efrps.local',
        'password': 'LocalTest-PatientA-2026!',
        'displayName': 'Patient A Local',
        'role': 'patient',
    },
    'patient_b': {
        'email': 'patient.b@efrps.local',
        'password': 'LocalTest-PatientB-2026!',
        'displayName': 'Patient B Local',
        'role': 'patient',
    },
    'caretaker': {
        'email': 'caretaker@efrps.local',
        'password': 'LocalTest-Caretaker-2026!',
        'displayName': 'Caretaker Local',
        'role': 'caretaker',
    },
}

LINK_ID = 'rel_populated_local_1'
INSTALL_A = 'install_populated_a'
INSTALL_B = 'install_populated_b'
# Rev2: partial-gap window + equal-timestamp groups that cross page-size 20.
# Distinct epoch/state so previously published v1 immutable docs are never rewritten.
EPOCH_A = 'epoch_populated_a_v2'
EPOCH_B = 'epoch_populated_b_v1'
FIXTURE_REVISION = 2
PAGE_SIZE = 20
STATE_SUBDIR_A = 'patient_a_rev2'
STATE_SUBDIR_B = 'patient_b'


def _require_loopback_auth_host(raw: str) -> tuple[str, int]:
    """Reuse Firestore destination rules for Auth emulator host:port."""
    _, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=raw
    )
    return host, port


def _opener() -> urllib.request.OpenerDirector:
    return urllib.request.build_opener(urllib.request.ProxyHandler({}))


def _http_json(
    method: str,
    url: str,
    body: dict | None = None,
    *,
    headers: dict | None = None,
) -> tuple[int, dict | None]:
    data = None
    hdrs = {'Content-Type': 'application/json', **(headers or {})}
    if body is not None:
        data = json.dumps(body).encode('utf-8')
    request = urllib.request.Request(url, data=data, headers=hdrs, method=method)
    try:
        with _opener().open(request, timeout=30) as response:
            raw = response.read().decode('utf-8')
            return response.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode('utf-8')
        try:
            payload = json.loads(raw) if raw else None
        except json.JSONDecodeError:
            payload = {'raw': raw}
        return exc.code, payload


def ensure_auth_user(
    *,
    auth_host: str,
    auth_port: int,
    email: str,
    password: str,
    display_name: str,
) -> str:
    """Create or sign-in an Auth-emulator user; return localId (UID)."""
    netloc = format_emulator_netloc(auth_host, auth_port)
    key = 'fake-api-key'
    sign_up = (
        f'http://{netloc}/identitytoolkit.googleapis.com/v1/'
        f'accounts:signUp?key={key}'
    )
    status, payload = _http_json(
        'POST',
        sign_up,
        {
            'email': email,
            'password': password,
            'displayName': display_name,
            'returnSecureToken': True,
        },
    )
    if status in (200, 201) and payload and payload.get('localId'):
        return str(payload['localId'])
    # Already exists — sign in to recover UID.
    if status == 400 and payload:
        err = json.dumps(payload).upper()
        if 'EMAIL_EXISTS' in err or 'EMAIL_EXISTS' in str(payload):
            sign_in = (
                f'http://{netloc}/identitytoolkit.googleapis.com/v1/'
                f'accounts:signInWithPassword?key={key}'
            )
            status2, payload2 = _http_json(
                'POST',
                sign_in,
                {
                    'email': email,
                    'password': password,
                    'returnSecureToken': True,
                },
            )
            if status2 in (200, 201) and payload2 and payload2.get('localId'):
                return str(payload2['localId'])
            raise RuntimeError(f'Auth sign-in failed for {email}: {payload2}')
    raise RuntimeError(f'Auth sign-up failed for {email}: {status} {payload}')


def _upsert_user_profile(
    storage: EmulatorFirestoreStorage,
    *,
    uid: str,
    email: str,
    display_name: str,
    role: str,
) -> None:
    path = f'users/{uid}'
    payload = {
        'displayName': display_name,
        'email': email,
        'role': role,
        'status': 'active',
    }
    existing = storage.get(path)
    if existing is None:
        storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
    else:
        storage.commit(
            [
                WriteOp(
                    path=path,
                    data={**existing.data, **payload},
                    expected_version=existing.version,
                )
            ]
        )


def _upsert_caretaker_directory(
    storage: EmulatorFirestoreStorage, *, uid: str, display_name: str
) -> None:
    path = f'caretakerDirectory/{uid}'
    name = display_name.strip()
    payload = {
        'caretakerId': uid,
        'displayName': name,
        'nameKey': name.lower(),
        'disambiguator': uid[:6],
        'status': 'active',
    }
    existing = storage.get(path)
    if existing is None:
        storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
    else:
        storage.commit(
            [
                WriteOp(
                    path=path,
                    data={**existing.data, **payload},
                    expected_version=existing.version,
                )
            ]
        )


SOURCE_LINK_REQUEST_ID = 'lr_populated_local_1'


def _relationship_missing_established_at(data: dict) -> bool:
    value = data.get('establishedAt')
    return value is None or value == ''


def seed_harness_relationship(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    caretaker_id: str,
    patient_name: str,
    caretaker_name: str,
) -> str:
    """Harness-seeded active link matching the authenticated relationship contract.

    Fresh create only. Existing relationship / patientLinkState / linkRequest
    documents are left untouched so reruns do not clobber unlink workflow state.
    Returns ``created`` | ``skipped_existing``.
    """
    rel_path = f'relationships/{LINK_ID}'
    state_path = f'patientLinkState/{patient_id}'
    request_path = f'linkRequests/{SOURCE_LINK_REQUEST_ID}'
    existing_rel = storage.get(rel_path)
    existing_state = storage.get(state_path)
    if existing_rel is not None or existing_state is not None:
        # Never overwrite live link/unlink workflow documents on setup rerun.
        return 'skipped_existing'

    established = FirestoreTimestamp.utc_now()
    rel = {
        'linkId': LINK_ID,
        'patientId': patient_id,
        'caretakerId': caretaker_id,
        'sourceLinkRequestId': SOURCE_LINK_REQUEST_ID,
        'status': 'active',
        'patientDisplayName': patient_name,
        'caretakerDisplayName': caretaker_name,
        'establishedAt': established,
        'endedAt': None,
    }
    state = {
        'patientId': patient_id,
        'phase': 'linked',
        'pendingLinkRequestId': None,
        'activeLinkId': LINK_ID,
        'activeCaretakerId': caretaker_id,
        'pendingUnlinkRequestId': None,
        'updatedAt': established,
    }
    # Companion accepted request (harness artifact; not Flutter link UI proof).
    request = {
        'requestId': SOURCE_LINK_REQUEST_ID,
        'patientId': patient_id,
        'caretakerId': caretaker_id,
        'status': 'accepted',
        'patientDisplayName': patient_name,
        'caretakerDisplayName': caretaker_name,
        'createdAt': established,
        'resolvedAt': established,
    }
    if storage.get(request_path) is None:
        storage.commit(
            [WriteOp(path=request_path, data=request, require_absent=True)]
        )
    storage.commit([WriteOp(path=rel_path, data=rel, require_absent=True)])
    storage.commit([WriteOp(path=state_path, data=state, require_absent=True)])
    return 'created'


def _profile_lookup(storage: EmulatorFirestoreStorage):
    def lookup(uid: str) -> Optional[dict]:
        doc = storage.get(f'users/{uid}')
        return doc.data if doc is not None else None

    return lookup


def _window_with_segments(
    projector: PatientRecordProjector,
    *,
    start: datetime,
    end: datetime,
    segments: list[ActivitySegment],
) -> WindowBundle:
    return projector.project_activity_window(
        interval_start=start,
        interval_end=end,
        segments=segments,
    )


def build_patient_a_projections(
    projector: PatientRecordProjector, allocation: AllocationState
) -> tuple[list[WindowBundle], list, list]:
    """>20 windows/falls, partial gap, zero-segment, page-boundary timestamp ties."""
    del allocation  # sequence advanced via projector.allocation
    engine = EFRPSPatientDecisionEngine(patient_id=projector.patient_id)
    windows: list[WindowBundle] = []
    falls = []
    base = datetime(2026, 3, 10, 8, 0, 0)
    # Engine history must be chronological; window list order is independent.
    engine_segments: list[ActivitySegment] = []

    # Ordering goal (intervalStart DESC, then documentId ASC):
    #   18 newer unique windows → then 4 equal-timestamp windows straddling
    #   page boundary (indices 18–21) → older unique windows + specials.
    newer_count = 18
    for i in range(newer_count):
        start = base + timedelta(hours=100 + i)
        end = start + timedelta(minutes=30)
        segs = [
            ActivitySegment(
                activity='WALKING' if i % 2 == 0 else 'SITTING',
                start_time=start,
                end_time=start + timedelta(minutes=15),
            ),
            ActivitySegment(
                activity='STANDING',
                start_time=start + timedelta(minutes=15),
                end_time=end,
            ),
        ]
        engine_segments.extend(segs)
        windows.append(
            _window_with_segments(projector, start=start, end=end, segments=segs)
        )

    # Equal-timestamp group (same intervalStart, distinct ends / document ids).
    # Projected only — overlapping intervals are not fed into the engine.
    equal_start = base + timedelta(hours=80)
    for offset_min in (10, 20, 30, 40):
        end = equal_start + timedelta(minutes=offset_min)
        seg = ActivitySegment(
            activity='LAYING',
            start_time=equal_start,
            end_time=end,
        )
        windows.append(
            _window_with_segments(
                projector, start=equal_start, end=end, segments=[seg]
            )
        )

    # Older ordinary windows (fill second page).
    for i in range(6):
        start = base + timedelta(hours=i * 2)
        end = start + timedelta(minutes=30)
        segs = [
            ActivitySegment(
                activity='WALKING' if i % 2 == 0 else 'SITTING',
                start_time=start,
                end_time=start + timedelta(minutes=15),
            ),
            ActivitySegment(
                activity='STANDING',
                start_time=start + timedelta(minutes=15),
                end_time=end,
            ),
        ]
        engine_segments.extend(segs)
        windows.append(
            _window_with_segments(projector, start=start, end=end, segments=segs)
        )

    # Partial gap: recorded segments on both sides of an unrecorded interval.
    # 60-minute window: 0–15 WALKING, 15–45 unrecorded, 45–60 SITTING.
    partial_start = base + timedelta(hours=60)
    partial_end = partial_start + timedelta(hours=1)
    partial_segs = [
        ActivitySegment(
            activity='WALKING',
            start_time=partial_start,
            end_time=partial_start + timedelta(minutes=15),
        ),
        ActivitySegment(
            activity='SITTING',
            start_time=partial_start + timedelta(minutes=45),
            end_time=partial_end,
        ),
    ]
    engine_segments.extend(partial_segs)
    windows.append(
        _window_with_segments(
            projector,
            start=partial_start,
            end=partial_end,
            segments=partial_segs,
        )
    )

    # Fully unrecorded (zero-segment) window — distinct from the partial gap.
    zero_start = base + timedelta(hours=52)
    zero_end = zero_start + timedelta(minutes=20)
    windows.append(
        _window_with_segments(projector, start=zero_start, end=zero_end, segments=[])
    )

    for s in sorted(engine_segments, key=lambda seg: (seg.start_time, seg.end_time)):
        engine.add_activity_segment(s.activity, s.start_time, s.end_time)

    # Falls: specials (oldest) + equal-timestamp group straddling page boundary
    # + newer unique falls. Descending startedAt: 18 newer → 4 equal → older.
    fall_base = datetime(2026, 3, 12, 9, 0, 0)

    pending = ConfirmableFallEvent(
        event_id='PFE_POP_PENDING',
        started_at=fall_base,
        peak_fall_probability=0.72,
        positive_window_count=2,
    )
    falls.append(projector.project_fall_event(pending))

    dismissed = ConfirmableFallEvent(
        event_id='PFE_POP_DISMISSED',
        started_at=fall_base + timedelta(minutes=5),
        peak_fall_probability=0.55,
        positive_window_count=1,
        status='DISMISSED',
        resolved_at=fall_base + timedelta(minutes=5, seconds=40),
        confirmation_result='IM_OK',
    )
    falls.append(projector.project_fall_event(dismissed))

    help_req = ConfirmableFallEvent(
        event_id='PFE_POP_HELP',
        started_at=fall_base + timedelta(minutes=10),
        peak_fall_probability=0.88,
        positive_window_count=3,
        status='EMERGENCY_USER_REQUESTED',
        resolved_at=fall_base + timedelta(minutes=10, seconds=25),
        confirmation_result='CALL_FOR_HELP',
    )
    falls.append(projector.project_fall_event(help_req))

    no_resp = ConfirmableFallEvent(
        event_id='PFE_POP_NORESP',
        started_at=fall_base + timedelta(minutes=15),
        peak_fall_probability=0.91,
        positive_window_count=2,
        status='EMERGENCY_NO_RESPONSE',
        resolved_at=fall_base + timedelta(minutes=15, seconds=90),
        confirmation_result='NO_RESPONSE',
    )
    falls.append(projector.project_fall_event(no_resp))

    # Older unique falls (below the tie group in DESC order).
    for i in range(4):
        t = fall_base + timedelta(hours=1, minutes=i * 10)
        falls.append(
            projector.project_fall_event(
                ConfirmableFallEvent(
                    event_id=f'PFE_POP_OLD_{i:02d}',
                    started_at=t,
                    peak_fall_probability=0.33,
                    positive_window_count=1,
                    status='DISMISSED',
                    resolved_at=t + timedelta(seconds=20),
                    confirmation_result='IM_OK',
                )
            )
        )

    # Equal startedAt falls (distinct event ids) — straddle page boundary.
    equal_fall_t = fall_base + timedelta(hours=4)
    for n in range(4):
        falls.append(
            projector.project_fall_event(
                ConfirmableFallEvent(
                    event_id=f'PFE_POP_EQ_{n}',
                    started_at=equal_fall_t,
                    peak_fall_probability=0.4 + n * 0.05,
                    positive_window_count=1,
                    status='DISMISSED',
                    resolved_at=equal_fall_t + timedelta(seconds=30 + n),
                    confirmation_result='IM_OK',
                )
            )
        )

    # Newer unique falls (page 1 before the tie).
    for i in range(18):
        t = fall_base + timedelta(hours=10 + i)
        falls.append(
            projector.project_fall_event(
                ConfirmableFallEvent(
                    event_id=f'PFE_POP_PAGE_{i:02d}',
                    started_at=t,
                    peak_fall_probability=0.35,
                    positive_window_count=1,
                    status='DISMISSED',
                    resolved_at=t + timedelta(seconds=20),
                    confirmation_result='IM_OK',
                )
            )
        )

    # Risk snapshots from engine (preserves explanations / unavailable).
    risk_now = datetime(2026, 3, 12, 18, 0, 0)
    snapshot = engine.calculate_risk(risk_now)
    risks = [projector.project_risk_snapshot(snapshot)]
    snapshot2 = engine.calculate_risk(risk_now + timedelta(hours=1))
    risks.append(projector.project_risk_snapshot(snapshot2))

    return windows, falls, risks


def order_windows_query(windows: list[dict]) -> list[dict]:
    """Stable Firestore-shaped order: intervalStart DESC, documentId ASC."""
    by_start: dict[str, list[dict]] = {}
    for w in windows:
        by_start.setdefault(w['window']['data']['intervalStart'], []).append(w)
    starts = sorted(by_start.keys(), reverse=True)
    ordered: list[dict] = []
    for start in starts:
        group = sorted(by_start[start], key=lambda w: w['window']['documentId'])
        ordered.extend(group)
    return ordered


def order_falls_query(falls: list[dict]) -> list[dict]:
    """Stable Firestore-shaped order: startedAt DESC, documentId ASC."""
    by_start: dict[str, list[dict]] = {}
    for f in falls:
        by_start.setdefault(f['data']['startedAt'], []).append(f)
    starts = sorted(by_start.keys(), reverse=True)
    ordered: list[dict] = []
    for start in starts:
        group = sorted(by_start[start], key=lambda f: f['documentId'])
        ordered.extend(group)
    return ordered


def _window_durations_seconds(window_entry: dict) -> dict[str, int]:
    from ai.runtime.records.timestamps import parse_naive_timestamp_text

    data = window_entry['window']['data']
    start = parse_naive_timestamp_text(data['intervalStart'], field='intervalStart')
    end = parse_naive_timestamp_text(data['intervalEnd'], field='intervalEnd')
    interval = int((end - start).total_seconds())
    recorded = 0
    for seg in window_entry.get('segments') or []:
        s = parse_naive_timestamp_text(seg['data']['startTime'], field='startTime')
        e = parse_naive_timestamp_text(seg['data']['endTime'], field='endTime')
        recorded += int((e - s).total_seconds())
    return {
        'intervalSeconds': interval,
        'recordedSeconds': recorded,
        'unrecordedSeconds': interval - recorded,
        'segmentCount': int(data.get('segmentCount', 0)),
    }


def build_ordering_manifest(bundle_windows: list[dict], bundle_falls: list[dict]) -> dict:
    windows = order_windows_query(bundle_windows)
    falls = order_falls_query(bundle_falls)
    page = PAGE_SIZE
    win_ids = [w['window']['documentId'] for w in windows]
    fall_ids = [f['documentId'] for f in falls]

    def _tie_span(order_values: list[str], ids: list[str]) -> dict | None:
        if len(ids) <= page:
            return None
        boundary_left = order_values[page - 1]
        boundary_right = order_values[page]
        if boundary_left != boundary_right:
            return {
                'crossesPageBoundary': False,
                'page1LastOrderValue': boundary_left,
                'page2FirstOrderValue': boundary_right,
            }
        tie_value = boundary_left
        first = next(i for i, v in enumerate(order_values) if v == tie_value)
        last = len(order_values) - 1 - next(
            i for i, v in enumerate(reversed(order_values)) if v == tie_value
        )
        return {
            'crossesPageBoundary': True,
            'orderValue': tie_value,
            'firstIndex': first,
            'lastIndex': last,
            'documentIds': ids[first : last + 1],
            'onPage1': ids[first:page],
            'onPage2': ids[page : last + 1],
        }

    win_order_values = [w['window']['data']['intervalStart'] for w in windows]
    fall_order_values = [f['data']['startedAt'] for f in falls]

    partial = next(
        (
            w
            for w in windows
            if int(w['window']['data'].get('segmentCount', 0)) == 2
            and _window_durations_seconds(w)['unrecordedSeconds'] > 0
            and _window_durations_seconds(w)['recordedSeconds'] > 0
        ),
        None,
    )
    zero = next(
        (
            w
            for w in windows
            if int(w['window']['data'].get('segmentCount', 0)) == 0
        ),
        None,
    )

    return {
        'pageSize': page,
        'windows': {
            'orderedDocumentIds': win_ids,
            'page1DocumentIds': win_ids[:page],
            'page2DocumentIds': win_ids[page:],
            'equalTimestampTie': _tie_span(win_order_values, win_ids),
            'partialGapWindow': (
                {
                    'documentId': partial['window']['documentId'],
                    'intervalStart': partial['window']['data']['intervalStart'],
                    'intervalEnd': partial['window']['data']['intervalEnd'],
                    **_window_durations_seconds(partial),
                    'segmentIds': [
                        s['documentId'] for s in (partial.get('segments') or [])
                    ],
                }
                if partial
                else None
            ),
            'zeroSegmentWindow': (
                {
                    'documentId': zero['window']['documentId'],
                    **_window_durations_seconds(zero),
                }
                if zero
                else None
            ),
        },
        'falls': {
            'orderedDocumentIds': fall_ids,
            'page1DocumentIds': fall_ids[:page],
            'page2DocumentIds': fall_ids[page:],
            'equalTimestampTie': _tie_span(fall_order_values, fall_ids),
        },
    }


def build_patient_b_projections(
    projector: PatientRecordProjector, allocation: AllocationState
) -> tuple[list[WindowBundle], list, list]:
    """Small recognizably different set for selection/leakage checks."""
    del allocation
    engine = EFRPSPatientDecisionEngine(patient_id=projector.patient_id)
    start = datetime(2026, 4, 1, 10, 0, 0)
    end = start + timedelta(minutes=12)
    segs = [
        ActivitySegment(
            activity='WALKING_UPSTAIRS',
            start_time=start,
            end_time=end,
        )
    ]
    for s in segs:
        engine.add_activity_segment(s.activity, s.start_time, s.end_time)
    window = _window_with_segments(projector, start=start, end=end, segments=segs)
    fall = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_POP_B_ONLY',
            started_at=datetime(2026, 4, 1, 11, 0, 0),
            peak_fall_probability=0.61,
            positive_window_count=1,
            status='DISMISSED',
            resolved_at=datetime(2026, 4, 1, 11, 0, 30),
            confirmation_result='IM_OK',
        )
    )
    risk = projector.project_risk_snapshot(
        engine.calculate_risk(datetime(2026, 4, 1, 12, 0, 0))
    )
    return [window], [fall], [risk]


def publish_for_patient(
    *,
    storage: EmulatorFirestoreStorage,
    patient_id: str,
    install_id: str,
    epoch: str,
    state_subdir: str,
    builder,
) -> dict[str, Any]:
    state_dir = STATE_DIR / state_subdir
    state_dir.mkdir(parents=True, exist_ok=True)
    allocation_store = AllocationStore(state_dir / 'allocation.json')
    bundle_store = ReplayBundleStore(state_dir / 'replay_bundle.json')

    def build(projector, allocation):
        return builder(projector, allocation)

    existing_alloc = allocation_store.load()
    existing_bundle = bundle_store.load()
    # Fresh Auth emulator runs mint new UIDs; discard mismatched local state.
    if existing_alloc is not None and existing_alloc.patient_id != patient_id:
        allocation_store.path.unlink(missing_ok=True)
        bundle_store.path.unlink(missing_ok=True)
        existing_alloc = None
        existing_bundle = None
    if existing_bundle is not None and existing_bundle.patient_id != patient_id:
        allocation_store.path.unlink(missing_ok=True)
        bundle_store.path.unlink(missing_ok=True)
        existing_alloc = None
        existing_bundle = None

    # Seed allocation with fixed epoch when absent so retries stay stable.
    if existing_alloc is None and existing_bundle is None:
        allocation_store.save(
            AllocationState(
                patient_id=patient_id,
                install_id=install_id,
                allocation_epoch=epoch,
                risk_sequence=0,
            )
        )

    existing = bundle_store.load()
    if existing is None:
        state = allocation_store.load()
        assert state is not None
        assert state.patient_id == patient_id
        projector = PatientRecordProjector(state.binding(), allocation=state)
        windows, falls, risks = build(projector, state)
        bundle = build_replay_bundle(
            projector=projector,
            allocation=state,
            windows=list(windows),
            falls=list(falls),
            risks=list(risks),
        )
        allocation_store.save(state)
        bundle_store.save(bundle)
    else:
        bundle = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=patient_id,
            install_id=install_id,
            fresh_allocation=False,
            build_projections=build,
        )

    result = publish_replay_bundle(
        bundle,
        storage=storage,
        profile_lookup=_profile_lookup(storage),
    )
    ordering = build_ordering_manifest(bundle.windows, bundle.falls)
    return {
        'patientId': patient_id,
        'installId': bundle.install_id,
        'allocationEpoch': bundle.allocation_epoch,
        'sourceNamespace': bundle.source_namespace,
        'fixtureRevision': FIXTURE_REVISION,
        'windowCount': len(bundle.windows),
        'fallCount': len(bundle.falls),
        'riskCount': len(bundle.risks),
        'windowIds': [w['window']['documentId'] for w in bundle.windows],
        'fallIds': [f['documentId'] for f in bundle.falls],
        'riskIds': [r['documentId'] for r in bundle.risks],
        'zeroSegmentWindowIds': [
            w['window']['documentId']
            for w in bundle.windows
            if int(w['window']['data'].get('segmentCount', -1)) == 0
        ],
        'ordering': ordering,
        'publish': {
            'written': len(result.written),
            'noop': len(result.noop),
            'updated': len(result.updated),
        },
        'displayHints': {
            'pendingFallId': next(
                (
                    f['documentId']
                    for f in bundle.falls
                    if f['data'].get('status') == 'POSSIBLE_FALL'
                ),
                None,
            ),
            'dismissedFallId': next(
                (
                    f['documentId']
                    for f in bundle.falls
                    if f['data'].get('status') == 'DISMISSED'
                    and f['data'].get('runtimeEventId') == 'PFE_POP_DISMISSED'
                ),
                None,
            ),
            'helpFallId': next(
                (
                    f['documentId']
                    for f in bundle.falls
                    if f['data'].get('status') == 'EMERGENCY_USER_REQUESTED'
                ),
                None,
            ),
            'noResponseFallId': next(
                (
                    f['documentId']
                    for f in bundle.falls
                    if f['data'].get('status') == 'EMERGENCY_NO_RESPONSE'
                ),
                None,
            ),
            'latestRiskReasons': (
                list(bundle.risks[-1]['data']['risk'].get('reasons') or [])
                if bundle.risks
                else []
            ),
            'latestRiskScore': (
                bundle.risks[-1]['data']['risk'].get('final_score')
                if bundle.risks
                else None
            ),
            'latestRiskLevel': (
                bundle.risks[-1]['data']['risk'].get('risk_level')
                if bundle.risks
                else None
            ),
        },
    }


def main() -> None:
    parser = argparse.ArgumentParser(
        description='Populate local Auth/Firestore emulators with synthetic records.'
    )
    parser.add_argument('--project-id', default=PROJECT)
    parser.add_argument('--firestore-host', default=None)
    parser.add_argument('--auth-host', default=None)
    parser.add_argument(
        '--manifest',
        type=Path,
        default=MANIFEST_PATH,
        help='Expected-results manifest output path',
    )
    parser.add_argument(
        '--state-root',
        type=Path,
        default=None,
        help='Override durable state root (isolated fixture validation)',
    )
    args = parser.parse_args()

    if args.project_id not in ALLOWED_DEMO_PROJECTS:
        raise SystemExit(f'Refused project {args.project_id!r}')

    global STATE_DIR
    manifest_path = args.manifest
    if args.state_root is not None:
        STATE_DIR = args.state_root
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        if manifest_path == MANIFEST_PATH:
            manifest_path = STATE_DIR / 'expected_results_manifest.json'

    firestore_raw = (
        args.firestore_host
        or os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
        or DEFAULT_FIRESTORE
    )
    auth_raw = (
        args.auth_host
        or os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip()
        or DEFAULT_AUTH
    )
    project, fs_host, fs_port = require_emulator_destination(
        project_id=args.project_id, emulator_host=firestore_raw
    )
    auth_host, auth_port = _require_loopback_auth_host(auth_raw)

    os.environ['FIRESTORE_EMULATOR_HOST'] = format_emulator_netloc(fs_host, fs_port)
    os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = format_emulator_netloc(
        auth_host, auth_port
    )

    storage = EmulatorFirestoreStorage(
        project_id=project,
        emulator_host=format_emulator_netloc(fs_host, fs_port),
    )

    uids: dict[str, str] = {}
    for key, account in ACCOUNTS.items():
        uid = ensure_auth_user(
            auth_host=auth_host,
            auth_port=auth_port,
            email=account['email'],
            password=account['password'],
            display_name=account['displayName'],
        )
        uids[key] = uid
        _upsert_user_profile(
            storage,
            uid=uid,
            email=account['email'],
            display_name=account['displayName'],
            role=account['role'],
        )
        if account['role'] == 'caretaker':
            _upsert_caretaker_directory(
                storage, uid=uid, display_name=account['displayName']
            )

    link_seed = seed_harness_relationship(
        storage,
        patient_id=uids['patient_a'],
        caretaker_id=uids['caretaker'],
        patient_name=ACCOUNTS['patient_a']['displayName'],
        caretaker_name=ACCOUNTS['caretaker']['displayName'],
    )
    print(f'Harness relationship seed: {link_seed}')

    patient_a = publish_for_patient(
        storage=storage,
        patient_id=uids['patient_a'],
        install_id=INSTALL_A,
        epoch=EPOCH_A,
        state_subdir=STATE_SUBDIR_A,
        builder=build_patient_a_projections,
    )
    patient_b = publish_for_patient(
        storage=storage,
        patient_id=uids['patient_b'],
        install_id=INSTALL_B,
        epoch=EPOCH_B,
        state_subdir=STATE_SUBDIR_B,
        builder=build_patient_b_projections,
    )

    manifest = {
        'meta': {
            'note': (
                'SYNTHETIC local-emulator data only. Not real monitoring, '
                'not clinical validation, not production accounts.'
            ),
            'projectId': project,
            'firestoreEmulator': format_emulator_netloc(fs_host, fs_port),
            'authEmulator': format_emulator_netloc(auth_host, auth_port),
            'fixtureRevision': FIXTURE_REVISION,
            'relationshipSetup': (
                'Harness-seeded active relationship between Patient A and '
                'Caretaker only. Patient B is NOT harness-linked — link via '
                'request/accept before caretaker switching to Patient B.'
            ),
            'pageSizeWindows': PAGE_SIZE,
            'pageSizeFalls': PAGE_SIZE,
            'durableIdentities': (
                'Rev2 uses epoch_populated_a_v2 / patient_a_rev2 state. '
                'Previously published v1 documents are never overwritten.'
            ),
        },
        'accounts': {
            key: {
                'uid': uids[key],
                'email': account['email'],
                'password': account['password'],
                'displayName': account['displayName'],
                'role': account['role'],
                'localOnly': True,
            }
            for key, account in ACCOUNTS.items()
        },
        'link': {
            'linkId': LINK_ID,
            'patientId': uids['patient_a'],
            'caretakerId': uids['caretaker'],
            'harnessSeeded': True,
        },
        'patientA': patient_a,
        'patientB': patient_b,
        'checklistHints': {
            'patientAWindowCountExceedsPage': patient_a['windowCount'] > 20,
            'patientAFallCountExceedsPage': patient_a['fallCount'] > 20,
            'patientAZeroSegmentWindows': patient_a['zeroSegmentWindowIds'],
            'patientBOnlyFallKey': 'PFE_POP_B_ONLY',
            'patientBWindowCount': patient_b['windowCount'],
        },
    }
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print('PASS: populated emulator accounts + synthetic clinical records')
    print(f'Manifest: {manifest_path}')
    print(
        f"Patient A windows={patient_a['windowCount']} "
        f"falls={patient_a['fallCount']} risks={patient_a['riskCount']}"
    )
    print(
        f"Patient B windows={patient_b['windowCount']} "
        f"falls={patient_b['fallCount']} risks={patient_b['riskCount']}"
    )


if __name__ == '__main__':
    try:
        main()
    except PublicationValidationError as exc:
        raise SystemExit(f'Refused unsafe destination: {exc}') from exc
