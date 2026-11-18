"""A reserved USB monitoring session is NOT an emergency or a published fall."""
from datetime import timedelta
import re

from .caretaker_emergency_alert_push import parse_operational_utc
from .caretaker_emergency_alerts import format_alert_created_at
from .hospital_demo_workflow import _location_submission, MONITORING_WINDOW, HEALTH_WINDOW
from .hospital_demo_directory import HospitalDemoRefused
from .identity import document_id_for, format_namespace
from .storage import WriteOp

USB_SOURCE = 'usb_sensor'
BLE_SOURCE = 'ble_sensor'
SENSOR_SOURCES = (USB_SOURCE, BLE_SOURCE)
FALL_CONFIRMATION_WINDOW = timedelta(seconds=20)


def usb_path(run):
    return f'patientUSBMonitoringRuns/{run}'


def sensor_path(source, run):
    if source not in SENSOR_SOURCES:
        raise ValueError('unsupported_sensor_source')
    return usb_path(run) if source == USB_SOURCE else f'patientBLEMonitoringRuns/{run}'


def reserved_incident(run):
    # Same deterministic namespace used by the existing real-event demo publisher.
    # Reserving an ID creates no fall, emergency projection, journal or alert.
    return document_id_for(format_namespace('replay_emergency', f'epoch_{run}'), 'PFE_0001')


def pending_usb_view(storage, *, uid, run, link, action, location, now, source=USB_SOURCE,
                     confirmation_id=None, decision=None):
    path = sensor_path(source, run)
    observed = storage.get(path)
    data = {} if observed is None else observed.data
    if (data.get('ownerUid') != uid or data.get('runId') != run or data.get('linkId') != link
            or data.get('state') != 'streaming'):
        raise HospitalDemoRefused('usb_session_unavailable', 409)
    monitoring = dict(data['monitoring'])
    confirmation = data.get('fallConfirmation')
    if action not in ('session', 'view', 'monitoring_ready', 'monitoring_health', 'respond_to_fall'):
        raise HospitalDemoRefused('usb_event_not_detected', 409)
    if action == 'respond_to_fall':
        if (not isinstance(confirmation_id, str) or re.fullmatch(r'[a-f0-9]{32}', confirmation_id) is None
                or decision not in ('IM_OK', 'CALL_FOR_HELP')):
            raise HospitalDemoRefused('invalid_fall_response', 400)
        if (confirmation is None or confirmation['id'] != confirmation_id or
                confirmation.get('decision') is not None or monitoring['status'] != 'ready' or
                now >= parse_operational_utc(confirmation['deadlineAt'], field='deadlineAt')):
            raise HospitalDemoRefused('fall_confirmation_closed', 409)
        confirmation = {**confirmation, 'decision': decision, 'respondedAt': format_alert_created_at(now)}
        storage.commit([WriteOp(path, {**data, 'fallConfirmation': confirmation}, expected_version=observed.version)])
    if action in ('monitoring_ready', 'monitoring_health'):
        submitted = _location_submission(location)
        if action == 'monitoring_ready':
            if submitted['status'] != 'captured':
                raise HospitalDemoRefused('location_required', 409)
            monitoring.update(status='ready', readyAt=monitoring.get('readyAt', format_alert_created_at(now)))
        monitoring.update(healthStatus='available' if submitted['status'] == 'captured' else submitted['status'],
                          healthCheckedAt=format_alert_created_at(now))
        storage.commit([WriteOp(path, {**data, 'monitoring': monitoring}, expected_version=observed.version)])
    expired = ('readyAt' in monitoring and
               parse_operational_utc(monitoring['readyAt'], field='readyAt') <= now - MONITORING_WINDOW)
    prompt = None
    if confirmation is not None and confirmation.get('decision') is None:
        remaining = parse_operational_utc(confirmation['deadlineAt'], field='deadlineAt') - now
        if remaining > timedelta():
            prompt = {'id': confirmation['id'], 'remainingMs': min(20000, max(1, int(remaining.total_seconds() * 1000)))}
    return {'runId': run, 'incidentId': reserved_incident(run), 'emergencyReason': 'AWAITING_SENSOR_EVENT',
            'assignedHospital': None, 'acknowledgedAt': None, 'preparingAt': None, 'dispatchedAt': None,
            'responseHistory': [], 'locationStatus': 'pending', 'dispatchStatus': 'waiting_for_sensor',
            'monitoringStatus': monitoring['status'], 'monitoringLocationSource': None,
            'monitoringSessionExpired': expired and confirmation is None,
            **({'fallConfirmation': prompt} if prompt is not None else {}),
            'monitoringLocationStatus': monitoring.get('healthStatus', 'unavailable') if
                monitoring.get('healthCheckedAt', '') > format_alert_created_at(now - HEALTH_WINDOW) else 'unavailable'}


def usb_renewal(storage, data, old_binding, *, uid, link, now, source=USB_SOURCE):
    run = data['runId']
    path = sensor_path(source, run)
    pending = storage.get(path)
    if (old_binding is None or old_binding.data != {'schemaVersion': 1, 'ownerUid': uid,
            'runId': run, 'linkId': link, 'active': True}
            or pending is None or pending.data.get('ownerUid') != uid or pending.data.get('linkId') != link):
        raise HospitalDemoRefused('session_changed_reload', 409)
    monitoring = pending.data.get('monitoring', {})
    expired = 'readyAt' in monitoring and parse_operational_utc(monitoring['readyAt'], field='readyAt') <= now - MONITORING_WINDOW
    state = pending.data.get('state')
    if (state == 'publishing'
            or (state == 'streaming' and pending.data.get('fallConfirmation') is not None)
            or not (data['status'] == 'failed' or expired)):
        raise HospitalDemoRefused('current_session_not_finished', 409)
    return [WriteOp(path, {**pending.data, 'state': 'cancelled'}, expected_version=pending.version)]
