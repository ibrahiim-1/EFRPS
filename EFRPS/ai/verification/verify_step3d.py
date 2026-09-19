"""Run from repository root: python -m ai.verification.verify_step3d."""
from datetime import datetime, date, time, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
from ai.runtime import EFRPSPatientDecisionEngine, load_runtime_contract, save_patient_state, load_patient_state

def add_synthetic_day(engine, day, active_ratio, waking_hours=10.0):
    if isinstance(day, str):
        day = date.fromisoformat(day)
    midnight = datetime.combine(day, time.min)
    wake_start = midnight + timedelta(hours=8)
    wake_end = wake_start + timedelta(hours=waking_hours)
    next_midnight = midnight + timedelta(days=1)
    active_hours = waking_hours * active_ratio
    active_end = wake_start + timedelta(hours=active_hours)
    if wake_start > midnight:
        engine.add_activity_segment('LAYING', midnight, wake_start)
    if active_end > wake_start:
        engine.add_activity_segment('WALKING', wake_start, active_end)
    if wake_end > active_end:
        engine.add_activity_segment('SITTING', active_end, wake_end)
    if next_midnight > wake_end:
        engine.add_activity_segment('LAYING', wake_end, next_midnight)

def verify():
    load_runtime_contract()
    patient = EFRPSPatientDecisionEngine(patient_id='EFRPS_DEMO_PATIENT_001')
    baseline_days = [('2026-09-01', 0.5), ('2026-09-02', 0.52), ('2026-09-03', 0.48), ('2026-09-04', 0.51), ('2026-09-05', 0.49), ('2026-09-06', 0.5), ('2026-09-07', 0.8)]
    for day, ratio in baseline_days:
        add_synthetic_day(patient, day, active_ratio=ratio)
    add_synthetic_day(patient, '2026-09-08', active_ratio=0.48)
    LOW_TIME = datetime(2026, 9, 8, 20, 0)
    snapshot_low = patient.calculate_risk(LOW_TIME)
    if snapshot_low['risk']['final_score'] != 0:
        raise AssertionError('Low snapshot expected score 0.')
    if snapshot_low['risk']['risk_level'] != 'LOW':
        raise AssertionError('Snapshot 1 should be LOW.')
    add_synthetic_day(patient, '2026-09-09', active_ratio=0.35)
    shuffle_start = datetime(2026, 9, 9, 14, 0)
    for index in range(100):
        timestamp = shuffle_start + timedelta(minutes=index * 2)
        patient.add_shuffling_observation(timestamp, locomotion_observation=True, persistent_shuffling=index < 25)
    event_1 = patient.create_possible_fall_event(event_id='PFE_1001', started_at=datetime(2026, 9, 9, 12, 0), peak_probability=0.71, positive_window_count=2)
    patient.resolve_fall_event('PFE_1001', 'IM_OK', datetime(2026, 9, 9, 12, 0, 10))
    event_2 = patient.create_possible_fall_event(event_id='PFE_1002', started_at=datetime(2026, 9, 9, 15, 0), peak_probability=0.76, positive_window_count=3)
    patient.resolve_fall_event('PFE_1002', 'IM_OK', datetime(2026, 9, 9, 15, 0, 10))
    MODERATE_TIME = datetime(2026, 9, 9, 19, 0)
    snapshot_moderate = patient.calculate_risk(MODERATE_TIME)
    if snapshot_moderate['risk']['final_score'] != 34:
        raise AssertionError(f"Moderate snapshot expected score 34, received {snapshot_moderate['risk']['final_score']}.")
    if snapshot_moderate['risk']['risk_level'] != 'MODERATE':
        raise AssertionError('Snapshot 2 should be MODERATE.')
    patient.create_possible_fall_event(event_id='PFE_1003', started_at=datetime(2026, 9, 9, 19, 30), peak_probability=0.94, positive_window_count=5)
    patient.resolve_fall_event('PFE_1003', 'NO_RESPONSE', datetime(2026, 9, 9, 19, 30, 10))
    HIGH_TIME = datetime(2026, 9, 9, 19, 31)
    snapshot_high = patient.calculate_risk(HIGH_TIME)
    if snapshot_high['risk']['raw_score'] != 74:
        raise AssertionError('High snapshot raw score should be 74.')
    if snapshot_high['risk']['risk_level'] != 'HIGH':
        raise AssertionError('Snapshot 3 should be HIGH.')
    patient.create_possible_fall_event(event_id='PFE_1004', started_at=datetime(2026, 9, 10, 9, 0), peak_probability=0.91, positive_window_count=4)
    patient.resolve_fall_event('PFE_1004', 'CALL_FOR_HELP', datetime(2026, 9, 10, 9, 0, 10))
    REPEATED_EVENT_TIME = datetime(2026, 9, 10, 9, 5)
    snapshot_repeated = patient.calculate_risk(REPEATED_EVENT_TIME)
    if snapshot_repeated['risk']['final_score'] < 80:
        raise AssertionError('Repeated serious-event snapshot must be at least 80.')
    if 'TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80' not in snapshot_repeated['risk']['safety_overrides']:
        raise AssertionError('Repeated-event minimum-80 override was not applied.')
    if len(patient.events) != 4:
        raise AssertionError('Expected exactly four simulated fall events.')
    snapshots = [snapshot_low, snapshot_moderate, snapshot_high, snapshot_repeated]
    assert [s['risk']['final_score'] for s in snapshots] == [0, 34, 74, 80]
    assert [s['risk']['risk_level'] for s in snapshots] == ['LOW', 'MODERATE', 'HIGH', 'HIGH']
    with TemporaryDirectory() as directory:
        path = Path(directory) / 'state.json'
        save_patient_state(patient, path)
        restored = load_patient_state(path)
        assert restored.export_state() == patient.export_state()
        assert restored.calculate_risk(REPEATED_EVENT_TIME) == snapshot_repeated
    print('PASS: LOW 0 -> MODERATE 34 -> HIGH 74 -> HIGH 80; full state and snapshot reload identical.')
    return snapshots

if __name__ == '__main__':
    verify()
