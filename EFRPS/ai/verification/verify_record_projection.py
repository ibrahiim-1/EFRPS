"""Verify canonical engine output → schemaVersion 1 projections.

Run from repository root:
  python -m ai.verification.verify_record_projection
"""

from __future__ import annotations

from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory

from ai.runtime.activity_history import ActivitySegment
from ai.runtime.fall_events import ConfirmableFallEvent
from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationStore
from ai.runtime.records.errors import RecordProjectionError
from ai.runtime.records.fixtures import (
    SHARED_FIXTURE_PATIENT_UID,
    build_shared_fixture_bundle,
    write_shared_fixtures,
)
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.allocation import AllocationState, NamespaceBinding


PATIENT = 'emu_patient_projection_001'


def _binding(epoch: str) -> NamespaceBinding:
    return NamespaceBinding(
        patient_id=PATIENT, install_id='install_proj_01', allocation_epoch=epoch
    )


def test_engine_to_documents():
    binding = _binding('epoch_20260315T100000_aaa')
    allocation = AllocationState(
        patient_id=PATIENT,
        install_id=binding.install_id,
        allocation_epoch=binding.allocation_epoch,
    )
    projector = PatientRecordProjector(binding, allocation=allocation)
    engine = EFRPSPatientDecisionEngine(patient_id=PATIENT)
    seg = ActivitySegment(
        activity='WALKING',
        start_time=datetime(2026, 3, 15, 10, 0, 0, 123456),
        end_time=datetime(2026, 3, 15, 10, 1, 0),
    )
    engine.add_activity_segment(seg.activity, seg.start_time, seg.end_time)
    bundle = projector.project_activity_window(
        interval_start=seg.start_time,
        interval_end=seg.end_time,
        segments=[seg],
    )
    assert bundle.window.data['schemaVersion'] == 1
    assert bundle.window.data['patientId'] == PATIENT
    assert bundle.window.data['windowId'] == bundle.window.document_id
    assert bundle.window.data['segmentCount'] == 1
    assert '123456' in bundle.window.data['intervalStart'] or bundle.window.data[
        'intervalStart'
    ].endswith('.123456') or '.123456' in bundle.window.data['intervalStart']
    # Fractional precision preserved on segment start.
    assert bundle.segments[0].data['startTime'] == '2026-03-15T10:00:00.123456'

    fall = engine.create_possible_fall_event(
        event_id='PFE_0001',
        started_at=datetime(2026, 3, 15, 10, 2, 0, 1),
        peak_probability=0.8,
        positive_window_count=1,
    )
    pending = projector.project_fall_event(fall)
    assert pending.data['status'] == 'POSSIBLE_FALL'
    assert pending.document_id == document_id_for(
        binding.source_namespace, 'PFE_0001'
    )
    engine.resolve_fall_event('PFE_0001', 'IM_OK', datetime(2026, 3, 15, 10, 2, 10))
    resolved = projector.project_fall_event(engine.events[0])
    assert resolved.document_id == pending.document_id
    assert resolved.data['confirmationResult'] == 'IM_OK'

    risk = projector.project_risk_snapshot(engine.calculate_risk(datetime(2026, 3, 15, 10, 3)))
    assert risk.data['snapshotId'] == risk.document_id
    assert 'seq_000001' in risk.data['sourceRecordKey']
    assert isinstance(risk.data['risk']['reasons'], list)


def test_reject_demo_relabel_and_mismatch():
    binding = _binding('epoch_20260315T100000_bbb')
    projector = PatientRecordProjector(binding)
    try:
        projector.project_risk_snapshot(
            {
                'patient_id': 'EFRPS_DEMO_PATIENT_001',
                'calculated_at': '2026-03-15T10:00:00',
                'risk': {'raw_score': 0, 'final_score': 0, 'risk_level': 'LOW',
                         'components': {}, 'safety_overrides': [], 'reasons': []},
            },
            sequence=1,
        )
        raise AssertionError('expected mismatch rejection')
    except RecordProjectionError:
        pass

    try:
        PatientRecordProjector(
            NamespaceBinding(
                patient_id='EFRPS_DEMO_PATIENT_001',
                install_id='install_x',
                allocation_epoch='epoch_1',
            )
        )
        raise AssertionError('demo clinical id must be rejected')
    except RecordProjectionError:
        pass


def test_zero_and_excessive_segments():
    binding = _binding('epoch_20260315T100000_ccc')
    projector = PatientRecordProjector(binding)
    zero = projector.project_activity_window(
        interval_start=datetime(2026, 3, 15, 12, 0, 0),
        interval_end=datetime(2026, 3, 15, 12, 30, 0),
        segments=[],
    )
    assert zero.window.data['segmentCount'] == 0
    assert zero.segments == ()

    from datetime import timedelta

    too_many = []
    cursor = datetime(2026, 3, 15, 13, 0, 0)
    for _ in range(500):
        nxt = cursor + timedelta(seconds=1)
        too_many.append(
            ActivitySegment(activity='STANDING', start_time=cursor, end_time=nxt)
        )
        cursor = nxt
    try:
        projector.project_activity_window(
            interval_start=datetime(2026, 3, 15, 13, 0, 0),
            interval_end=cursor,
            segments=too_many,
        )
        raise AssertionError('expected oversized rejection')
    except RecordProjectionError as exc:
        assert '499' in str(exc)


def test_allocation_resume_and_fresh_epoch():
    with TemporaryDirectory() as tmp:
        store = AllocationStore(Path(tmp) / 'alloc.json')
        first = store.open_session(patient_id=PATIENT, fresh_allocation=True)
        resumed = store.open_session(patient_id=PATIENT, fresh_allocation=False)
        assert resumed.allocation_epoch == first.allocation_epoch
        assert resumed.install_id == first.install_id
        fresh = store.open_session(patient_id=PATIENT, fresh_allocation=True)
        assert fresh.allocation_epoch != first.allocation_epoch
        assert fresh.install_id == first.install_id


def test_two_sessions_pfe_0001_distinct():
    a = PatientRecordProjector(_binding('epoch_A'))
    b = PatientRecordProjector(_binding('epoch_B'))
    event = ConfirmableFallEvent(
        event_id='PFE_0001',
        started_at=datetime(2026, 3, 15, 10, 0, 0),
        peak_fall_probability=0.9,
        positive_window_count=1,
    )
    doc_a = a.project_fall_event(event)
    doc_b = b.project_fall_event(event)
    assert doc_a.document_id != doc_b.document_id
    assert doc_a.data['sourceRecordKey'] == doc_b.data['sourceRecordKey'] == 'PFE_0001'


def test_shared_fixture_generation():
    bundle = build_shared_fixture_bundle()
    assert bundle['meta']['patientId'] == SHARED_FIXTURE_PATIENT_UID
    assert bundle['fallPending']['documentId'] == bundle['fallResolved']['documentId']
    assert bundle['activityWindow']['data']['segmentCount'] == 2
    assert bundle['zeroActivityWindow']['data']['segmentCount'] == 0
    # Fractional timestamps present.
    assert '.' in bundle['activitySegments'][0]['data']['startTime']
    root = Path(__file__).resolve().parents[2]
    out = write_shared_fixtures(
        root / 'frontend' / 'test' / 'support' / 'shared_record_fixtures'
    )
    assert out.exists()
    # Also mirror under ai for Python consumers.
    write_shared_fixtures(root / 'ai' / 'evaluation' / 'RecordPublication')
    print(f'Wrote shared fixtures to {out}')


def verify():
    test_engine_to_documents()
    test_reject_demo_relabel_and_mismatch()
    test_zero_and_excessive_segments()
    test_allocation_resume_and_fresh_epoch()
    test_two_sessions_pfe_0001_distinct()
    test_shared_fixture_generation()
    print('PASS: record projection / identity / shared fixtures')


if __name__ == '__main__':
    verify()
