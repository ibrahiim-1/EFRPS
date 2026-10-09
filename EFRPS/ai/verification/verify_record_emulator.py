"""Real Firestore emulator integration for EmulatorFirestoreStorage.

Prefer the documented npm script from ``EFRPS/backend`` (sets cwd to the
EFRPS package root so ``python -m ai.verification...`` resolves without
``PYTHONPATH``):

  npm run test:publication-emulator

Or from ``EFRPS/`` with ``FIRESTORE_EMULATOR_HOST`` already set.
"""

from __future__ import annotations

import os
import sys
import threading
from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.activity_history import ActivitySegment
from ai.runtime.fall_events import ConfirmableFallEvent
from ai.runtime.records.allocation import AllocationState, AllocationStore, NamespaceBinding
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationConflictError, PublicationValidationError
from ai.runtime.records.projection import PatientRecordProjector, ProjectedDocument
from ai.runtime.records.publisher import PatientRecordPublisher
from ai.runtime.records.replay import (
    ReplayBundleStore,
    prepare_and_persist_replay,
    publish_replay_bundle,
)
from ai.runtime.records.storage import PreconditionFailed, WriteOp


PROJECT = 'demo-efrps-accounts'
PATIENT = 'emu_patient_adapter_001'
CARETAKER = 'emu_caretaker_adapter_001'
OTHER = 'emu_other_adapter_001'
LINK_ID = 'rel_adapter_1'
JOIN_TIMEOUT_S = 30.0


def _emulator_host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
    if env:
        _, host, port = require_emulator_destination(
            project_id=PROJECT, emulator_host=env
        )
        return format_emulator_netloc(host, port)
    raise SystemExit(
        'FIRESTORE_EMULATOR_HOST is required '
        '(run under firebase emulators:exec / npm run test:publication-emulator).'
    )


def seed_accounts_via_storage(storage: EmulatorFirestoreStorage) -> None:
    """Create users/relationships only (no clinical record fixtures)."""
    for uid, role, email, name in [
        (PATIENT, 'patient', 'patient@example.com', 'Adapter Patient'),
        (CARETAKER, 'caretaker', 'care@example.com', 'Adapter Care'),
        (OTHER, 'patient', 'other@example.com', 'Other Patient'),
    ]:
        path = f'users/{uid}'
        existing = storage.get(path)
        payload = {
            'displayName': name,
            'email': email,
            'role': role,
            'status': 'active',
        }
        if existing is None:
            storage.commit(
                [WriteOp(path=path, data=payload, require_absent=True)]
            )
        elif existing.data.get('role') != role or existing.data.get('status') != 'active':
            storage.commit(
                [
                    WriteOp(
                        path=path,
                        data=payload,
                        expected_version=existing.version,
                    )
                ]
            )
    rel_path = f'relationships/{LINK_ID}'
    state_path = f'patientLinkState/{PATIENT}'
    rel = {
        'linkId': LINK_ID,
        'patientId': PATIENT,
        'caretakerId': CARETAKER,
        'sourceLinkRequestId': 'lr_adapter_1',
        'status': 'active',
        'patientDisplayName': 'Adapter Patient',
        'caretakerDisplayName': 'Adapter Care',
    }
    state = {
        'patientId': PATIENT,
        'phase': 'linked',
        'pendingLinkRequestId': None,
        'activeLinkId': LINK_ID,
        'activeCaretakerId': CARETAKER,
        'pendingUnlinkRequestId': None,
    }
    if storage.get(rel_path) is None:
        storage.commit([WriteOp(path=rel_path, data=rel, require_absent=True)])
    if storage.get(state_path) is None:
        storage.commit([WriteOp(path=state_path, data=state, require_absent=True)])


def _projector(epoch='epoch_adapter_1'):
    binding = NamespaceBinding(
        patient_id=PATIENT, install_id='install_adapter', allocation_epoch=epoch
    )
    allocation = AllocationState(
        patient_id=PATIENT,
        install_id=binding.install_id,
        allocation_epoch=binding.allocation_epoch,
    )
    return PatientRecordProjector(binding, allocation=allocation)


def _publisher(storage) -> PatientRecordPublisher:
    return PatientRecordPublisher(
        storage,
        patient_id=PATIENT,
        profile_lookup=lambda uid: (
            storage.get(f'users/{uid}').data
            if storage.get(f'users/{uid}') is not None
            else None
        ),
    )


def _join(thread: threading.Thread) -> None:
    thread.join(timeout=JOIN_TIMEOUT_S)
    if thread.is_alive():
        raise AssertionError(f'worker {thread.name} exceeded {JOIN_TIMEOUT_S}s')


class CoordinatedRecordGetStorage:
    """Instrument the publisher's clinical-record ``get`` (not profile reads).

    Both competing publishers call ``storage.get(record_path)`` inside
    ``publish_document``. This wrapper barriers **after** those first reads so
    both observe the same absent state or pending version before either commits.
    Subsequent re-reads (conflict recovery) are not coordinated.
    """

    def __init__(
        self,
        inner: EmulatorFirestoreStorage,
        *,
        record_path: str,
        parties: int = 2,
    ):
        self._inner = inner
        self.record_path = record_path
        self._parties = parties
        self._barrier = threading.Barrier(parties, timeout=JOIN_TIMEOUT_S)
        self._lock = threading.Lock()
        self.observed_versions: list[str | None] = []
        self.record_get_count = 0
        self.coordinated_get_count = 0

    def get(self, path: str):
        doc = self._inner.get(path)
        if path == self.record_path:
            with self._lock:
                self.record_get_count += 1
                self.observed_versions.append(
                    None if doc is None else str(doc.version)
                )
                should_coordinate = self.coordinated_get_count < self._parties
                if should_coordinate:
                    self.coordinated_get_count += 1
            if should_coordinate:
                self._barrier.wait()
        return doc

    def commit(self, ops):
        return self._inner.commit(ops)

    def __getattr__(self, name: str):
        return getattr(self._inner, name)


def test_initial_and_identical_retry(storage):
    publisher = _publisher(storage)
    projector = _projector()
    doc = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_EMU_1',
            started_at=datetime(2026, 3, 15, 10, 0, 0, 1000),
            peak_fall_probability=0.8,
            positive_window_count=1,
        )
    )
    first = publisher.publish_document(doc)
    second = publisher.publish_document(doc)
    assert first.written and second.noop
    stored = storage.get(f'patients/{PATIENT}/fallEvents/{doc.document_id}')
    assert stored is not None
    assert stored.data['status'] == 'POSSIBLE_FALL'


def test_pending_to_final_and_stale(storage):
    publisher = _publisher(storage)
    projector = _projector('epoch_adapter_fall')
    started = datetime(2026, 3, 15, 11, 0, 0, 250000)
    pending = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_EMU_2',
            started_at=started,
            peak_fall_probability=0.9,
            positive_window_count=2,
        )
    )
    publisher.publish_document(pending)
    resolved = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_EMU_2',
            started_at=started,
            peak_fall_probability=0.9,
            positive_window_count=2,
            status='EMERGENCY_USER_REQUESTED',
            resolved_at=datetime(2026, 3, 15, 11, 0, 30, 250000),
            confirmation_result='CALL_FOR_HELP',
        )
    )
    assert resolved.document_id == pending.document_id
    assert publisher.publish_document(resolved).updated
    try:
        publisher.publish_document(pending)
        raise AssertionError('stale pending must fail')
    except PublicationConflictError:
        pass
    competing = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_EMU_2',
            started_at=started,
            peak_fall_probability=0.9,
            positive_window_count=2,
            status='DISMISSED',
            resolved_at=datetime(2026, 3, 15, 11, 0, 30, 250000),
            confirmation_result='IM_OK',
        )
    )
    try:
        publisher.publish_document(competing)
        raise AssertionError('competing final must fail')
    except PublicationConflictError:
        pass


def test_atomic_window_and_resume(storage, tmp_path: Path):
    publisher = _publisher(storage)
    projector = _projector('epoch_adapter_win')
    segments = [
        ActivitySegment(
            activity='WALKING',
            start_time=datetime(2026, 3, 15, 12, 0, 0),
            end_time=datetime(2026, 3, 15, 12, 1, 0),
        ),
        ActivitySegment(
            activity='SITTING',
            start_time=datetime(2026, 3, 15, 12, 1, 0),
            end_time=datetime(2026, 3, 15, 12, 2, 0),
        ),
    ]
    bundle = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 12, 0, 0),
        interval_end=datetime(2026, 3, 15, 12, 2, 0),
        segments=segments,
    )
    assert publisher.publish_window(bundle).written
    assert publisher.publish_window(bundle).noop

    allocation_store = AllocationStore(tmp_path / 'alloc.json')
    bundle_store = ReplayBundleStore(tmp_path / 'bundle.json')

    def build(proj, allocation):
        risk = proj.project_risk_snapshot(
            {
                'patient_id': PATIENT,
                'calculated_at': '2026-03-15T12:03:00',
                'risk': {
                    'raw_score': 0,
                    'final_score': 0,
                    'risk_level': 'LOW',
                    'components': {
                        'recent_serious_fall_event': {'points': 0, 'maximum': 40},
                        'persistent_shuffling': {
                            'points': 0,
                            'maximum': 25,
                            'available': False,
                            'ratio': None,
                        },
                        'possible_fall_frequency': {'points': 0, 'maximum': 15},
                        'mobility_decline': {
                            'points': 0,
                            'maximum': 20,
                            'available': False,
                            'decline_ratio': None,
                        },
                    },
                    'safety_overrides': [],
                    'reasons': ['unavailable mobility'],
                },
            }
        )
        return [], [], [risk]

    first = prepare_and_persist_replay(
        allocation_store=allocation_store,
        bundle_store=bundle_store,
        patient_id=PATIENT,
        install_id='install_adapter',
        fresh_allocation=True,
        build_projections=build,
    )
    publish_replay_bundle(
        first,
        storage=storage,
        profile_lookup=lambda uid: (
            storage.get(f'users/{uid}').data if storage.get(f'users/{uid}') else None
        ),
    )
    resumed = prepare_and_persist_replay(
        allocation_store=allocation_store,
        bundle_store=bundle_store,
        patient_id=PATIENT,
        fresh_allocation=False,
        build_projections=build,
    )
    assert resumed.risks[0]['documentId'] == first.risks[0]['documentId']
    again = publish_replay_bundle(
        resumed,
        storage=storage,
        profile_lookup=lambda uid: (
            storage.get(f'users/{uid}').data if storage.get(f'users/{uid}') else None
        ),
    )
    assert again.noop


def test_local_fail_before_commit_leaves_nothing(storage):
    """Local fault injection only — raises before HTTP commit dispatch."""
    publisher = _publisher(storage)
    projector = _projector('epoch_adapter_atomic_local')
    segments = [
        ActivitySegment(
            activity='WALKING',
            start_time=datetime(2026, 3, 15, 12, 10, 0),
            end_time=datetime(2026, 3, 15, 12, 11, 0),
        ),
        ActivitySegment(
            activity='STANDING',
            start_time=datetime(2026, 3, 15, 12, 11, 0),
            end_time=datetime(2026, 3, 15, 12, 12, 0),
        ),
    ]
    bundle = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 12, 10, 0),
        interval_end=datetime(2026, 3, 15, 12, 12, 0),
        segments=segments,
    )
    window_path = (
        f'patients/{PATIENT}/activityWindows/{bundle.window.document_id}'
    )
    segment_paths = [
        f'patients/{PATIENT}/activitySegments/{s.document_id}' for s in bundle.segments
    ]
    assert storage.get(window_path) is None
    for path in segment_paths:
        assert storage.get(path) is None

    attempts_before = storage.commit_attempts

    def boom(ops):
        raise RuntimeError('labeled fault injection: fail_before_commit')

    storage.fail_before_commit = boom
    try:
        publisher.publish_window(bundle)
        raise AssertionError('injected failure must surface')
    except RuntimeError as exc:
        assert 'fail_before_commit' in str(exc)
    finally:
        storage.fail_before_commit = None

    assert storage.commit_attempts == attempts_before, (
        'local fail_before_commit must not dispatch HTTP commit'
    )
    assert storage.get(window_path) is None
    for path in segment_paths:
        assert storage.get(path) is None


def test_server_rejected_atomic_window_commit(storage):
    """Server-side atomicity: multi-doc commit with one unsatisfied precondition."""
    projector = _projector('epoch_adapter_atomic_server')
    segments = [
        ActivitySegment(
            activity='WALKING',
            start_time=datetime(2026, 3, 15, 12, 20, 0),
            end_time=datetime(2026, 3, 15, 12, 21, 0),
        ),
        ActivitySegment(
            activity='SITTING',
            start_time=datetime(2026, 3, 15, 12, 21, 0),
            end_time=datetime(2026, 3, 15, 12, 22, 0),
        ),
    ]
    bundle = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 12, 20, 0),
        interval_end=datetime(2026, 3, 15, 12, 22, 0),
        segments=segments,
    )
    window_path = (
        f'patients/{PATIENT}/activityWindows/{bundle.window.document_id}'
    )
    seg0_path = (
        f'patients/{PATIENT}/activitySegments/{bundle.segments[0].document_id}'
    )
    seg1_path = (
        f'patients/{PATIENT}/activitySegments/{bundle.segments[1].document_id}'
    )
    assert storage.get(window_path) is None
    assert storage.get(seg0_path) is None
    assert storage.get(seg1_path) is None

    # Pre-create one member so require_absent on that path is unsatisfied.
    storage.commit(
        [
            WriteOp(
                path=seg0_path,
                data=dict(bundle.segments[0].data),
                require_absent=True,
            )
        ]
    )
    assert storage.get(seg0_path) is not None

    attempts_before = storage.commit_attempts
    ops = [
        WriteOp(
            path=seg0_path,
            data=dict(bundle.segments[0].data),
            require_absent=True,
        ),
        WriteOp(
            path=seg1_path,
            data=dict(bundle.segments[1].data),
            require_absent=True,
        ),
        WriteOp(
            path=window_path,
            data=dict(bundle.window.data),
            require_absent=True,
        ),
    ]
    try:
        storage.commit(ops)
        raise AssertionError('emulator must reject unsatisfied currentDocument')
    except PreconditionFailed:
        pass

    assert storage.commit_attempts == attempts_before + 1
    assert storage.last_commit_http_status is not None
    assert storage.last_commit_http_status in {400, 409, 412}
    # Previously absent members must remain absent; pre-seeded seg0 stays.
    assert storage.get(seg1_path) is None
    assert storage.get(window_path) is None
    assert storage.get(seg0_path) is not None


def test_concurrent_conflicting_creates(storage):
    projector = _projector('epoch_adapter_race')
    doc_a = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_RACE',
            started_at=datetime(2026, 3, 15, 13, 0, 0),
            peak_fall_probability=0.4,
            positive_window_count=1,
        )
    )
    doc_b = ProjectedDocument(
        collection=doc_a.collection,
        document_id=doc_a.document_id,
        data={**doc_a.data, 'peakFallProbability': 0.99},
    )
    path = f'patients/{PATIENT}/fallEvents/{doc_a.document_id}'
    coordinated = CoordinatedRecordGetStorage(storage, record_path=path)
    results: list[tuple] = []
    errors: list[BaseException] = []
    lock = threading.Lock()

    def worker(doc, label):
        try:
            publisher = _publisher(coordinated)
            try:
                publisher.publish_document(doc)
                with lock:
                    results.append(('ok', label, doc.data['peakFallProbability']))
            except (PublicationConflictError, PreconditionFailed) as exc:
                with lock:
                    results.append(('conflict', label, type(exc).__name__))
        except BaseException as exc:  # noqa: BLE001 — propagate after join
            with lock:
                errors.append(exc)

    t1 = threading.Thread(target=worker, args=(doc_a, 'a'), name='create-a')
    t2 = threading.Thread(target=worker, args=(doc_b, 'b'), name='create-b')
    t1.start()
    t2.start()
    _join(t1)
    _join(t2)
    if errors:
        raise errors[0]
    assert coordinated.record_get_count >= 2, coordinated.observed_versions
    assert coordinated.observed_versions[:2] == [None, None], (
        coordinated.observed_versions
    )
    oks = [r for r in results if r[0] == 'ok']
    conflicts = [r for r in results if r[0] == 'conflict']
    assert len(oks) == 1, results
    assert len(conflicts) == 1, results
    stored = storage.get(path)
    assert stored is not None
    assert stored.data['peakFallProbability'] == oks[0][2]
    # Winner payload remains stable after the race.
    winner_peak = oks[0][2]
    again = storage.get(path)
    assert again is not None
    assert again.data['peakFallProbability'] == winner_peak


def test_concurrent_competing_final_resolutions(storage):
    projector = _projector('epoch_adapter_final_race')
    started = datetime(2026, 3, 15, 13, 30, 0)
    pending = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_FINAL_RACE',
            started_at=started,
            peak_fall_probability=0.85,
            positive_window_count=2,
        )
    )
    path = f'patients/{PATIENT}/fallEvents/{pending.document_id}'
    _publisher(storage).publish_document(pending)
    baseline = storage.get(path)
    assert baseline is not None and baseline.data['status'] == 'POSSIBLE_FALL'
    pending_version = baseline.version

    finals = [
        projector.project_fall_event(
            ConfirmableFallEvent(
                event_id='PFE_FINAL_RACE',
                started_at=started,
                peak_fall_probability=0.85,
                positive_window_count=2,
                status='DISMISSED',
                resolved_at=datetime(2026, 3, 15, 13, 30, 30),
                confirmation_result='IM_OK',
            )
        ),
        projector.project_fall_event(
            ConfirmableFallEvent(
                event_id='PFE_FINAL_RACE',
                started_at=started,
                peak_fall_probability=0.85,
                positive_window_count=2,
                status='EMERGENCY_USER_REQUESTED',
                resolved_at=datetime(2026, 3, 15, 13, 30, 30),
                confirmation_result='CALL_FOR_HELP',
            )
        ),
    ]
    coordinated = CoordinatedRecordGetStorage(storage, record_path=path)
    results: list[tuple] = []
    errors: list[BaseException] = []
    lock = threading.Lock()

    def worker(doc, label):
        try:
            publisher = _publisher(coordinated)
            try:
                publisher.publish_document(doc)
                with lock:
                    results.append(('ok', label, doc.data['status']))
            except (PublicationConflictError, PreconditionFailed) as exc:
                with lock:
                    results.append(('conflict', label, type(exc).__name__))
        except BaseException as exc:  # noqa: BLE001
            with lock:
                errors.append(exc)

    t1 = threading.Thread(target=worker, args=(finals[0], 'dismiss'), name='final-a')
    t2 = threading.Thread(target=worker, args=(finals[1], 'help'), name='final-b')
    t1.start()
    t2.start()
    _join(t1)
    _join(t2)
    if errors:
        raise errors[0]
    assert coordinated.record_get_count >= 2
    assert coordinated.observed_versions[:2] == [
        str(pending_version),
        str(pending_version),
    ], coordinated.observed_versions
    oks = [r for r in results if r[0] == 'ok']
    conflicts = [r for r in results if r[0] == 'conflict']
    assert len(oks) == 1, results
    assert len(conflicts) == 1, results
    stored = storage.get(path)
    assert stored is not None
    assert stored.data['status'] == oks[0][2]
    assert stored.data['status'] in {
        'DISMISSED',
        'EMERGENCY_USER_REQUESTED',
    }
    winner_status = oks[0][2]
    again = storage.get(path)
    assert again is not None
    assert again.data['status'] == winner_status


def test_profile_gates(storage):
    projector = _projector('epoch_adapter_profile')
    doc = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_PROF',
            started_at=datetime(2026, 3, 15, 14, 0, 0),
            peak_fall_probability=0.3,
            positive_window_count=1,
        )
    )
    missing_uid = 'missing_patient_xyz'
    missing_path = (
        f'patients/{missing_uid}/fallEvents/{doc.document_id}'
    )
    missing = PatientRecordPublisher(
        storage, patient_id=missing_uid, profile_lookup=lambda _u: None
    )
    try:
        missing.publish_document(
            ProjectedDocument(
                collection=doc.collection,
                document_id=doc.document_id,
                data={**doc.data, 'patientId': missing_uid},
            )
        )
        raise AssertionError('missing profile must raise PublicationValidationError')
    except PublicationValidationError:
        pass
    assert storage.get(missing_path) is None

    inactive_path = f'users/{PATIENT}'
    active = storage.get(inactive_path)
    assert active is not None
    storage.commit(
        [
            WriteOp(
                path=inactive_path,
                data={**active.data, 'status': 'inactive'},
                expected_version=active.version,
            )
        ]
    )
    inactive_doc = _projector('epoch_adapter_profile2').project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_INACTIVE',
            started_at=datetime(2026, 3, 15, 14, 1, 0),
            peak_fall_probability=0.3,
            positive_window_count=1,
        )
    )
    inactive_record = (
        f'patients/{PATIENT}/fallEvents/{inactive_doc.document_id}'
    )
    try:
        _publisher(storage).publish_document(inactive_doc)
        raise AssertionError('inactive patient must fail')
    except PublicationValidationError:
        pass
    assert storage.get(inactive_record) is None

    # Wrong role
    storage.commit(
        [
            WriteOp(
                path=inactive_path,
                data={
                    **storage.get(inactive_path).data,
                    'status': 'active',
                    'role': 'caretaker',
                },
                expected_version=storage.get(inactive_path).version,
            )
        ]
    )
    wrong_role_doc = _projector('epoch_adapter_profile3').project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_WRONG_ROLE',
            started_at=datetime(2026, 3, 15, 14, 2, 0),
            peak_fall_probability=0.3,
            positive_window_count=1,
        )
    )
    wrong_path = f'patients/{PATIENT}/fallEvents/{wrong_role_doc.document_id}'
    try:
        _publisher(storage).publish_document(wrong_role_doc)
        raise AssertionError('wrong role must fail')
    except PublicationValidationError:
        pass
    assert storage.get(wrong_path) is None

    # Restore active patient for later tests.
    current = storage.get(inactive_path)
    storage.commit(
        [
            WriteOp(
                path=inactive_path,
                data={**current.data, 'status': 'active', 'role': 'patient'},
                expected_version=current.version,
            )
        ]
    )


def test_lost_response_replay(storage):
    publisher = _publisher(storage)
    projector = _projector('epoch_adapter_lost')
    doc = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_LOST_EMU',
            started_at=datetime(2026, 3, 15, 15, 0, 0),
            peak_fall_probability=0.66,
            positive_window_count=1,
        )
    )
    storage.lose_commit_response = True
    try:
        publisher.publish_document(doc)
        raise AssertionError('expected labeled lost-response fault')
    except RuntimeError as exc:
        assert 'lost' in str(exc)
    again = publisher.publish_document(doc)
    assert again.noop


def verify():
    host = _emulator_host()
    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=host)
    seed_accounts_via_storage(storage)
    test_initial_and_identical_retry(storage)
    test_pending_to_final_and_stale(storage)
    with TemporaryDirectory() as tmp:
        test_atomic_window_and_resume(storage, Path(tmp))
    test_local_fail_before_commit_leaves_nothing(storage)
    test_server_rejected_atomic_window_commit(storage)
    test_concurrent_conflicting_creates(storage)
    test_concurrent_competing_final_resolutions(storage)
    test_profile_gates(storage)
    test_lost_response_replay(storage)
    # Authenticated client reads of adapter-written docs are covered by
    # backend/test/patient_records_adapter_auth.test.js (launches this publisher).
    print('PASS: EmulatorFirestoreStorage adapter integration')


if __name__ == '__main__':
    verify()
