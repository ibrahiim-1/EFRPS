"""Real verified patient UID; local emulator role, exact link and run authority.

No HTTP role/link creation, arbitrary patient selector or fall-trigger endpoint.
"""

from types import SimpleNamespace
import re

from .authenticated_hospital_access import _GuardedStorage
from .caretaker_emergency_alert_push import locked_relationship_still_authorizes
from .errors import PublicationValidationError
from .hospital_demo_directory import HospitalDemoRefused
from .hospital_demo_workflow import stored_run_workflow
from .production_auth_verifier import ProductionAuthRejected, PRODUCTION_AUTH_PROJECT_ID
from .validation import require_safe_patient_id
from .patient_emergency_history import PatientEmergencyHistory
from .patient_family_contact import PatientFamilyContact
from .patient_sensor_risk import read_patient_sensor_risk
from .patient_session_preparation import PatientSessionPreparation, worker_is_ready
from .storage import PreconditionFailed


def _reply(uid, result):
    return 200, {'schemaVersion': 1, 'projectId': PRODUCTION_AUTH_PROJECT_ID, 'ownerUid': uid,
                 'role': 'patient', 'hospitalId': None, 'result': result}


def patient_link(storage, uid):
    uid = require_safe_patient_id(uid)
    state = storage.get(f'patientLinkState/{uid}')
    if state is None or state.data.get('phase') not in ('linked', 'pending_unlink'):
        raise HospitalDemoRefused('caretaker_link_required', 403)
    link, caretaker = state.data.get('activeLinkId'), state.data.get('activeCaretakerId')
    if not locked_relationship_still_authorizes(storage, patient_id=uid, caretaker_id=caretaker, link_id=link):
        raise HospitalDemoRefused('caretaker_link_required', 403)
    guards = {}
    for path in (f'users/{uid}', f'users/{caretaker}', f'patientLinkState/{uid}', f'relationships/{link}'):
        observed = storage.get(path)
        if observed is None:
            raise HospitalDemoRefused('access_denied', 403)
        guards[path] = observed
    relationship = guards[f'relationships/{link}'].data
    source = relationship.get('sourceLinkRequestId')
    # New app-managed links require the exact addressed caretaker's durable approval.
    # Existing operator/demo relationships retain their explicitly documented boundary.
    if link.startswith('rel_applink_') or isinstance(source, str) and source.startswith('applink_'):
        if source != link.removeprefix('rel_'):
            raise HospitalDemoRefused('caretaker_approval_required', 403)
        request_path = f'linkRequests/{source}'
        approved = storage.get(request_path)
        if (approved is None or approved.data.get('requestId') != source
                or approved.data.get('patientId') != uid or approved.data.get('caretakerId') != caretaker
                or approved.data.get('status') != 'accepted'):
            raise HospitalDemoRefused('caretaker_approval_required', 403)
        guards[request_path] = approved
    # The observations themselves must describe the exact relationship just checked.
    observed_storage = SimpleNamespace(get=guards.get)
    if not locked_relationship_still_authorizes(observed_storage, patient_id=uid, caretaker_id=caretaker, link_id=link):
        raise HospitalDemoRefused('access_denied', 403)
    return caretaker, link, guards


class AuthenticatedPatientMonitoring:
    def __init__(self, storage, verifier, *, clock):
        self.storage, self.verifier, self.clock = storage, verifier, clock

    def handle(self, id_token, body):
        try:
            uid = require_safe_patient_id(self.verifier.verify(id_token).uid)
            if not isinstance(body, dict):
                raise HospitalDemoRefused('invalid_request')
            action = body.get('action')
            fields = {'session': {'action'}, 'prepare_session': {'action'}, 'preparation_status': {'action'},
                      'prepare_next_session': {'action', 'runId'},
                      'view': {'action', 'runId'},
                      'monitoring_stop': {'action', 'runId'},
                      'respond_to_fall': {'action', 'runId', 'confirmationId', 'decision'},
                      'recent': {'action'}, 'read_history': {'action', 'fallDocumentId'},
                      'family_contact': {'action'}, 'sensor_risk': {'action'}, 'activity_risk': {'action'},
                      'save_family_contact': {'action', 'email', 'enabled', 'revision'}, **{
                action: {'action', 'runId', 'location'} for action in
                ('location', 'monitoring_ready', 'monitoring_health', 'monitoring_location', 'monitoring_location_foreground')
            }}
            continuous_ble = (action == 'monitoring_ready' and body.get('continuousBle') is True)
            request_fields = set(body) - ({'continuousBle'} if continuous_ble else set())
            if not isinstance(action, str) or request_fields != fields.get(action):
                raise HospitalDemoRefused('invalid_request')
            if action in ('family_contact', 'save_family_contact'):
                contact = PatientFamilyContact(self.storage)
                result = contact.read(uid) if action == 'family_contact' else contact.save(
                    uid, email=body['email'], enabled=body['enabled'], revision=body['revision'])
                return _reply(uid, result)
            if action in ('recent', 'read_history'):
                history = PatientEmergencyHistory(self.storage)
                result = history.recent(uid) if action == 'recent' else history.read(uid, body['fallDocumentId'])
                return _reply(uid, result)
            if action in ('sensor_risk', 'activity_risk'):
                return _reply(uid, read_patient_sensor_risk(self.storage, uid, now=self.clock(), activity=action == 'activity_risk'))
            caretaker, link, guards = patient_link(self.storage, uid)
            if action in ('prepare_session', 'preparation_status', 'prepare_next_session'):
                if action == 'prepare_next_session' and (
                        not isinstance(body['runId'], str) or re.fullmatch(r'[a-f0-9]{32}', body['runId']) is None):
                    raise HospitalDemoRefused('invalid_request', 400)
                return _reply(uid, PatientSessionPreparation(self.storage, clock=self.clock).execute(
                    uid, caretaker, link, guards, create=action != 'preparation_status',
                    previous_run=body['runId'] if action == 'prepare_next_session' else None))
            path = f'patientMonitoringBindings/{uid}'
            binding = self.storage.get(path)
            if (binding is None or set(binding.data) != {'schemaVersion', 'ownerUid', 'runId', 'linkId', 'active'}
                    or type(binding.data['schemaVersion']) is not int or binding.data['schemaVersion'] != 1
                    or binding.data['ownerUid'] != uid or binding.data['active'] is not True
                    or binding.data['linkId'] != link):
                raise HospitalDemoRefused('monitoring_run_required', 403)
            run = binding.data['runId']
            if action != 'session' and body['runId'] != run:
                raise HospitalDemoRefused('run_changed', 409)
            guards[path] = binding
            guarded = _GuardedStorage(self.storage, guards)
            # Physical-source modes reserve monitoring without inventing a fall.
            from .usb_monitoring_session import BLE_SOURCE, SENSOR_SOURCES, pending_usb_view, sensor_path
            job_path = f'patientSessionPreparations/{uid}'
            job = self.storage.get(job_path)
            stop = action == 'monitoring_stop'
            if (stop or continuous_ble) and (job is None or job.data.get('eventSource') != BLE_SOURCE
                                             or self.storage.get(f'hospitalDemoRuns/{run}') is not None):
                raise HospitalDemoRefused('ble_monitoring_control_unavailable', 409)
            if job is not None and job.data.get('eventSource') in SENSOR_SOURCES:
                # Publication spans several durable writes. A partially-created
                # case is not yet a readable incident, nor a loss of authority.
                sensor = self.storage.get(sensor_path(job.data['eventSource'], run))
                if sensor is not None and sensor.data.get('state') == 'publishing':
                    if (job.data.get('ownerUid') != uid or job.data.get('runId') != run or job.data.get('linkId') != link
                            or job.data.get('caretakerUid') != caretaker or job.data.get('delivery') != 'fake'
                            or sensor.data.get('ownerUid') != uid or sensor.data.get('runId') != run
                            or sensor.data.get('linkId') != link
                            or not worker_is_ready(self.storage, uid, run, link, self.clock())):
                        raise HospitalDemoRefused('session_worker_unavailable', 409)
                    guarded.check()
                    raise HospitalDemoRefused('sensor_publication_pending', 503)
            if job is not None and job.data.get('eventSource') in SENSOR_SOURCES and self.storage.get(f'hospitalDemoRuns/{run}') is None:
                expected_job = {'ownerUid': uid, 'runId': run, 'linkId': link, 'caretakerUid': caretaker,
                                'delivery': 'fake', 'eventSource': job.data['eventSource']}
                if any(job.data.get(key) != value for key, value in expected_job.items()):
                    raise HospitalDemoRefused('access_denied', 403)
                stopped = job.data['eventSource'] == BLE_SOURCE and job.data.get('status') == 'stopped'
                if not (stop or stopped or worker_is_ready(self.storage, uid, run, link, self.clock())):
                    raise HospitalDemoRefused('session_worker_unavailable', 409)
                # Readiness heartbeats legitimately change the job version. The
                # exact account/link/binding guards stay atomic; recheck job
                # identity/readiness after the operation instead of denying a
                # valid request whenever only workerCheckedAt changed.
                for attempt in range(2):
                    guarded = _GuardedStorage(self.storage, guards)
                    try:
                        if stop:
                            job = self.storage.get(job_path)
                            if (job is None or any(job.data.get(key) != value for key, value in expected_job.items())
                                    or job.data.get('status') not in ('preparing', 'ready', 'stopped')):
                                raise HospitalDemoRefused('monitoring_stop_unavailable', 409)
                        incident = pending_usb_view(guarded, uid=uid, run=run, link=link,
                            action=action, location=body.get('location'), now=self.clock(), source=job.data['eventSource'],
                            confirmation_id=body.get('confirmationId'), decision=body.get('decision'),
                            stop_job=(job_path, job) if stop else None, continuous_ble=continuous_ble)
                        if action != 'respond_to_fall':
                            guarded.check()
                        break
                    except (PreconditionFailed, HospitalDemoRefused):
                        # Worker heartbeats also CAS-write unchanged authority
                        # records. Refresh ONLY identical contents; never retry
                        # across an account/link/binding/approval change.
                        refreshed = {key: self.storage.get(key) for key in guards}
                        if attempt or any(refreshed[key] is None or refreshed[key].data != old.data
                                          for key, old in guards.items()):
                            raise
                        guards = refreshed
                latest = self.storage.get(job_path)
                expected_status = 'stopped' if stop or stopped else job.data.get('status')
                if (latest is None or any(latest.data.get(key) != value for key, value in expected_job.items())
                        or latest.data.get('status') != expected_status
                        or (expected_status != 'stopped' and not worker_is_ready(self.storage, uid, run, link, self.clock()))):
                    raise HospitalDemoRefused('session_worker_unavailable', 409)
                if action != 'session':
                    return _reply(uid, incident)
                name = guards[f'users/{caretaker}'].data.get('displayName', caretaker)
                return _reply(uid, {'patientId': uid, 'caretakerUid': caretaker, 'linkId': link,
                    'caretakerName': name if isinstance(name, str) and 0 < len(name) <= 100 else caretaker,
                    'runId': run, 'incident': incident, 'workerDelivery': 'fake', 'eventSource': job.data['eventSource']})
            if stop or continuous_ble:
                raise HospitalDemoRefused('ble_monitoring_control_unavailable', 409)
            if action == 'respond_to_fall':
                raise HospitalDemoRefused('fall_confirmation_closed', 409)
            workflow = stored_run_workflow(guarded, run, clock=self.clock)
            current = guarded.get(workflow.path)
            if (current is None or workflow.patient_id != uid or current.data.get('patientAccountUid') != uid
                    or current.data.get('sourceLinkId') != link):
                raise HospitalDemoRefused('access_denied', 403)
            if current.data.get('appPrepared') is True and not worker_is_ready(self.storage, uid, run, link, self.clock()):
                raise HospitalDemoRefused('session_worker_unavailable', 409)
            incident = workflow.execute(actor='patient', action='view' if action == 'session' else action,
                                        run_id=run, location=body.get('location'))
            guarded.check()
            result = incident
            if action == 'session':
                name = guards[f'users/{caretaker}'].data.get('displayName', caretaker)
                result = {'patientId': uid, 'caretakerUid': caretaker, 'linkId': link,
                          'caretakerName': name if isinstance(name, str) and 0 < len(name) <= 100 else caretaker,
                          'runId': run, 'incident': incident}
                if current.data.get('appPrepared') is True:
                    job = self.storage.get(f'patientSessionPreparations/{uid}').data
                    result['workerDelivery'] = job['delivery']
                    if job.get('eventSource') in ('recorded_sisfall', *SENSOR_SOURCES):
                        result['eventSource'] = job['eventSource']
            return _reply(uid, result)
        except ProductionAuthRejected:
            return 401, {'error': 'unauthenticated'}
        except HospitalDemoRefused as exc:
            return exc.status, {'error': str(exc)}
        except PreconditionFailed:
            return 409, {'error': 'preparation_changed_reload'}
        except (PublicationValidationError, KeyError, TypeError, ValueError):
            return 403, {'error': 'access_denied'}
