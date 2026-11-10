"""Read-only, bounded hospital response projection for an authorized demo incident.

The caller must authorize the caretaker/alert/fall first. Never invokes the
hospital workflow, advances an offer, scans runs or returns location/contact data.
"""

import re

from .caretaker_emergency_alert_push import parse_operational_utc
from .errors import PublicationValidationError

_PATIENT = re.compile(r'emu_emergency_([a-f0-9]{32})')
_HOSPITAL = re.compile(r'(city|riverside|hreg-[a-z0-9-]{1,80})')
_LEGACY_NAMES = {'city': 'City Demo Hospital', 'riverside': 'Riverside Care Hospital'}
_STATUSES = ('acknowledged', 'preparing_response', 'unable_to_respond', 'ambulance_dispatched')


def _hospital_id(value):
    if not isinstance(value, str) or _HOSPITAL.fullmatch(value) is None:
        raise PublicationValidationError('Invalid hospital response identity.')
    return value


def _timestamp(value):
    if not isinstance(value, str):
        raise PublicationValidationError('Invalid hospital response time.')
    parse_operational_utc(value, field='hospitalResponseAt')
    return value


def read_caretaker_hospital_response(storage, *, patient_id, fall_document_id):
    """Return (whitelisted payload or None, path/version observations).

    Only the fixed shared-demo patient namespace identifies a run. Missing
    information is not a claim that a hospital was assigned or accepted.
    """
    match = _PATIENT.fullmatch(patient_id)
    mapping_observations = []
    if match is not None:
        run_id = match.group(1)
    else:
        from .validation import require_safe_patient_id
        from .fall_response import require_safe_document_id
        require_safe_patient_id(patient_id)
        require_safe_document_id(fall_document_id, field='fallDocumentId')
        mapping_path = f'patients/{patient_id}/hospitalIncidentRuns/{fall_document_id}'
        mapping = storage.get(mapping_path)
        mapping_observations.append((mapping_path, None if mapping is None else mapping.version))
        if mapping is None:
            return None, mapping_observations
        if (set(mapping.data) != {'patientId', 'fallDocumentId', 'runId'}
                or mapping.data['patientId'] != patient_id or mapping.data['fallDocumentId'] != fall_document_id
                or not isinstance(mapping.data['runId'], str)
                or re.fullmatch(r'[a-f0-9]{32}', mapping.data['runId']) is None):
            raise PublicationValidationError('Invalid account incident mapping.')
        run_id = mapping.data['runId']
    path = f'hospitalDemoRuns/{run_id}'
    stored = storage.get(path)
    observations = [*mapping_observations, (path, None if stored is None else stored.version)]
    if stored is None:
        return None, observations
    data = stored.data
    if (type(data.get('schemaVersion')) is not int or data['schemaVersion'] != 1
            or data.get('runId') != run_id or data.get('patientId') != patient_id
            or data.get('fallDocumentId') != fall_document_id):
        raise PublicationValidationError('Hospital response does not match incident.')

    names = {}

    def identity(hospital_id):
        hospital_id = _hospital_id(hospital_id)
        if hospital_id not in names:
            if hospital_id in _LEGACY_NAMES and not data.get('registeredHospitals'):
                names[hospital_id] = _LEGACY_NAMES[hospital_id]
            else:
                if not hospital_id.startswith('hreg-'):
                    raise PublicationValidationError('Invalid registered hospital identity.')
                registration_path = f'hospitalDemoRegistrations/{hospital_id}'
                registration = storage.get(registration_path)
                observations.append((registration_path, None if registration is None else registration.version))
                name = None if registration is None else registration.data.get('name')
                names[hospital_id] = name.strip() if isinstance(name, str) and 0 < len(name.strip()) <= 100 else hospital_id
        return {'id': hospital_id, 'name': names[hospital_id]}

    assigned_id = data.get('assignedHospital')
    assigned = identity(assigned_id) if assigned_id is not None else None
    dispatch = data.get('dispatch')
    if dispatch is not None:
        if not isinstance(dispatch, dict) or not isinstance(dispatch.get('candidates'), list):
            raise PublicationValidationError('Invalid hospital offer state.')
        if assigned_id is not None and assigned_id not in dispatch['candidates']:
            raise PublicationValidationError('Hospital is not an incident candidate.')

    acknowledged = data.get('acknowledgedAt')
    preparing = data.get('preparingAt')
    dispatched = data.get('dispatchedAt')
    for stamp in (acknowledged, preparing, dispatched):
        if stamp is not None:
            _timestamp(stamp)
    if ((preparing is not None or dispatched is not None) and acknowledged is None
            or assigned is None and any(stamp is not None for stamp in (acknowledged, preparing, dispatched))):
        raise PublicationValidationError('Inconsistent hospital response state.')
    current_status, current_stamp = (
        ('ambulance_dispatched', dispatched) if dispatched is not None else
        ('preparing_response', preparing) if preparing is not None else
        ('acknowledged', acknowledged)
    )
    history = data.get('responseHistory', [])
    if not isinstance(history, list):
        raise PublicationValidationError('Invalid hospital response history.')
    latest = None
    if history:
        entry = history[-1]
        if not isinstance(entry, dict) or entry.get('status') not in _STATUSES:
            raise PublicationValidationError('Invalid hospital response.')
        hospital = identity(entry.get('hospitalId'))
        stamp = _timestamp(entry.get('recordedAt'))
        if dispatch is None or hospital['id'] not in dispatch['candidates']:
            raise PublicationValidationError('Response is not for an incident candidate.')
        if current_stamp is not None:
            if (hospital['id'], entry['status'], stamp) != (assigned_id, current_status, current_stamp):
                raise PublicationValidationError('Hospital response state changed.')
        elif (entry['status'] != 'unable_to_respond' or hospital['id'] == assigned_id
              or hospital['id'] not in dispatch.get('unableToRespond', [])):
            raise PublicationValidationError('Invalid declined hospital response.')
        latest = {'hospitalId': hospital['id'], 'hospitalName': hospital['name'],
                  'status': entry['status'], 'recordedAt': stamp}
    elif current_stamp is not None:
        # Older stored runs can have valid response timestamps without history.
        latest = {'hospitalId': assigned_id, 'hospitalName': assigned['name'],
                  'status': current_status, 'recordedAt': current_stamp}

    location = data.get('patientLocation')
    if location is not None and (not isinstance(location, dict) or location.get('status') not in
                                 ('pending', 'captured', 'unavailable', 'permission_denied')):
        raise PublicationValidationError('Invalid incident location state.')
    if assigned is not None:
        if location is not None and location['status'] != 'captured':
            raise PublicationValidationError('Hospital offer has no incident location.')
        routing = 'ambulance_dispatched' if dispatched is not None else (
            'acknowledged' if acknowledged is not None else 'awaiting_response')
    elif location is not None and location['status'] != 'captured':
        routing = 'waiting_for_location'
    else:
        routing = 'no_hospital_accepted' if dispatch is not None else 'unassigned'
    return {
        'patientId': patient_id, 'incidentId': fall_document_id,
        'assignedHospital': assigned, 'routingStatus': routing,
        'latestResponse': latest, 'dispatchedAt': dispatched,
    }, observations
