"""Durable local-demo preparation requests; no fall trigger or provider send."""

import re
import uuid
from datetime import timedelta

from .authenticated_hospital_access import _GuardedStorage
from .caretaker_emergency_alert_push import parse_operational_utc
from .caretaker_emergency_alerts import format_alert_created_at
from .hospital_demo_directory import HospitalDemoRefused
from .hospital_demo_workflow import monitoring_window_expired
from .storage import PreconditionFailed, WriteOp
from .usb_monitoring_session import BLE_SOURCE, SENSOR_SOURCES

WORKER_WINDOW = timedelta(seconds=15)


def preparation_path(uid):
    return f'patientSessionPreparations/{uid}'


def valid_job(uid, job):
    data = job.data
    if (data.get('ownerUid') != uid or data.get('schemaVersion') != 1
            or not isinstance(data.get('runId'), str) or re.fullmatch(r'[a-f0-9]{32}', data['runId']) is None
            or data.get('status') not in ('queued', 'preparing', 'ready', 'failed', 'stopped')):
        raise HospitalDemoRefused('preparation_conflict', 409)
    return data


def worker_is_ready(storage, uid, run, link, now):
    stored = storage.get(preparation_path(uid))
    if stored is None:
        return False
    job = valid_job(uid, stored)
    if (job['runId'] != run or job.get('linkId') != link or job['status'] != 'ready'
            or job.get('delivery') not in ('fake', 'live')):
        return False
    try:
        checked = parse_operational_utc(job.get('workerCheckedAt'), field='workerCheckedAt')
        return now - WORKER_WINDOW < checked <= now
    except (ValueError, TypeError):
        return False


def _unanswered_routing_finished(state):
    """A captured-location demo exhausted its offers; no Hospital response is active."""
    dispatch = state.get('dispatch', {})
    if (state.get('assignedHospital') is not None
            or any(state.get(key) is not None for key in ('acknowledgedAt', 'preparingAt', 'dispatchedAt'))
            or state.get('patientLocation', {}).get('status') != 'captured'
            or not isinstance(dispatch.get('candidates'), list)
            or dispatch.get('deadline') is not None):
        return False
    excluded = [*dispatch.get('noResponse', []), *dispatch.get('skipped', []), *dispatch.get('unableToRespond', [])]
    return all(candidate in excluded for candidate in dispatch['candidates'])


def _unlocated_routing_finished(state):
    """No route was possible; caller must also require the armed window expired."""
    return (state.get('patientLocation', {}).get('status') in ('unavailable', 'permission_denied')
            and state.get('monitoring', {}).get('locationSource') in ('timeout', 'locked_phone', 'foreground_phone')
            and state.get('dispatch') in (None, {})
            and all(state.get(key) is None for key in
                    ('assignedHospital', 'acknowledgedAt', 'preparingAt', 'dispatchedAt')))


class PatientSessionPreparation:
    def __init__(self, storage, *, clock):
        self.storage, self.clock = storage, clock

    def execute(self, uid, caretaker, link, guards, *, create=False, previous_run=None):
        path = preparation_path(uid)
        guarded = _GuardedStorage(self.storage, guards)
        for _ in range(3):
            previous = self.storage.get(path)
            data = None if previous is None else valid_job(uid, previous)
            renewal = []
            failed_sensor = (data is not None and data['status'] == 'failed'
                    and data.get('eventSource') in SENSOR_SOURCES
                    and data.get('delivery') == 'fake')
            # An explicit Prepare tap can recover a failed sensor run. The
            # pending and published paths below enforce their own end conditions.
            stopped_ble = (data is not None and data['status'] == 'stopped'
                           and data.get('eventSource') == BLE_SOURCE and data.get('delivery') == 'fake')
            if previous_run is None and create and (failed_sensor or stopped_ble):
                previous_run = data['runId']
            if previous_run is not None:
                usb_pending = (data is not None and data.get('eventSource') in SENSOR_SOURCES
                               and self.storage.get(f'hospitalDemoRuns/{previous_run}') is None)
                allowed = ('ready', 'failed') if usb_pending or failed_sensor else ('ready',)
                if usb_pending and stopped_ble:
                    allowed += ('stopped',)
                if data is not None and (data['runId'] != previous_run or data['status'] not in allowed or data.get('linkId') != link):
                    raise HospitalDemoRefused('session_changed_reload', 409)
                old_binding = self.storage.get(f'patientMonitoringBindings/{uid}')
                if old_binding is None or old_binding.data != {
                        'schemaVersion': 1, 'ownerUid': uid, 'runId': previous_run, 'linkId': link, 'active': True}:
                    raise HospitalDemoRefused('session_changed_reload', 409)
                old_path = f'hospitalDemoRuns/{previous_run}'
                old = self.storage.get(old_path)
                if usb_pending:
                    from .usb_monitoring_session import usb_renewal
                    renewal = usb_renewal(self.storage, data, old_binding, uid=uid, link=link, now=self.clock(),
                                          source=data['eventSource'])
                else:
                    if old is None or old.data.get('patientAccountUid') != uid or old.data.get('sourceLinkId') != link:
                        raise HospitalDemoRefused('access_denied', 403)
                    monitoring = old.data.get('monitoring', {})
                    expired = (monitoring.get('status') in ('ready', 'triggered')
                               and monitoring_window_expired(monitoring, self.clock()))
                    if failed_sensor and not (expired and _unlocated_routing_finished(old.data)):
                        raise HospitalDemoRefused('current_session_not_finished', 409)
                    ended = expired and (monitoring['status'] == 'ready' or
                        _unanswered_routing_finished(old.data) or _unlocated_routing_finished(old.data))
                    if not ended and old.data.get('dispatchedAt') is None:
                        raise HospitalDemoRefused('current_session_not_finished', 409)
                    renewal = [WriteOp(old_path, {'monitoring': monitoring, 'dispatchedAt': old.data.get('dispatchedAt')},
                                       expected_version=old.version, merge_fields=('monitoring', 'dispatchedAt'))]
            if previous_run is not None or data is None or data.get('linkId') != link or data.get('caretakerUid') != caretaker:
                if not create:
                    raise HospitalDemoRefused('preparation_required', 409)
                binding = self.storage.get(f'patientMonitoringBindings/{uid}')
                data = {'schemaVersion': 1, 'ownerUid': uid, 'caretakerUid': caretaker, 'linkId': link,
                        'runId': uuid.uuid4().hex, 'status': 'queued', 'workerId': None,
                        'workerCheckedAt': None, 'createdAt': format_alert_created_at(self.clock()),
                        'bindingSnapshot': None if binding is None else binding.data}
                try:
                    guarded.commit([WriteOp(
                        path, data, require_absent=previous is None,
                        expected_version=None if previous is None else previous.version), *renewal])
                except (PreconditionFailed, HospitalDemoRefused):
                    # Same-value authority guard writes from a competing tap can change versions.
                    # Reuse only unchanged authority contents; never retry across a changed approval.
                    refreshed = {key: self.storage.get(key) for key in guarded.guards}
                    if any(refreshed[key] is None or refreshed[key].data != old.data
                           for key, old in guarded.guards.items()):
                        raise HospitalDemoRefused('access_denied', 403) from None
                    guarded = _GuardedStorage(self.storage, refreshed)
                    continue
                previous = self.storage.get(path)
            _GuardedStorage(self.storage, {**guarded.guards, path: previous}).check()
            return {'patientId': uid, 'caretakerUid': caretaker, 'linkId': link, 'runId': data['runId'],
                    'preparationStatus': data['status'], 'deliveryMode': data.get('delivery'),
                    'workerReady': worker_is_ready(self.storage, uid, data['runId'], link, self.clock())}
        raise HospitalDemoRefused('preparation_changed_reload', 409)
