"""Durable assignment and response for a single synthetic demo emergency."""

from __future__ import annotations

import math
import re
from collections.abc import Callable
from datetime import datetime, timedelta

from .caretaker_emergency_alerts import format_alert_created_at
from .caretaker_emergency_alert_push import parse_operational_utc
from .completed_emergency import read_completed_emergency
from .fall_response import require_safe_document_id
from .hospital_demo_directory import HospitalDemoDirectory, HospitalDemoRefused, valid_coordinates
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .validation import require_safe_patient_id

ADMIN = 'admin'
PATIENT = 'patient'
HOSPITALS = ('city', 'riverside')
RESPONSE_WINDOW = timedelta(seconds=60)
MONITORING_WINDOW = timedelta(minutes=3)
LOCKED_LOCATION_WINDOW = timedelta(seconds=45)
HEALTH_WINDOW = timedelta(seconds=30)
# Approved, active fictional registrations for the local demo.
_HOSPITAL_LOCATIONS = {
    'riverside': (33.740, 73.080),
    'city': (33.710, 73.055),
}


def monitoring_window_expired(monitoring, now):
    if monitoring.get('continuous') is True:
        return (monitoring.get('status') == 'triggered'
                and monitoring['deadline'] <= format_alert_created_at(now))
    return ('readyAt' in monitoring
            and monitoring['readyAt'] <= format_alert_created_at(now - MONITORING_WINDOW))


def closest_demo_hospitals(
    latitude: float, longitude: float, hospitals: dict | None = None,
) -> tuple[str, ...]:
    hospitals = _HOSPITAL_LOCATIONS if hospitals is None else hospitals
    patient_lat, patient_lon = map(math.radians, (latitude, longitude))

    def distance_key(hospital: str) -> tuple[float, str]:
        lat, lon = map(math.radians, hospitals[hospital])
        distance = (
            math.sin((lat - patient_lat) / 2) ** 2
            + math.cos(lat) * math.cos(patient_lat) * math.sin((lon - patient_lon) / 2) ** 2
        )
        return distance, hospital

    return tuple(sorted(hospitals, key=distance_key))


def _location_submission(location: dict | None) -> dict:
    if not isinstance(location, dict):
        raise HospitalDemoRefused('invalid_location')
    status = location.get('status')
    if status in ('permission_denied', 'unavailable') and set(location) == {'status'}:
        return location
    limits = {'latitude': (-90, 90), 'longitude': (-180, 180), 'accuracyM': (0, 100000)}
    if status != 'captured' or set(location) != {'status', *limits}:
        raise HospitalDemoRefused('invalid_location')
    for field, (minimum, maximum) in limits.items():
        value = location[field]
        if type(value) not in (int, float) or not minimum <= value <= maximum:
            raise HospitalDemoRefused('invalid_location')
    return location


def demo_patient_id(run_id: str, *, shared_emergency: bool = False) -> str:
    if not isinstance(run_id, str) or re.fullmatch(r'[0-9a-f]{32}', run_id) is None:
        raise HospitalDemoRefused('invalid_run')
    prefix = 'emu_emergency' if shared_emergency else 'emu_hospital'
    return f'{prefix}_{run_id}'


def stored_run_workflow(storage, run_id, *, clock):
    """Resolve only a validated, server-stored demo namespace or account owner."""
    demo_patient_id(run_id)
    stored = storage.get(f'hospitalDemoRuns/{run_id}')
    data = {} if stored is None else stored.data
    patient = data.get('patientId')
    if data.get('runId') != run_id:
        raise HospitalDemoRefused('access_denied', 403)
    if patient in (f'emu_emergency_{run_id}', f'emu_hospital_{run_id}'):
        return HospitalDemoWorkflow(storage, run_id, clock=clock,
                                    shared_emergency=patient == f'emu_emergency_{run_id}')
    if data.get('patientAccountUid') != patient or not isinstance(patient, str):
        raise HospitalDemoRefused('access_denied', 403)
    return HospitalDemoWorkflow(storage, run_id, clock=clock, patient_id=patient)


class HospitalDemoWorkflow:
    """Operator-selectable fictional actors. The caller supplies no record path."""

    def __init__(
        self, storage: RecordStorage, run_id: str, *, clock: Callable[[], datetime],
        shared_emergency: bool = False,
        patient_id: str | None = None,
    ):
        synthetic = demo_patient_id(run_id, shared_emergency=shared_emergency)
        self.patient_id = synthetic if patient_id is None else require_safe_patient_id(patient_id)
        self.account_patient = patient_id is not None
        self.run_id = run_id
        self.path = f'hospitalDemoRuns/{run_id}'
        self.storage = storage
        self.clock = clock
        self.directory = HospitalDemoDirectory(storage)

    def create(
        self, fall_document_id: str, *, candidates: tuple[str, ...] | None = None,
        patient_location: bool = False, registered_hospitals: bool = False,
        locked_monitoring: bool = False,
    ) -> None:
        read_completed_emergency(
            self.storage, patient_id=self.patient_id, fall_document_id=fall_document_id,
        )
        state = {
            'schemaVersion': 1,
            'runId': self.run_id,
            'patientId': self.patient_id,
            'fallDocumentId': fall_document_id,
            'assignedHospital': None,
            'acknowledgedAt': None,
            'preparingAt': None,
            'dispatchedAt': None,
            'responseHistory': [],
            **({'patientAccountUid': self.patient_id} if self.account_patient else {}),
        }
        if candidates is not None:
            state['dispatch'] = {
                'candidates': list(candidates),
                'noResponse': [],
                'deadline': None,
            }
        if patient_location or locked_monitoring:
            state['patientLocation'] = {'status': 'pending'}
        if registered_hospitals:
            state['registeredHospitals'] = True
        if locked_monitoring:
            state['monitoring'] = {'status': 'waiting'}
        self.storage.commit([WriteOp(self.path, state, require_absent=True)])

    def trigger_monitoring_fall(self, *, confirmed_detection_at=None) -> str:
        for _ in range(5):
            stored = self.storage.get(self.path)
            current = stored.data if stored is not None else {}
            monitoring = current.get('monitoring', {})
            if monitoring.get('status') == 'triggered':
                return current['fallDocumentId']
            now = self.clock()
            if monitoring.get('status') != 'ready':
                raise HospitalDemoRefused('monitoring_not_ready', 409)
            ready_at = parse_operational_utc(monitoring['readyAt'], field='readyAt')
            detection = now if confirmed_detection_at is None else confirmed_detection_at
            continuous_sensor = confirmed_detection_at is not None and monitoring.get('continuous') is True
            if (not ready_at <= detection <= now
                    or (not continuous_sensor and detection >= ready_at + MONITORING_WINDOW)):
                raise HospitalDemoRefused('monitoring_not_ready', 409)
            updated = {**current, 'monitoring': {
                **monitoring, 'status': 'triggered',
                'deadline': format_alert_created_at(now + LOCKED_LOCATION_WINDOW),
                **({'confirmedSensorFall': True} if confirmed_detection_at is not None else {}),
            }}
            try:
                self.storage.commit([WriteOp(self.path, updated, expected_version=stored.version)])
            except PreconditionFailed:
                continue
            return current['fallDocumentId']
        raise HospitalDemoRefused('write_conflict', 409)

    @staticmethod
    def _advance(current: dict, now: datetime, eligible: dict | None = None) -> dict:
        dispatch = current.get('dispatch')
        if dispatch is None or current['acknowledgedAt'] is not None or current.get('dispatchedAt') is not None:
            return current
        assigned, deadline = current['assignedHospital'], dispatch['deadline']
        if assigned is not None and (eligible is None or assigned in eligible) and (
            deadline is None or format_alert_created_at(now) < deadline
        ):
            return current
        expired = dispatch['noResponse']
        skipped = dispatch.get('skipped', [])
        unable = dispatch.get('unableToRespond', [])
        if assigned is not None and deadline is not None and format_alert_created_at(now) >= deadline:
            expired = [*expired, assigned]
        elif assigned is not None:
            skipped = [*skipped, assigned]
        remaining = []
        for candidate in dispatch['candidates']:
            if candidate in expired or candidate in skipped or candidate in unable:
                continue
            if eligible is not None and candidate not in eligible:
                skipped = [*skipped, candidate]
            else:
                remaining.append(candidate)
        if not remaining and assigned is None:
            return current
        return {
            **current,
            'assignedHospital': remaining[0] if remaining else None,
            'dispatch': {
                **dispatch,
                'noResponse': expired,
                **({'skipped': skipped} if eligible is not None else {}),
                'deadline': format_alert_created_at(now + RESPONSE_WINDOW) if remaining else None,
            },
        }

    def registration_action(self, *, actor, action, run_id, hospital=None, details=None, value=None):
        if run_id != self.run_id:
            raise HospitalDemoRefused('run_changed', 409)
        run = self.storage.get(self.path)
        if run is None or not run.data.get('registeredHospitals'):
            raise HospitalDemoRefused('directory_unavailable', 409)
        if action == 'register' and actor == 'registration':
            self.directory.submit(hospital, details)
            return {'registrationId': hospital}
        if actor != ADMIN:
            raise HospitalDemoRefused('access_denied', 403)
        if action != 'registrations':
            self.directory.update(hospital, action, value)
        return {'registrations': self.directory.registrations()}

    def _save(self, stored, updated, registrations):
        ops = [WriteOp(self.path, updated, expected_version=stored.version)]
        assigned = updated['assignedHospital']
        if registrations is not None and assigned is not None and assigned != stored.data['assignedHospital']:
            # Make the offer conditional on the registration version used to select it.
            ops.append(self.directory.eligibility_guard(assigned, registrations[assigned]))
        self.storage.commit(ops)

    @staticmethod
    def _record_response(current: dict, updated: dict, actor: str, status: str, now: datetime):
        history = list(current.get('responseHistory', []))
        # Preserve exact stored timestamps from older runs when a new response is recorded.
        for field, prior_status in (
            ('acknowledgedAt', 'acknowledged'), ('preparingAt', 'preparing_response'),
            ('dispatchedAt', 'ambulance_dispatched'),
        ):
            if current.get(field) is not None:
                previous = {'hospitalId': current['assignedHospital'], 'status': prior_status,
                            'recordedAt': current[field]}
                if previous not in history:
                    history.append(previous)
        entry = {'hospitalId': actor, 'status': status, 'recordedAt': format_alert_created_at(now)}
        if entry not in history:
            history.append(entry)
        updated['responseHistory'] = history
        return entry

    def execute(
        self, *, actor: str, action: str, run_id: str | None = None,
        hospital: str | None = None, location: dict | None = None,
    ) -> dict:
        if action == 'assign':
            raise HospitalDemoRefused('manual_assignment_removed', 403)
        location_actions = ('location', 'monitoring_location', 'monitoring_location_foreground',
                            'monitoring_ready', 'monitoring_health')
        response_actions = ('acknowledge', 'prepare', 'unable_to_respond', 'ambulance_dispatched')
        if action not in ('view', *response_actions, *location_actions):
            raise HospitalDemoRefused('invalid_request')
        if action != 'view' and run_id != self.run_id:
            raise HospitalDemoRefused('run_changed', 409)
        if action in response_actions and actor in (ADMIN, PATIENT):
            raise HospitalDemoRefused('access_denied', 403)
        if action in location_actions and actor != PATIENT:
            raise HospitalDemoRefused('access_denied', 403)

        submitted = _location_submission(location) if action in location_actions else None
        for _ in range(5):
            stored = self.storage.get(self.path)
            if stored is None:
                raise HospitalDemoRefused('run_not_found', 404)
            current = stored.data
            if current.get('patientId') != self.patient_id or current.get('runId') != self.run_id:
                raise HospitalDemoRefused('invalid_run_state', 409)
            registrations = self.directory.records() if current.get('registeredHospitals') else None
            approved = {
                hospital_id: record.data for hospital_id, record in (registrations or {}).items()
                if record.data.get('status') == 'approved'
            }
            eligible = {
                hospital_id: (item.get('latitude'), item.get('longitude'))
                for hospital_id, item in approved.items()
                if item.get('active') is True and valid_coordinates(item.get('latitude'), item.get('longitude'))
            } if registrations is not None else None
            now = self.clock()
            advanced = self._advance(current, now, eligible)
            assigned = current['assignedHospital']
            patient_location = current.get('patientLocation')
            monitoring = current.get('monitoring')
            if monitoring is not None and monitoring['status'] == 'triggered' and (
                patient_location['status'] == 'pending'
                and format_alert_created_at(now) >= monitoring['deadline']
            ):
                advanced = {
                    **advanced, 'patientLocation': {'status': 'unavailable'},
                    'monitoring': {**monitoring, 'locationSource': 'timeout'},
                }
            if actor == PATIENT and patient_location is None:
                raise HospitalDemoRefused('access_denied', 403)
            if advanced == current and actor not in (ADMIN, PATIENT) and actor != assigned:
                raise HospitalDemoRefused('access_denied', 403)
            fall_id = require_safe_document_id(current['fallDocumentId'], field='fallDocumentId')
            emergency = read_completed_emergency(
                self.storage, patient_id=self.patient_id, fall_document_id=fall_id,
            )
            if advanced != current:
                try:
                    self._save(stored, advanced, registrations)
                except PreconditionFailed:
                    pass
                continue

            updated = dict(current)
            recorded_response = None
            if current.get('dispatchedAt') is not None and (
                action == 'unable_to_respond' or action == 'prepare' and current['preparingAt'] is None
            ):
                raise HospitalDemoRefused('already_dispatched', 409)
            if action == 'monitoring_ready':
                if monitoring is None or monitoring['status'] == 'triggered':
                    raise HospitalDemoRefused('monitoring_already_triggered', 409)
                if submitted['status'] != 'captured':
                    raise HospitalDemoRefused('location_required', 409)
                # A readiness retry must not extend the bounded session.
                ready_at = monitoring.get('readyAt', format_alert_created_at(now))
                updated['monitoring'] = {
                    **monitoring, 'status': 'ready', 'readyAt': ready_at,
                    'healthStatus': 'available', 'healthCheckedAt': format_alert_created_at(now),
                }
            elif action == 'monitoring_health':
                if monitoring is None:
                    raise HospitalDemoRefused('wrong_location_flow', 409)
                updated['monitoring'] = {
                    **monitoring,
                    'healthStatus': 'available' if submitted['status'] == 'captured' else submitted['status'],
                    'healthCheckedAt': format_alert_created_at(now),
                }
            elif submitted is not None:
                foreground = action == 'monitoring_location_foreground'
                if (monitoring is not None) != (action != 'location'):
                    raise HospitalDemoRefused('wrong_location_flow', 409)
                confirmed = monitoring is not None and monitoring.get('confirmedSensorFall') is True
                if foreground and not confirmed:
                    raise HospitalDemoRefused('wrong_location_flow', 409)
                if monitoring is not None and (
                    monitoring['status'] != 'triggered'
                    or (format_alert_created_at(now) >= monitoring['deadline'] if confirmed else
                        format_alert_created_at(now - MONITORING_WINDOW) >= monitoring['readyAt'])
                ):
                    raise HospitalDemoRefused('monitoring_location_not_expected', 409)
                if patient_location['status'] != 'captured' and assigned is None:
                    updated['patientLocation'] = submitted
                    if monitoring is not None:
                        updated['monitoring'] = {**monitoring,
                            'locationSource': 'foreground_phone' if foreground else 'locked_phone'}
                    if submitted['status'] == 'captured':
                        updated['locationReceivedAt'] = format_alert_created_at(now)
                        candidates = closest_demo_hospitals(
                            submitted['latitude'], submitted['longitude'], eligible,
                        )
                        updated['dispatch'] = {
                            'candidates': list(candidates), 'noResponse': [], 'deadline': None,
                        }
                        updated = self._advance(updated, now, eligible)
                elif patient_location != submitted:
                    raise HospitalDemoRefused('location_already_resolved', 409)
            elif action == 'acknowledge' and current['acknowledgedAt'] is None:
                updated['acknowledgedAt'] = format_alert_created_at(now)
                self._record_response(current, updated, actor, 'acknowledged', now)
            elif action == 'prepare':
                if current['acknowledgedAt'] is None:
                    raise HospitalDemoRefused('acknowledgement_required', 409)
                if current['preparingAt'] is None:
                    updated['preparingAt'] = format_alert_created_at(now)
                    self._record_response(current, updated, actor, 'preparing_response', now)
            elif action == 'ambulance_dispatched':
                if current['acknowledgedAt'] is None:
                    raise HospitalDemoRefused('acknowledgement_required', 409)
                if current.get('dispatchedAt') is None:
                    updated['dispatchedAt'] = format_alert_created_at(now)
                    self._record_response(current, updated, actor, 'ambulance_dispatched', now)
            elif action == 'unable_to_respond':
                dispatch = current.get('dispatch')
                if dispatch is None:
                    raise HospitalDemoRefused('automatic_routing_required', 409)
                recorded_response = self._record_response(current, updated, actor, 'unable_to_respond', now)
                updated.update(assignedHospital=None, acknowledgedAt=None, preparingAt=None, dispatchedAt=None)
                updated['dispatch'] = {
                    **dispatch, 'deadline': None,
                    'unableToRespond': [*dispatch.get('unableToRespond', []), actor],
                }
                updated = self._advance(updated, now, eligible)

            if updated != current:
                try:
                    self._save(stored, updated, registrations)
                except PreconditionFailed:
                    continue
            result = {
                'runId': self.run_id,
                'incidentId': fall_id,
                'emergencyReason': emergency.reason,
                'assignedHospital': updated['assignedHospital'],
                'acknowledgedAt': updated['acknowledgedAt'],
                'preparingAt': updated['preparingAt'],
                'dispatchedAt': updated.get('dispatchedAt'),
                'responseHistory': updated.get('responseHistory', []),
            }
            if recorded_response is not None:
                # The declining hospital loses access to the new offer and location.
                result['recordedResponse'] = recorded_response
            if dispatch := updated.get('dispatch'):
                deadline = dispatch['deadline']
                if updated.get('dispatchedAt') is not None:
                    status, deadline = 'ambulance_dispatched', None
                elif updated['acknowledgedAt'] is not None:
                    status, deadline = 'acknowledged', None
                elif deadline is not None:
                    status = 'awaiting_response'
                else:
                    status = 'no_hospital_accepted'
                result['dispatchStatus'] = status
                result['responseDeadline'] = deadline
                if actor == ADMIN:
                    result['noResponseHospitals'] = dispatch['noResponse']
            if saved_location := updated.get('patientLocation'):
                result['locationStatus'] = saved_location['status']
                if saved_location['status'] != 'captured':
                    result['dispatchStatus'] = 'waiting_for_location'
                elif actor == PATIENT or actor == updated['assignedHospital']:
                    result['patientLocation'] = saved_location
                    result['locationReceivedAt'] = updated.get('locationReceivedAt')
            if saved_monitoring := updated.get('monitoring'):
                result['monitoringStatus'] = saved_monitoring['status']
                result['monitoringLocationSource'] = saved_monitoring.get('locationSource')
                checked_at = saved_monitoring.get('healthCheckedAt', '')
                result['monitoringLocationStatus'] = (
                    saved_monitoring.get('healthStatus', 'unavailable')
                    if checked_at > format_alert_created_at(now - HEALTH_WINDOW)
                    else 'unavailable'
                )
                result['monitoringSessionExpired'] = (
                    monitoring_window_expired(saved_monitoring, now)
                    and not (saved_monitoring.get('confirmedSensorFall') is True
                             and saved_location and saved_location['status'] == 'pending'
                             and format_alert_created_at(now) < saved_monitoring['deadline'])
                )
                if actor == PATIENT and saved_monitoring.get('confirmedSensorFall') is True:
                    result['confirmedSensorFall'] = True
            if registrations is not None:
                result['hospitalOptions'] = [
                    {'id': hospital_id, 'name': item['name'], 'eligible': hospital_id in eligible}
                    for hospital_id, item in approved.items()
                ]
            return result
        raise HospitalDemoRefused('write_conflict', 409)
