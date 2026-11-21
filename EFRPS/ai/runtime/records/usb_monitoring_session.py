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


def pending_monitoring_expired(monitoring, now, source):
    return (not (source == BLE_SOURCE and monitoring.get('continuous') is True)
            and 'readyAt' in monitoring
            and parse_operational_utc(monitoring['readyAt'], field='readyAt') <= now - MONITORING_WINDOW)


def pending_usb_view(storage, *, uid, run, link, action, location, now, source=USB_SOURCE,
                     confirmation_id=None, decision=None, stop_job=None, continuous_ble=False):
    path = sensor_path(source, run)
    observed = storage.get(path)
    data = {} if observed is None else observed.data
    state = data.get('state')
    stopped = source == BLE_SOURCE and state == 'stopped'
    if (data.get('ownerUid') != uid or data.get('runId') != run or data.get('linkId') != link
            or (state != 'streaming' and not stopped)):
        raise HospitalDemoRefused('usb_session_unavailable', 409)
    monitoring = dict(data['monitoring'])
    confirmation = data.get('fallConfirmation')
    if stopped and action not in ('session', 'view', 'monitoring_stop'):
        raise HospitalDemoRefused('monitoring_already_stopped', 409)
    if action not in ('session', 'view', 'monitoring_ready', 'monitoring_health', 'respond_to_fall', 'monitoring_stop'):
        raise HospitalDemoRefused('usb_event_not_detected', 409)
    if action == 'monitoring_stop' and not stopped:
        if (source != BLE_SOURCE or stop_job is None
                or (confirmation or {}).get('decision') in ('CALL_FOR_HELP', 'NO_RESPONSE')):
            raise HospitalDemoRefused('monitoring_stop_unavailable', 409)
        job_path, job = stop_job
        monitoring.update(status='stopped', stoppedAt=format_alert_created_at(now))
        confirmation = None
        storage.commit([
            WriteOp(path, {**data, 'state': 'stopped', 'monitoring': monitoring, 'fallConfirmation': None},
                    expected_version=observed.version),
            WriteOp(job_path, {**job.data, 'status': 'stopped', 'workerCheckedAt': None},
                    expected_version=job.version),
        ])
        stopped = True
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
            if continuous_ble and source == BLE_SOURCE:
                monitoring['continuous'] = True
        monitoring.update(healthStatus='available' if submitted['status'] == 'captured' else submitted['status'],
                          healthCheckedAt=format_alert_created_at(now))
        storage.commit([WriteOp(path, {**data, 'monitoring': monitoring}, expected_version=observed.version)])
    expired = not stopped and pending_monitoring_expired(monitoring, now, source)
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
            **({'continuousBleAvailable': True} if source == BLE_SOURCE else {}),
            **({'fallConfirmation': prompt} if prompt is not None else {}),
            'monitoringLocationStatus': monitoring.get('healthStatus', 'unavailable') if not stopped and
                monitoring.get('healthCheckedAt', '') > format_alert_created_at(now - HEALTH_WINDOW) else 'unavailable'}


def usb_renewal(storage, data, old_binding, *, uid, link, now, source=USB_SOURCE):
    run = data['runId']
    path = sensor_path(source, run)
    pending = storage.get(path)
    if (old_binding is None or old_binding.data != {'schemaVersion': 1, 'ownerUid': uid,
            'runId': run, 'linkId': link, 'active': True}
            or pending is None or pending.data.get('ownerUid') != uid or pending.data.get('linkId') != link):
        raise HospitalDemoRefused('session_changed_reload', 409)
    state = pending.data.get('state')
    if source == BLE_SOURCE and data['status'] == state == 'stopped':
        # Keep the terminal state; guard it through the new preparation transaction.
        return [WriteOp(path, {'state': state}, expected_version=pending.version, merge_fields=('state',))]
    expired = pending_monitoring_expired(pending.data.get('monitoring', {}), now, source)
    if (state == 'publishing'
            or (state == 'streaming' and pending.data.get('fallConfirmation') is not None)
            or not (data['status'] == 'failed' or expired)):
        raise HospitalDemoRefused('current_session_not_finished', 409)
    return [WriteOp(path, {**pending.data, 'state': 'cancelled'}, expected_version=pending.version)]
