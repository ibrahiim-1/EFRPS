"""Bind a genuine recorded model event to a prepared demo run, never live sensors."""

from datetime import timedelta

from ai.runtime.fall_events import STATUS_POSSIBLE_FALL
from ai.runtime.records.hospital_demo_directory import HospitalDemoRefused
from ai.runtime.records.caretaker_emergency_alert_push import parse_operational_utc
from ai.runtime.sensor_replay import replay_identity_from_sample
from ai.verification.recorded_shared_emergency_demo import infer_recorded_fall

RECORDED_SOURCE = 'recorded_sisfall'
MANUAL_SOURCE = 'manual_synthetic'
RELEASE_DELAY = timedelta(seconds=10)  # Explicit presentation timing, not measured fall onset.


def evidence_path(run):
    return f'patientSessionReplayEvidence/{run}'


def load_recorded_event(patient):
    inference = infer_recorded_fall(patient)
    if (inference.evidence_kind != 'real_model_recorded_sensor_replay'
            or inference.patient_id != patient or inference.engine.patient_id != patient
            or len(inference.engine.events) != 1 or inference.engine.events[0].status != STATUS_POSSIBLE_FALL):
        raise HospitalDemoRefused('recorded_event_required', 409)
    event = inference.engine.events[0]
    identity = replay_identity_from_sample(inference.sample, evidence_kind=inference.evidence_kind,
                                          inferred_windows=inference.inferred_windows)
    proof = {'schemaVersion': 1, 'eventSource': RECORDED_SOURCE, 'evidenceKind': inference.evidence_kind,
             'identity': identity, 'processedSamples': inference.processed_samples,
             'inferredWindows': dict(inference.inferred_windows), 'runtimeEventId': event.event_id,
             'runtimeEventStatus': event.status, 'runtimeEventCount': 1,
             'response': 'scripted_call_for_help', 'releaseDelaySeconds': int(RELEASE_DELAY.total_seconds())}
    return inference.engine, proof


def recorded_observations(storage, *, uid, run, link, incident):
    path = evidence_path(run)
    stored = storage.get(path)
    fall_path = f'patients/{uid}/fallEvents/{incident}'
    fall = storage.get(fall_path)
    proof = {} if stored is None else stored.data
    identity = proof.get('identity') or {}
    if (stored is None or fall is None or proof.get('schemaVersion') != 1
            or proof.get('eventSource') != RECORDED_SOURCE
            or proof.get('evidenceKind') != 'real_model_recorded_sensor_replay'
            or proof.get('ownerUid') != uid or proof.get('runId') != run
            or proof.get('linkId') != link or proof.get('fallDocumentId') != incident
            or proof.get('runtimeEventCount') != 1 or proof.get('runtimeEventStatus') != STATUS_POSSIBLE_FALL
            or proof.get('response') != 'scripted_call_for_help'
            or proof.get('releaseDelaySeconds') != RELEASE_DELAY.total_seconds()
            or identity.get('catalog_id') != 'fall_train'
            or identity.get('evidence_kind') != proof['evidenceKind']
            or identity.get('sample_count') != proof.get('processedSamples')
            or proof.get('inferredWindows', {}).get('sisfall', 0) < 1
            or not proof.get('runtimeEventId') or fall.data.get('runtimeEventId') != proof['runtimeEventId']):
        raise HospitalDemoRefused('recorded_evidence_unavailable', 409)
    return {path: stored, fall_path: fall}


def recorded_release_due(snapshot, saved, now):
    monitoring = saved.data.get('monitoring', {})
    return (snapshot.get('monitoringStatus') == 'ready'
            and snapshot.get('monitoringSessionExpired') is not True
            and now >= parse_operational_utc(monitoring.get('readyAt'), field='readyAt') + RELEASE_DELAY)
