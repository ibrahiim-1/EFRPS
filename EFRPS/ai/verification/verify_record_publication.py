"""Verify publication corrections (in-memory harness + destination parsing).

Run from ``EFRPS/``:
  python -m ai.verification.verify_record_publication

Does **not** open network connections for destination rejection tests.
"""

from __future__ import annotations

import sys
from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.activity_history import ActivitySegment
from ai.runtime.fall_events import ConfirmableFallEvent
from ai.runtime.records.allocation import AllocationState, AllocationStore, NamespaceBinding
from ai.runtime.records.emulator_storage import require_emulator_destination
from ai.runtime.records.errors import (
    PublicationConflictError,
    PublicationValidationError,
)
from ai.runtime.records.projection import PatientRecordProjector, ProjectedDocument, WindowBundle
from ai.runtime.records.publisher import (
    PatientRecordPublisher,
    create_test_harness_publisher,
)
from ai.runtime.records.replay import (
    ReplayBundle,
    ReplayBundleStore,
    prepare_and_persist_replay,
    publish_replay_bundle,
)
from ai.runtime.records.storage import InMemoryRecordStorage, PreconditionFailed


PATIENT = 'emu_patient_publication_001'


def _canonical_unavailable_mobility_inputs() -> dict:
    """Engine-shaped root mobility_inputs with permitted null/unavailable values."""
    return {
        'current_active_ratio': None,
        'baseline_active_ratio': None,
        'valid_baseline_days': 0,
        'current_day_valid': False,
        'current_day_waking_hours': 0.0833,
        'baseline_available': False,
        'baseline_days_used': [],
    }


def _low_risk_payload(
    *,
    calculated_at: str = '2026-03-15T10:07:00',
    mobility_inputs: dict | None = None,
) -> dict:
    payload = {
        'patient_id': PATIENT,
        'calculated_at': calculated_at,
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
            'reasons': ['Personal mobility-decline scoring is currently unavailable.'],
        },
        'mobility_inputs': (
            mobility_inputs
            if mobility_inputs is not None
            else _canonical_unavailable_mobility_inputs()
        ),
    }
    return payload


def _projector(epoch: str = 'epoch_pub_1') -> PatientRecordProjector:
    binding = NamespaceBinding(
        patient_id=PATIENT, install_id='install_pub', allocation_epoch=epoch
    )
    allocation = AllocationState(
        patient_id=PATIENT,
        install_id=binding.install_id,
        allocation_epoch=binding.allocation_epoch,
    )
    return PatientRecordProjector(binding, allocation=allocation)


def _publisher(storage=None, **kwargs):
    storage = storage or InMemoryRecordStorage()
    profiles = {PATIENT: {'role': 'patient', 'status': 'active'}}
    return storage, PatientRecordPublisher(
        storage,
        patient_id=PATIENT,
        profile_lookup=profiles.get,
        **kwargs,
    )


def test_destination_rejects_lookalikes_without_contact():
    banned = [
        'localhost.example.invalid:8080',
        'example.invalid/localhost',
        '127.0.0.1@other.invalid:8080',
        'http://user:pass@127.0.0.1:8080',
        'https://127.0.0.1:8080',
        '127.0.0.1',  # missing port
        '127.0.0.1:8080/extra',
        '127.0.0.1:8080?x=1',
        '127.0.0.1:8080#frag',
        'efrps-development-35b58@127.0.0.1:8080',
    ]
    for dest in banned:
        try:
            require_emulator_destination(
                project_id='demo-efrps-accounts', emulator_host=dest
            )
            raise AssertionError(f'should reject {dest!r}')
        except PublicationValidationError:
            pass
    project, host, port = require_emulator_destination(
        project_id='demo-efrps-accounts', emulator_host='http://127.0.0.1:8080'
    )
    assert (project, host, port) == ('demo-efrps-accounts', '127.0.0.1', 8080)


def test_publish_document_rejects_window_collections():
    storage, publisher = _publisher()
    projector = _projector()
    bundle = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 10, 0, 0),
        interval_end=datetime(2026, 3, 15, 10, 1, 0),
        segments=[],
    )
    try:
        publisher.publish_document(bundle.window)
        raise AssertionError('standalone window must be rejected')
    except PublicationValidationError as exc:
        assert 'publish_window' in str(exc)


def test_profile_lookup_required_for_executable_path():
    storage = InMemoryRecordStorage()
    try:
        PatientRecordPublisher(storage, patient_id=PATIENT)
        raise AssertionError('missing profile_lookup must fail')
    except PublicationValidationError:
        pass
    # Explicit harness helper may omit lookup.
    create_test_harness_publisher(storage, patient_id=PATIENT)


def test_publish_many_validates_all_before_side_effects():
    storage, publisher = _publisher()
    projector = _projector()
    good = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_GOOD',
            started_at=datetime(2026, 3, 15, 10, 0, 0),
            peak_fall_probability=0.5,
            positive_window_count=1,
        )
    )
    bad = ProjectedDocument(
        collection='fallEvents',
        document_id=good.document_id,
        data={**good.data, 'schemaVersion': True},  # bool masquerading
    )
    try:
        publisher.publish_many([good, bad])
        raise AssertionError('expected validation failure')
    except PublicationValidationError:
        pass
    assert storage.snapshot() == {}, 'no writes before full prevalidation'


def test_mutable_payload_tampering_rejected_at_boundary():
    storage, publisher = _publisher()
    projector = _projector()
    doc = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_TAMPER',
            started_at=datetime(2026, 3, 15, 10, 0, 0),
            peak_fall_probability=0.5,
            positive_window_count=1,
        )
    )
    doc.data['segmentCount'] = True  # type pollution on mutable dict
    doc.data['status'] = 'POSSIBLE_FALL'
    # Replace schemaVersion with bool True — must fail.
    doc.data['schemaVersion'] = True
    try:
        publisher.publish_document(doc)
        raise AssertionError('bool schemaVersion must fail')
    except PublicationValidationError:
        pass
    assert storage.snapshot() == {}


def test_duplicate_segments_in_bundle_rejected_before_write():
    storage, publisher = _publisher()
    projector = _projector()
    seg = ActivitySegment(
        activity='WALKING',
        start_time=datetime(2026, 3, 15, 10, 0, 0),
        end_time=datetime(2026, 3, 15, 10, 1, 0),
    )
    bundle = projector.project_activity_window(
        interval_start=seg.start_time,
        interval_end=seg.end_time,
        segments=[seg],
    )
    # Manually craft a bundle that declares count 2 but duplicates one segment.
    dup = WindowBundle(
        window=ProjectedDocument(
            collection='activityWindows',
            document_id=bundle.window.document_id,
            data={**bundle.window.data, 'segmentCount': 2},
        ),
        segments=(bundle.segments[0], bundle.segments[0]),
    )
    try:
        publisher.publish_window(dup)
        raise AssertionError('duplicate segments must fail')
    except PublicationValidationError:
        pass
    assert storage.snapshot() == {}


def test_versioned_precondition_create_conflict():
    storage = InMemoryRecordStorage()
    profiles = {PATIENT: {'role': 'patient', 'status': 'active'}}
    publisher = PatientRecordPublisher(
        storage, patient_id=PATIENT, profile_lookup=profiles.get
    )
    projector = _projector()
    doc = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_RACE',
            started_at=datetime(2026, 3, 15, 10, 0, 0),
            peak_fall_probability=0.4,
            positive_window_count=1,
        )
    )
    publisher.publish_document(doc)
    # Simulate competing create with different payload via direct WriteOp race.
    from ai.runtime.records.storage import WriteOp
    from ai.runtime.records.publisher import patient_doc_path

    path = patient_doc_path(PATIENT, doc.collection, doc.document_id)
    try:
        storage.commit(
            [WriteOp(path=path, data={**doc.data, 'peakFallProbability': 0.1}, require_absent=True)]
        )
        raise AssertionError('duplicate create must hit precondition')
    except PreconditionFailed:
        pass


def test_lost_commit_response_identical_retry_is_noop():
    storage, publisher = _publisher()
    projector = _projector()
    doc = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_LOST',
            started_at=datetime(2026, 3, 15, 10, 0, 0),
            peak_fall_probability=0.55,
            positive_window_count=1,
        )
    )
    storage.lose_commit_response = True
    try:
        publisher.publish_document(doc)
        raise AssertionError('expected lost-response fault')
    except RuntimeError as exc:
        assert 'lost' in str(exc)
    # Document was committed; retry must be safe noop.
    assert storage.get(
        f'patients/{PATIENT}/fallEvents/{doc.document_id}'
    ) is not None
    again = publisher.publish_document(doc)
    assert again.noop


def test_restart_safe_replay_preserves_risk_sequence():
    with TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        allocation_store = AllocationStore(tmp_path / 'alloc.json')
        bundle_store = ReplayBundleStore(tmp_path / 'bundle.json')
        storage = InMemoryRecordStorage()
        profiles = {PATIENT: {'role': 'patient', 'status': 'active'}}

        def build(projector, allocation):
            risk = projector.project_risk_snapshot(
                {
                    'patient_id': PATIENT,
                    'calculated_at': '2026-03-15T10:07:00',
                    'risk': {
                        'raw_score': 0,
                        'final_score': 0,
                        'risk_level': 'LOW',
                        'components': {
                            'recent_serious_fall_event': {
                                'points': 0,
                                'maximum': 40,
                            },
                            'persistent_shuffling': {
                                'points': 0,
                                'maximum': 25,
                                'available': False,
                                'ratio': None,
                            },
                            'possible_fall_frequency': {
                                'points': 0,
                                'maximum': 15,
                            },
                            'mobility_decline': {
                                'points': 0,
                                'maximum': 20,
                                'available': False,
                                'decline_ratio': None,
                            },
                        },
                        'safety_overrides': [],
                        'reasons': ['Personal mobility-decline scoring is currently unavailable.'],
                    },
                }
            )
            return [], [], [risk]

        first = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=PATIENT,
            fresh_allocation=True,
            build_projections=build,
        )
        first_key = first.risks[0]['data']['sourceRecordKey']
        assert 'seq_000001' in first_key
        # Persist happened before publish.
        assert bundle_store.load() is not None

        publish_replay_bundle(
            first, storage=storage, profile_lookup=profiles.get
        )
        # Restart: resume must not mint seq_000002 for the same calculation.
        resumed = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=PATIENT,
            fresh_allocation=False,
            build_projections=build,
        )
        assert resumed.risks[0]['data']['sourceRecordKey'] == first_key
        assert resumed.risks[0]['documentId'] == first.risks[0]['documentId']
        again = publish_replay_bundle(
            resumed, storage=storage, profile_lookup=profiles.get
        )
        assert again.noop
        assert len(storage.snapshot()) == 1


def test_crash_before_persist_does_not_publish():
    with TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        allocation_store = AllocationStore(tmp_path / 'alloc.json')
        bundle_store = ReplayBundleStore(tmp_path / 'bundle.json')

        def build_then_crash(projector, allocation):
            raise RuntimeError('crash before persist')

        try:
            prepare_and_persist_replay(
                allocation_store=allocation_store,
                bundle_store=bundle_store,
                patient_id=PATIENT,
                fresh_allocation=True,
                build_projections=build_then_crash,
            )
            raise AssertionError('expected crash')
        except RuntimeError:
            pass
        assert bundle_store.load() is None


def test_idempotent_and_fall_resolution():
    storage, publisher = _publisher()
    projector = _projector()
    pending = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_0001',
            started_at=datetime(2026, 3, 15, 10, 0, 0, 250000),
            peak_fall_probability=0.91,
            positive_window_count=2,
        )
    )
    assert publisher.publish_document(pending).written
    assert publisher.publish_document(pending).noop
    resolved = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_0001',
            started_at=datetime(2026, 3, 15, 10, 0, 0, 250000),
            peak_fall_probability=0.91,
            positive_window_count=2,
            status='DISMISSED',
            resolved_at=datetime(2026, 3, 15, 10, 0, 30, 250000),
            confirmation_result='IM_OK',
        )
    )
    assert resolved.document_id == pending.document_id
    assert publisher.publish_document(resolved).updated
    assert publisher.publish_document(resolved).noop
    try:
        publisher.publish_document(pending)
        raise AssertionError('stale pending must fail')
    except PublicationConflictError:
        pass


def test_nan_decline_ratio_rejected():
    storage, publisher = _publisher()
    projector = _projector('epoch_nan')
    risk = projector.project_risk_snapshot(_low_risk_payload(calculated_at='2026-03-15T10:08:00'))
    risk.data['risk']['components']['mobility_decline'] = {
        'points': 5,
        'maximum': 20,
        'available': True,
        'decline_ratio': float('nan'),
    }
    before = len(storage.snapshot())
    try:
        publisher.publish_document(risk)
        raise AssertionError('NaN decline_ratio must fail validation')
    except PublicationValidationError as exc:
        assert 'decline_ratio' in str(exc) or 'finite' in str(exc)
    assert len(storage.snapshot()) == before


def _assert_mobility_rejected(mutator, *, calculated_at: str, label: str) -> None:
    storage, publisher = _publisher()
    projector = _projector(f'epoch_mob_{label}')
    inputs = _canonical_unavailable_mobility_inputs()
    mutator(inputs)
    risk = projector.project_risk_snapshot(
        _low_risk_payload(calculated_at=calculated_at, mobility_inputs=inputs)
    )
    assert 'mobility_inputs' in risk.data
    assert 'mobility_inputs' not in risk.data['risk']
    before = len(storage.snapshot())
    try:
        publisher.publish_document(risk)
        raise AssertionError(f'{label} must fail validation')
    except PublicationValidationError:
        pass
    assert len(storage.snapshot()) == before


def test_mobility_inputs_nan_current_active_ratio_rejected():
    _assert_mobility_rejected(
        lambda inputs: inputs.__setitem__('current_active_ratio', float('nan')),
        calculated_at='2026-03-15T10:10:00',
        label='nan_ratio',
    )


def test_mobility_inputs_string_current_active_ratio_rejected():
    _assert_mobility_rejected(
        lambda inputs: inputs.__setitem__('current_active_ratio', 'invalid-number'),
        calculated_at='2026-03-15T10:11:00',
        label='string_ratio',
    )


def test_mobility_inputs_malformed_baseline_count_bool_rejected():
    _assert_mobility_rejected(
        lambda inputs: inputs.__setitem__('valid_baseline_days', '3'),
        calculated_at='2026-03-15T10:12:00',
        label='string_days',
    )
    _assert_mobility_rejected(
        lambda inputs: inputs.__setitem__('baseline_available', 'false'),
        calculated_at='2026-03-15T10:12:01',
        label='string_bool',
    )
    _assert_mobility_rejected(
        lambda inputs: inputs.__setitem__('baseline_days_used', [1, 2]),
        calculated_at='2026-03-15T10:12:02',
        label='non_string_list',
    )
    _assert_mobility_rejected(
        lambda inputs: inputs.__setitem__('current_day_valid', 1),
        calculated_at='2026-03-15T10:12:03',
        label='int_bool',
    )


def test_mobility_inputs_valid_unavailable_accepted():
    storage, publisher = _publisher()
    projector = _projector('epoch_mob_ok')
    risk = projector.project_risk_snapshot(
        _low_risk_payload(calculated_at='2026-03-15T10:13:00')
    )
    assert risk.data['mobility_inputs']['current_active_ratio'] is None
    assert risk.data['mobility_inputs']['baseline_available'] is False
    assert publisher.publish_document(risk).written


def test_replay_rejects_invalid_mobility_with_zero_writes():
    storage, _ = _publisher()
    profiles = {PATIENT: {'role': 'patient', 'status': 'active'}}
    projector = _projector('epoch_replay_preval')
    window = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 10, 0, 0),
        interval_end=datetime(2026, 3, 15, 10, 1, 0),
        segments=[
            ActivitySegment(
                activity='WALKING',
                start_time=datetime(2026, 3, 15, 10, 0, 0),
                end_time=datetime(2026, 3, 15, 10, 1, 0),
            )
        ],
    )
    bad_inputs = _canonical_unavailable_mobility_inputs()
    bad_inputs['current_active_ratio'] = float('nan')
    risk = projector.project_risk_snapshot(
        _low_risk_payload(
            calculated_at='2026-03-15T10:09:00',
            mobility_inputs=bad_inputs,
        )
    )
    bundle = ReplayBundle(
        patient_id=PATIENT,
        install_id='install_pub',
        allocation_epoch='epoch_replay_preval',
        risk_sequence=1,
        windows=[
            {
                'window': {
                    'collection': window.window.collection,
                    'documentId': window.window.document_id,
                    'data': dict(window.window.data),
                },
                'segments': [
                    {
                        'collection': s.collection,
                        'documentId': s.document_id,
                        'data': dict(s.data),
                    }
                    for s in window.segments
                ],
            }
        ],
        falls=[],
        risks=[
            {
                'collection': risk.collection,
                'documentId': risk.document_id,
                'data': dict(risk.data),
            }
        ],
    )
    try:
        publish_replay_bundle(
            bundle, storage=storage, profile_lookup=profiles.get
        )
        raise AssertionError('invalid mobility_inputs must reject entire replay')
    except PublicationValidationError:
        pass
    snap = storage.snapshot()
    assert not any('activityWindows' in p or 'activitySegments' in p for p in snap)
    assert not any('riskSnapshots' in p for p in snap)


def test_replay_rejects_invalid_risk_with_zero_writes():
    storage, _ = _publisher()
    profiles = {PATIENT: {'role': 'patient', 'status': 'active'}}
    projector = _projector('epoch_replay_preval2')
    window = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 10, 0, 0),
        interval_end=datetime(2026, 3, 15, 10, 1, 0),
        segments=[
            ActivitySegment(
                activity='WALKING',
                start_time=datetime(2026, 3, 15, 10, 0, 0),
                end_time=datetime(2026, 3, 15, 10, 1, 0),
            )
        ],
    )
    risk = projector.project_risk_snapshot(_low_risk_payload(calculated_at='2026-03-15T10:09:30'))
    risk.data['risk']['components']['mobility_decline'] = {
        'points': 4,
        'maximum': 20,
        'available': True,
        'decline_ratio': float('nan'),
    }
    bundle = ReplayBundle(
        patient_id=PATIENT,
        install_id='install_pub',
        allocation_epoch='epoch_replay_preval2',
        risk_sequence=1,
        windows=[
            {
                'window': {
                    'collection': window.window.collection,
                    'documentId': window.window.document_id,
                    'data': dict(window.window.data),
                },
                'segments': [
                    {
                        'collection': s.collection,
                        'documentId': s.document_id,
                        'data': dict(s.data),
                    }
                    for s in window.segments
                ],
            }
        ],
        falls=[],
        risks=[
            {
                'collection': risk.collection,
                'documentId': risk.document_id,
                'data': dict(risk.data),
            }
        ],
    )
    try:
        publish_replay_bundle(
            bundle, storage=storage, profile_lookup=profiles.get
        )
        raise AssertionError('invalid risk must reject entire replay')
    except PublicationValidationError:
        pass
    snap = storage.snapshot()
    assert not any('activityWindows' in p or 'activitySegments' in p for p in snap)
    assert not any('riskSnapshots' in p for p in snap)

def test_prepare_rejects_conflicting_install_and_mismatches():
    with TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        allocation_store = AllocationStore(tmp_path / 'alloc.json')
        bundle_store = ReplayBundleStore(tmp_path / 'bundle.json')

        def build(projector, allocation):
            risk = projector.project_risk_snapshot(
                _low_risk_payload(calculated_at='2026-03-15T11:00:00')
            )
            return [], [], [risk]

        first = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=PATIENT,
            install_id='install_alpha',
            fresh_allocation=True,
            build_projections=build,
        )
        assert first.install_id == 'install_alpha'

        try:
            prepare_and_persist_replay(
                allocation_store=allocation_store,
                bundle_store=bundle_store,
                patient_id=PATIENT,
                install_id='install_beta',
                fresh_allocation=False,
                build_projections=build,
            )
            raise AssertionError('conflicting install must be rejected')
        except PublicationValidationError as exc:
            assert 'install' in str(exc).lower()

        # Allocation/bundle epoch mismatch (simulated interruption).
        stale_alloc = allocation_store.load()
        assert stale_alloc is not None
        allocation_store.save(
            AllocationState(
                patient_id=stale_alloc.patient_id,
                install_id=stale_alloc.install_id,
                allocation_epoch='epoch_orphaned_after_interrupt',
                risk_sequence=0,
            )
        )
        try:
            prepare_and_persist_replay(
                allocation_store=allocation_store,
                bundle_store=bundle_store,
                patient_id=PATIENT,
                install_id='install_alpha',
                fresh_allocation=False,
                build_projections=build,
            )
            raise AssertionError('epoch mismatch must be rejected')
        except PublicationValidationError as exc:
            assert 'epoch' in str(exc).lower()

        # Restore matching allocation, then poison a record namespace.
        allocation_store.save(stale_alloc)
        poisoned = bundle_store.load()
        assert poisoned is not None
        poisoned.risks[0]['data']['sourceNamespace'] = 'install_alpha:wrong_epoch'
        # document id no longer matches namespace — validation must fail.
        bundle_store.save(poisoned)
        try:
            prepare_and_persist_replay(
                allocation_store=allocation_store,
                bundle_store=bundle_store,
                patient_id=PATIENT,
                fresh_allocation=False,
                build_projections=build,
            )
            raise AssertionError('namespace inconsistency must be rejected')
        except PublicationValidationError:
            pass


def test_interruption_between_bundle_and_allocation_rejected():
    with TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        allocation_store = AllocationStore(tmp_path / 'alloc.json')
        bundle_store = ReplayBundleStore(tmp_path / 'bundle.json')

        def build(projector, allocation):
            risk = projector.project_risk_snapshot(
                _low_risk_payload(calculated_at='2026-03-15T12:00:00')
            )
            return [], [], [risk]

        prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=PATIENT,
            install_id='install_pub',
            fresh_allocation=True,
            build_projections=build,
        )
        original_alloc = allocation_store.load()
        assert original_alloc is not None

        # Simulate: new bundle written, allocation not yet updated.
        replacement = ReplayBundle(
            patient_id=PATIENT,
            install_id='install_pub',
            allocation_epoch='epoch_replacement_only',
            risk_sequence=1,
            windows=[],
            falls=[],
            risks=bundle_store.load().risks,
        )
        # Fix namespace on copied risks to match replacement epoch for a pure
        # metadata mismatch case (allocation still on original epoch).
        for entry in replacement.risks:
            entry['data'] = dict(entry['data'])
            entry['data']['sourceNamespace'] = (
                f'{replacement.install_id}:{replacement.allocation_epoch}'
            )
        bundle_store.save(replacement)
        # Bundle save may fail document_id check on resume; either way resume
        # must not silently continue with mismatched allocation.
        try:
            prepare_and_persist_replay(
                allocation_store=allocation_store,
                bundle_store=bundle_store,
                patient_id=PATIENT,
                fresh_allocation=False,
                build_projections=build,
            )
            raise AssertionError('interrupted replacement must be rejected')
        except PublicationValidationError:
            pass

        # Allocation without bundle.
        bundle_store.path.unlink()
        allocation_store.save(original_alloc)
        try:
            prepare_and_persist_replay(
                allocation_store=allocation_store,
                bundle_store=bundle_store,
                patient_id=PATIENT,
                fresh_allocation=False,
                build_projections=build,
            )
            raise AssertionError('allocation without bundle must be rejected')
        except PublicationValidationError as exc:
            assert 'bundle' in str(exc).lower()


def test_lost_response_retry_preserves_record_ids():
    with TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        allocation_store = AllocationStore(tmp_path / 'alloc.json')
        bundle_store = ReplayBundleStore(tmp_path / 'bundle.json')
        storage = InMemoryRecordStorage()
        profiles = {PATIENT: {'role': 'patient', 'status': 'active'}}

        def build(projector, allocation):
            risk = projector.project_risk_snapshot(
                _low_risk_payload(calculated_at='2026-03-15T13:00:00')
            )
            return [], [], [risk]

        bundle = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=PATIENT,
            install_id='install_pub',
            fresh_allocation=True,
            build_projections=build,
        )
        doc_id = bundle.risks[0]['documentId']
        storage.lose_commit_response = True
        try:
            publish_replay_bundle(
                bundle, storage=storage, profile_lookup=profiles.get
            )
            raise AssertionError('expected lost-response fault')
        except RuntimeError as exc:
            assert 'lost' in str(exc)
        resumed = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=PATIENT,
            fresh_allocation=False,
            build_projections=build,
        )
        assert resumed.risks[0]['documentId'] == doc_id
        again = publish_replay_bundle(
            resumed, storage=storage, profile_lookup=profiles.get
        )
        assert again.noop or again.written
        stored = storage.get(
            f'patients/{PATIENT}/riskSnapshots/{doc_id}'
        )
        assert stored is not None


def verify():
    test_destination_rejects_lookalikes_without_contact()
    test_publish_document_rejects_window_collections()
    test_profile_lookup_required_for_executable_path()
    test_publish_many_validates_all_before_side_effects()
    test_mutable_payload_tampering_rejected_at_boundary()
    test_duplicate_segments_in_bundle_rejected_before_write()
    test_versioned_precondition_create_conflict()
    test_lost_commit_response_identical_retry_is_noop()
    test_restart_safe_replay_preserves_risk_sequence()
    test_crash_before_persist_does_not_publish()
    test_idempotent_and_fall_resolution()
    test_nan_decline_ratio_rejected()
    test_mobility_inputs_nan_current_active_ratio_rejected()
    test_mobility_inputs_string_current_active_ratio_rejected()
    test_mobility_inputs_malformed_baseline_count_bool_rejected()
    test_mobility_inputs_valid_unavailable_accepted()
    test_replay_rejects_invalid_mobility_with_zero_writes()
    test_replay_rejects_invalid_risk_with_zero_writes()
    test_prepare_rejects_conflicting_install_and_mismatches()
    test_interruption_between_bundle_and_allocation_rejected()
    test_lost_response_retry_preserves_record_ids()
    print('PASS: corrected publication harness / destination / replay')


if __name__ == '__main__':
    verify()
