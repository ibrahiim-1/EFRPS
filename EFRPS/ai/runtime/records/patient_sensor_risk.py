"""Owner-only demo risk estimate from completed hardware fall history."""

import re
from datetime import datetime, time, timedelta, timezone
from types import SimpleNamespace

from ..fall_events import STATUS_DISMISSED
from .wearable_activity import activity_days, mobility_inputs
from ..risk_engine import EFRPSRiskEngine
from .caretaker_emergency_alerts import format_alert_created_at
from .completed_emergency import read_completed_emergency
from .errors import PublicationValidationError
from .fall_response import require_safe_document_id, workflow_projection_path
from .hospital_demo_directory import HospitalDemoRefused
from .timestamps import parse_naive_timestamp_text
from .usb_monitoring_session import BLE_SOURCE, USB_SOURCE, reserved_incident, sensor_path
from .validation import require_safe_patient_id


def read_patient_sensor_risk(storage, uid, *, now, activity=False, link=None):
    uid = require_safe_patient_id(uid)
    profile_path = f'users/{uid}'
    profile = storage.get(profile_path)
    if profile is None or profile.data.get('role') != 'patient' or profile.data.get('status') != 'active':
        raise HospitalDemoRefused('access_denied', 403)

    candidates = storage.patient_emergency_candidates(uid)
    events = []
    cutoff = now - timedelta(days=14 if activity else 7)
    for fall_id, candidate in candidates:
        require_safe_document_id(fall_id, field='fallDocumentId')
        if candidate.data.get('patientId') != uid or candidate.data.get('fallDocumentId') != fall_id:
            continue
        try:
            resolved = parse_naive_timestamp_text(candidate.data['clinicalResolvedAt']).replace(tzinfo=timezone.utc)
        except (ValueError, TypeError, KeyError):
            continue
        if not cutoff <= resolved <= now:
            continue
        mapping = storage.get(f'patients/{uid}/hospitalIncidentRuns/{fall_id}')
        run = mapping.data.get('runId') if mapping is not None else None
        if (not isinstance(run, str) or re.fullmatch(r'[0-9a-f]{32}', run) is None
                or mapping.data != {'patientId': uid, 'fallDocumentId': fall_id, 'runId': run}
                or reserved_incident(run) != fall_id):
            continue
        verified_sensor = False
        for source, collection in ((BLE_SOURCE, 'patientBLEInputEvidence'), (USB_SOURCE, 'patientUSBInputEvidence')):
            proof = storage.get(f'{collection}/{run}')
            if proof is None:
                continue
            evidence = proof.data
            quality = evidence.get('quality')
            sensor = storage.get(sensor_path(source, run))
            if (sensor is not None and sensor.data.get('state') == 'released'
                    and sensor.data.get('ownerUid') == uid and sensor.data.get('runId') == run
                    and evidence.get('schemaVersion') == 1 and evidence.get('runId') == run
                    and evidence.get('ownerUid') == uid and evidence.get('eventSource') == source
                    and evidence.get('linkId') == sensor.data.get('linkId')
                    and (link is None or link == evidence.get('linkId'))
                    and evidence.get('detectionMethod') != 'bench_impact_rule'
                    and evidence.get('fallDocumentId') == fall_id and evidence.get('delivery') == 'fake'
                    and isinstance(quality, dict) and quality.get('timing_ok') is True):
                verified_sensor = True
                break
        if not verified_sensor:
            continue
        try:
            emergency = read_completed_emergency(storage, patient_id=uid, fall_document_id=fall_id)
        except PublicationValidationError:
            continue
        latest = storage.get(workflow_projection_path(uid, fall_id))
        if latest is not None and latest.version == candidate.version:
            events.append(SimpleNamespace(status=emergency.reason, resolved_at=resolved))

    days = activity_days(storage, uid, now, link) if activity else {}
    dismissals = [SimpleNamespace(status=STATUS_DISMISSED, resolved_at=datetime.fromisoformat(stamp))
                  for day in days.values() for stamp in day['dismissals']]
    engine = EFRPSRiskEngine()

    def estimate(at):
        mobility = mobility_inputs(days, at.date())
        recent = [e for e in events if at - timedelta(days=7) <= e.resolved_at <= at]
        dismissed = [e for e in dismissals if at - timedelta(hours=24) <= e.resolved_at <= at]
        covered = mobility['current_active_ratio'] is not None and (mobility['baseline_active_ratio'] or 0) > 0
        risk = engine.calculate(events=recent + dismissed, now=at, persistent_shuffling_observations=0,
                                locomotion_observations=0, **mobility) if recent or dismissed or covered else None
        return dict(score=risk['final_score'] if risk else None, level=risk['risk_level'] if risk else None,
                    verifiedFalls=len(recent), dismissed24h=len(dismissed), validBaselineDays=mobility['valid_baseline_days'])

    current = estimate(now)
    extra = {}
    if activity:
        history = []
        for offset in range(6, -1, -1):
            day = now.date() - timedelta(days=offset)
            at = now if not offset else datetime.combine(day, time.max, tzinfo=timezone.utc)
            observed = days.get(day, {})
            history.append(dict(day=day.isoformat(), seconds=observed.get('seconds', {}), score=estimate(at)['score']))
        latest = next((d for d in days.values() if d.get('observedAt')), {})
        extra = dict(history=history, lastActivity=latest.get('lastActivity'),
                     observedAt=latest.get('observedAt'), dismissed24h=current['dismissed24h'],
                     validBaselineDays=current['validBaselineDays'])
    latest_profile = storage.get(profile_path)
    if latest_profile is None or latest_profile.version != profile.version:
        raise HospitalDemoRefused('access_denied', 403)
    return {
        'patientId': uid,
        'calculatedAt': format_alert_created_at(now),
        'windowDays': 7,
        'verifiedFalls': current['verifiedFalls'],
        'historyLimited': len(candidates) >= 20,
        'coverage': 'ble_activity_history' if activity else 'confirmed_sensor_falls_only',
        'score': current['score'],
        'level': current['level'], **extra,
    }
