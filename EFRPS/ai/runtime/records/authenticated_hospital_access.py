"""Verified-UID Hospital/Admin access to local demo data; no client actor grants.

Account roles and hospital bindings are operator emulator fixtures, not live
Firestore role verification. The selected verifier supplies identity only.
"""

from .errors import PublicationValidationError
from .hospital_demo_directory import HospitalDemoDirectory, HospitalDemoRefused
from .hospital_demo_workflow import HospitalDemoWorkflow, stored_run_workflow
from .production_auth_verifier import ProductionAuthRejected, PRODUCTION_AUTH_PROJECT_ID
from .storage import PreconditionFailed, WriteOp
from .validation import require_safe_patient_id

_FIELDS = {
    'session': {'action'}, 'view': {'action'},
    'cases': {'action'}, 'view_case': {'action', 'runId'},
    **{action: {'action', 'runId'} for action in
       ('acknowledge', 'prepare', 'unable_to_respond', 'ambulance_dispatched', 'registrations')},
    'register': {'action', 'runId', 'hospital', 'details'},
    **{action: {'action', 'runId', 'hospital', 'value'} for action in ('review', 'availability')},
}
_DIRECTORY = ('registrations', 'register', 'review', 'availability')


class _GuardedStorage:
    """Role/binding versions join every mutation's atomic storage preconditions."""
    def __init__(self, storage, guards):
        self.storage, self.guards = storage, dict(guards)

    def get(self, path):
        return self.storage.get(path)

    def list_documents(self, path):
        return self.storage.list_documents(path)

    def check(self):
        for path, observed in self.guards.items():
            live = self.storage.get(path)
            if live is None or live.version != observed.version:
                raise HospitalDemoRefused('access_denied', 403)

    def commit(self, ops):
        self.check()
        if any(op.path in self.guards for op in ops):
            raise HospitalDemoRefused('access_denied', 403)
        guards = []
        for path, observed in self.guards.items():
            if path.startswith('users/'):
                fields = ('role', 'status')
            elif path.startswith('patientLinkState/'):
                fields = ('patientId', 'phase', 'activeLinkId', 'activeCaretakerId')
            elif path.startswith('relationships/'):
                fields = ('linkId', 'patientId', 'caretakerId', 'status')
            elif path.startswith('linkRequests/'):
                fields = ('requestId', 'patientId', 'caretakerId', 'status')
            elif path.startswith('caretakerDirectory/'):
                fields = ('caretakerId', 'displayName', 'nameKey', 'email', 'emailSource', 'status')
            else:
                fields = tuple(observed.data)
            guards.append(WriteOp(path, {field: observed.data[field] for field in fields},
                                  expected_version=observed.version, merge_fields=fields))
        try:
            self.storage.commit([*ops, *guards])
        except PreconditionFailed:
            self.check()  # Revoked authority is a denial, not a retry with new privileges.
            raise
        for path, observed in list(self.guards.items()):
            live = self.storage.get(path)
            if live is None or live.data != observed.data:
                raise HospitalDemoRefused('access_denied', 403)
            self.guards[path] = live  # Same contents; our guard write changed the version.


class AuthenticatedHospitalAccess:
    def __init__(self, storage, verifier, run_id, *, clock, shared_emergency=False):
        self.storage, self.verifier = storage, verifier
        self.run, self.clock, self.shared = run_id, clock, shared_emergency
        # Validate the operator-selected namespace without reading/mutating data.
        if run_id is not None:
            HospitalDemoWorkflow(storage, run_id, clock=clock, shared_emergency=shared_emergency)

    def _workflow(self, storage, run_id):
        if self.run is not None:
            if run_id != self.run:
                raise HospitalDemoRefused('run_changed', 409)
            return HospitalDemoWorkflow(storage, run_id, clock=self.clock, shared_emergency=self.shared)
        return stored_run_workflow(storage, run_id, clock=self.clock)

    def _cases(self, guarded, role, hospital):
        cases, observed = [], {}
        for run_id, _ in self.storage.hospital_run_candidates(hospital):
            try:
                workflow = self._workflow(guarded, run_id)
                result = workflow.execute(actor='admin' if role == 'admin' else hospital, action='view')
                current = self.storage.get(workflow.path)
                if (current is None or result.get('monitoringStatus') in ('waiting', 'ready')
                        or role == 'hospital' and result.get('assignedHospital') != hospital
                        or current.data.get('assignedHospital') != result.get('assignedHospital')
                        or current.data.get('fallDocumentId') != result.get('incidentId')):
                    continue
                cases.append({key: result.get(key) for key in (
                    'runId', 'incidentId', 'assignedHospital', 'acknowledgedAt', 'preparingAt', 'dispatchedAt')})
                observed[workflow.path] = current.version
            except (HospitalDemoRefused, PublicationValidationError, KeyError, TypeError, ValueError):
                continue  # Invalid, expired offer or unassigned candidates never grant access.
        guarded.check()
        for path, version in observed.items():
            live = self.storage.get(path)
            if live is None or live.version != version:
                raise HospitalDemoRefused('cases_changed', 409)
        return {'cases': cases, 'limit': 20}

    def handle(self, id_token, body):
        try:
            uid = require_safe_patient_id(self.verifier.verify(id_token).uid)
            if not isinstance(body, dict) or not isinstance(body.get('action'), str):
                raise HospitalDemoRefused('invalid_request')
            action = body['action']
            fields = _FIELDS.get(action)
            if self.run is None and action in _DIRECTORY:
                fields = fields - {'runId'}
            if fields is None or set(body) != fields:
                raise HospitalDemoRefused('invalid_request')
            if self.run is not None and action not in ('view', 'session', 'cases') and body['runId'] != self.run:
                raise HospitalDemoRefused('run_changed', 409)
            profile_path = f'users/{uid}'
            profile = self.storage.get(profile_path)
            if (profile is None or profile.data.get('role') not in ('admin', 'hospital')
                    or profile.data.get('status') != 'active'):
                raise HospitalDemoRefused('access_denied', 403)
            role = profile.data['role']
            guards = {profile_path: profile}
            hospital, name = None, None
            if role == 'hospital':
                binding_path = f'hospitalAccountBindings/{uid}'
                binding = self.storage.get(binding_path)
                if (binding is None or set(binding.data) != {'schemaVersion', 'ownerUid', 'hospitalId', 'active'}
                        or type(binding.data['schemaVersion']) is not int or binding.data['schemaVersion'] != 1
                        or binding.data['ownerUid'] != uid or binding.data['active'] is not True):
                    raise HospitalDemoRefused('access_denied', 403)
                hospital = binding.data['hospitalId']
                try:
                    registration_path = HospitalDemoDirectory._path(hospital)
                except HospitalDemoRefused:
                    raise HospitalDemoRefused('access_denied', 403) from None
                registration = self.storage.get(registration_path)
                if (registration is None or registration.data.get('status') != 'approved'
                        or registration.data.get('active') is not True):
                    raise HospitalDemoRefused('access_denied', 403)
                name = registration.data.get('name')
                if not isinstance(name, str) or not 0 < len(name.strip()) <= 100:
                    raise HospitalDemoRefused('access_denied', 403)
                guards[binding_path] = binding
            guarded = _GuardedStorage(self.storage, guards)
            if action == 'session':
                result = {'hospitalName': name}
                if self.run is None:
                    result['caseDiscovery'] = True
            elif action == 'cases' and self.run is None:
                result = self._cases(guarded, role, hospital)
            elif action in _DIRECTORY:
                if role != 'admin':
                    raise HospitalDemoRefused('access_denied', 403)
                # Registration creates a pending record; only Admin can review/activate it.
                if self.run is None:
                    directory = HospitalDemoDirectory(guarded)
                    if action == 'register':
                        directory.submit(body['hospital'], body['details'])
                        result = {'registrationId': body['hospital']}
                    else:
                        if action != 'registrations':
                            directory.update(body['hospital'], action, body['value'])
                        result = {'registrations': directory.registrations()}
                else:
                    result = self._workflow(guarded, self.run).registration_action(
                        actor='registration' if action == 'register' else 'admin', action=action,
                        run_id=body['runId'], hospital=body.get('hospital'),
                        details=body.get('details'), value=body.get('value'),
                    )
            else:
                if role == 'admin' and action not in ('view', 'view_case'):
                    raise HospitalDemoRefused('access_denied', 403)
                workflow = self._workflow(guarded, body.get('runId', self.run))
                result = workflow.execute(actor='admin' if role == 'admin' else hospital,
                                          action='view' if action == 'view_case' else action,
                                          run_id=body.get('runId'))
                if role == 'hospital':
                    if result.get('recordedResponse') is not None:
                        # The declining account gets only its own response receipt.
                        result = {key: result[key] for key in ('runId', 'incidentId', 'emergencyReason', 'recordedResponse')}
                        result.update(assignedHospital=None, acknowledgedAt=None, preparingAt=None,
                                      dispatchedAt=None, responseHistory=[])
                    elif result.get('assignedHospital') != hospital:
                        raise HospitalDemoRefused('access_denied', 403)
                    else:
                        result['hospitalOptions'] = [item for item in result.get('hospitalOptions', [])
                                                     if item['id'] == hospital]
            guarded.check()
            return 200, {'schemaVersion': 1, 'projectId': PRODUCTION_AUTH_PROJECT_ID, 'ownerUid': uid,
                         'role': role, 'hospitalId': hospital, 'result': result}
        except ProductionAuthRejected:
            return 401, {'error': 'unauthenticated'}
        except HospitalDemoRefused as exc:
            return exc.status, {'error': str(exc)}
        except (PublicationValidationError, KeyError, TypeError, ValueError):
            return 403, {'error': 'access_denied'}
