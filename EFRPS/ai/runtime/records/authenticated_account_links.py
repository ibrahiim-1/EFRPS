"""Bearer-owner request/accept linking in the local presentation emulator."""

import re
import uuid

from .authenticated_hospital_access import _GuardedStorage
from .authenticated_patient_monitoring import patient_link
from .hospital_demo_directory import HospitalDemoRefused
from .fall_response import require_safe_document_id
from .production_auth_verifier import ProductionAuthRejected, PRODUCTION_AUTH_PROJECT_ID
from .storage import PreconditionFailed, WriteOp
from .validation import require_safe_patient_id
from .patient_sensor_risk import read_patient_sensor_risk
from .linked_patient_history import LinkedPatientHistory
from .caretaker_search_directory import CaretakerSearchDirectory, directory_row


def _request_id(value):
    if not isinstance(value, str) or re.fullmatch(r'applink_[a-f0-9]{32}', value) is None:
        raise HospitalDemoRefused('invalid_request', 400)
    return value


def _unlink_id(value):
    if not isinstance(value, str) or re.fullmatch(r'appunlink_[a-f0-9]{32}', value) is None:
        raise HospitalDemoRefused('invalid_request', 400)
    return value


class AuthenticatedAccountLinks:
    def __init__(self, storage, verifier, *, clock):
        self.storage, self.verifier, self.clock = storage, verifier, clock

    def _profile(self, uid, role=None):
        uid = require_safe_patient_id(uid)
        doc = self.storage.get(f'users/{uid}')
        if (doc is None or doc.data.get('status') != 'active'
                or doc.data.get('role') not in ('patient', 'caretaker')
                or role is not None and doc.data['role'] != role):
            raise HospitalDemoRefused('access_denied', 403)
        return doc

    @staticmethod
    def _name(doc, uid):
        value = doc.data.get('displayName')
        return value.strip() if isinstance(value, str) and 0 < len(value.strip()) <= 100 else uid

    def _state(self, patient):
        doc = self.storage.get(f'patientLinkState/{patient}')
        if doc is not None and (doc.data.get('patientId') != patient
                                or doc.data.get('phase') not in ('free', 'pending_link', 'linked', 'pending_unlink')):
            raise HospitalDemoRefused('link_state_unavailable', 403)
        return doc

    def _request(self, request_id):
        request_id = _request_id(request_id)
        doc = self.storage.get(f'linkRequests/{request_id}')
        if (doc is None or doc.data.get('requestId') != request_id
                or doc.data.get('status') not in ('pending', 'accepted', 'rejected')):
            raise HospitalDemoRefused('request_unavailable', 403)
        patient = require_safe_patient_id(doc.data.get('patientId'))
        caretaker = require_safe_patient_id(doc.data.get('caretakerId'))
        if patient == caretaker:
            raise HospitalDemoRefused('access_denied', 403)
        return doc

    def _stable(self, observations):
        for path, old in observations.items():
            live = self.storage.get(path)
            if (None if live is None else live.version) != (None if old is None else old.version):
                raise HospitalDemoRefused('links_changed_reload', 409)

    def _pending(self, patient, request_id):
        state = self._state(patient)
        if (state is None or state.data.get('phase') != 'pending_link'
                or state.data.get('pendingLinkRequestId') != request_id
                or any(state.data.get(key) is not None for key in
                       ('activeLinkId', 'activeCaretakerId', 'pendingUnlinkRequestId'))):
            raise HospitalDemoRefused('request_changed_reload', 409)
        return state

    def _linked_patients(self, uid, observed):
        candidates = self.storage.active_caretaker_relationships(uid)
        if len(candidates) > 20:
            raise HospitalDemoRefused('linked_patients_unavailable', 403)
        rows, seen = [], set()
        for key, candidate in candidates:
            try:
                data = candidate.data
                if data.get('linkId') != key or data.get('caretakerId') != uid or data.get('status') != 'active':
                    continue
                patient = require_safe_patient_id(data.get('patientId'))
                caretaker, link, guards = patient_link(self.storage, patient)
                if caretaker != uid or link != key or guards[f'relationships/{link}'].version != candidate.version:
                    continue
                if patient in seen:
                    raise HospitalDemoRefused('linked_patients_changed_reload', 409)
                seen.add(patient)
                observed.update(guards)
                rows.append({'patientUid': patient, 'patientName': self._name(guards[f'users/{patient}'], patient),
                             'caretakerUid': uid, 'linkId': link,
                             'phase': guards[f'patientLinkState/{patient}'].data['phase']})
            except (HospitalDemoRefused, ValueError, TypeError, KeyError):
                continue
        return rows

    def _overview(self, uid, profile):
        observed = {f'users/{uid}': profile}
        state_result, rows, unlinks, linked = None, [], [], []
        if profile.data['role'] == 'patient':
            state = self._state(uid)
            observed[f'patientLinkState/{uid}'] = state
            phase = 'free' if state is None else state.data['phase']
            caretaker = request_id = link = name = None
            if phase == 'pending_link':
                request_id = state.data.get('pendingLinkRequestId')
                request = self._request(request_id)
                self._pending(uid, request_id)
                if request.data['patientId'] != uid or request.data['status'] != 'pending':
                    raise HospitalDemoRefused('access_denied', 403)
                caretaker = request.data['caretakerId']
                observed[f'linkRequests/{request_id}'] = request
            elif phase in ('linked', 'pending_unlink'):
                caretaker, link, guards = patient_link(self.storage, uid)
                observed.update(guards)
                if phase == 'pending_unlink':
                    request_id = state.data.get('pendingUnlinkRequestId')
                    request = self._unlink(request_id)
                    unlink_guards = self._pending_unlink(request_id, request)
                    observed.update(unlink_guards)
                    observed[f'unlinkRequests/{request_id}'] = request
            elif state is not None and any(state.data.get(key) is not None for key in
                    ('activeLinkId', 'activeCaretakerId', 'pendingLinkRequestId', 'pendingUnlinkRequestId')):
                raise HospitalDemoRefused('link_state_unavailable', 403)
            if caretaker is not None:
                target = self._profile(caretaker, 'caretaker')
                observed[f'users/{caretaker}'] = target
                name = self._name(target, caretaker)
            state_result = {'phase': phase, 'caretakerUid': caretaker, 'caretakerName': name,
                            'requestId': request_id, 'linkId': link}
        else:
            linked = self._linked_patients(uid, observed)
            candidates = self.storage.pending_caretaker_link_requests(uid)
            if len(candidates) > 20:
                raise HospitalDemoRefused('requests_unavailable', 403)
            for key, candidate in candidates:
                try:
                    request = self._request(key)
                    data = request.data
                    if request.version != candidate.version or data['caretakerId'] != uid or data['status'] != 'pending':
                        continue
                    patient = data['patientId']
                    owner = self._profile(patient, 'patient')
                    state = self._pending(patient, key)
                    observed.update({f'linkRequests/{key}': request, f'users/{patient}': owner,
                                     f'patientLinkState/{patient}': state})
                    rows.append({'requestId': key, 'patientUid': patient, 'patientName': self._name(owner, patient),
                                 'caretakerUid': uid, 'caretakerName': self._name(profile, uid)})
                except (HospitalDemoRefused, ValueError, TypeError, KeyError):
                    continue
            candidates = self.storage.pending_caretaker_unlink_requests(uid)
            if len(candidates) > 20:
                raise HospitalDemoRefused('requests_unavailable', 403)
            for key, candidate in candidates:
                try:
                    request = self._unlink(key)
                    data = request.data
                    if request.version != candidate.version or data['caretakerId'] != uid or data['status'] != 'pending':
                        continue
                    guards = self._pending_unlink(key, request)
                    owner = guards[f'users/{data["patientId"]}']
                    observed.update(guards)
                    observed[f'unlinkRequests/{key}'] = request
                    unlinks.append({'requestId': key, 'linkId': data['linkId'], 'patientUid': data['patientId'],
                                    'patientName': self._name(owner, data['patientId']),
                                    'caretakerUid': uid, 'caretakerName': self._name(profile, uid)})
                except (HospitalDemoRefused, ValueError, TypeError, KeyError):
                    continue
        self._stable(observed)
        return {'patientState': state_result, 'requests': rows, 'unlinkRequests': unlinks, 'linkedPatients': linked}

    def _unlink(self, request_id):
        request_id = _unlink_id(request_id)
        doc = self.storage.get(f'unlinkRequests/{request_id}')
        if (doc is None or doc.data.get('requestId') != request_id
                or doc.data.get('status') not in ('pending', 'approved', 'rejected')):
            raise HospitalDemoRefused('unlink_unavailable', 403)
        require_safe_patient_id(doc.data.get('patientId'))
        require_safe_patient_id(doc.data.get('caretakerId'))
        require_safe_document_id(doc.data.get('linkId'), field='linkId')
        return doc

    def _pending_unlink(self, request_id, request):
        data = request.data
        patient, caretaker, link = data['patientId'], data['caretakerId'], data['linkId']
        active_caretaker, active_link, guards = patient_link(self.storage, patient)
        state = guards[f'patientLinkState/{patient}'].data
        if (data['status'] != 'pending' or (caretaker, link) != (active_caretaker, active_link)
                or state.get('phase') != 'pending_unlink' or state.get('pendingUnlinkRequestId') != request_id
                or state.get('pendingLinkRequestId') is not None):
            raise HospitalDemoRefused('unlink_changed_reload', 409)
        return guards

    def _request_unlink(self, uid, expected_link):
        caretaker, link, guards = patient_link(self.storage, uid)
        require_safe_document_id(expected_link, field='linkId')
        if link != expected_link:
            raise HospitalDemoRefused('relationship_changed_reload', 409)
        state_path = f'patientLinkState/{uid}'
        state = guards[state_path]
        if state.data['phase'] == 'pending_unlink':
            key = state.data.get('pendingUnlinkRequestId')
            request = self._unlink(key)
            current = self._pending_unlink(key, request)
            self._stable({**current, f'unlinkRequests/{key}': request})
            return
        if state.data.get('pendingLinkRequestId') is not None or state.data.get('pendingUnlinkRequestId') is not None:
            raise HospitalDemoRefused('unlink_changed_reload', 409)
        key, stamp = 'appunlink_' + uuid.uuid4().hex, self.clock()
        request = {'requestId': key, 'linkId': link, 'patientId': uid, 'caretakerId': caretaker, 'status': 'pending',
                   'patientDisplayName': self._name(guards[f'users/{uid}'], uid),
                   'caretakerDisplayName': self._name(guards[f'users/{caretaker}'], caretaker),
                   'createdAt': stamp, 'resolvedAt': None}
        data = {'patientId': uid, 'phase': 'pending_unlink', 'activeLinkId': link, 'activeCaretakerId': caretaker,
                'pendingLinkRequestId': None, 'pendingUnlinkRequestId': key, 'updatedAt': stamp}
        authority = {path: doc for path, doc in guards.items() if path != state_path}
        _GuardedStorage(self.storage, authority).commit([
            WriteOp(f'unlinkRequests/{key}', request, require_absent=True), self._state_write(uid, state, data)])

    def _decide_unlink(self, uid, key, approved):
        request = self._unlink(key)
        data = request.data
        if data['caretakerId'] != uid:
            raise HospitalDemoRefused('access_denied', 403)
        patient, link = data['patientId'], data['linkId']
        self._profile(patient, 'patient')
        decision = 'approved' if approved else 'rejected'
        if data['status'] != 'pending':
            if data['status'] != decision:
                raise HospitalDemoRefused('decision_conflict', 409)
            if approved:
                old = self.storage.get(f'relationships/{link}')
                if (old is None or old.data.get('status') != 'ended' or old.data.get('patientId') != patient
                        or old.data.get('caretakerId') != uid or old.data.get('linkId') != link):
                    raise HospitalDemoRefused('relationship_changed', 409)
            return  # Never clear a later link or its binding on replay.
        guards = self._pending_unlink(key, request)
        state_path, relationship_path = f'patientLinkState/{patient}', f'relationships/{link}'
        stamp = self.clock()
        state_data = {'patientId': patient, 'phase': 'free' if approved else 'linked',
                      'activeLinkId': None if approved else link, 'activeCaretakerId': None if approved else uid,
                      'pendingLinkRequestId': None, 'pendingUnlinkRequestId': None, 'updatedAt': stamp}
        ops = [WriteOp(f'unlinkRequests/{key}', {'status': decision, 'resolvedAt': stamp},
                       expected_version=request.version, merge_fields=('status', 'resolvedAt')),
               self._state_write(patient, guards[state_path], state_data)]
        if approved:
            ops.append(WriteOp(relationship_path, {'status': 'ended', 'endedAt': stamp},
                               expected_version=guards[relationship_path].version, merge_fields=('status', 'endedAt')))
            binding_path = f'patientMonitoringBindings/{patient}'
            binding = self.storage.get(binding_path)
            if binding is not None and binding.data.get('ownerUid') == patient and binding.data.get('linkId') == link:
                ops.append(WriteOp(binding_path, {'active': False}, expected_version=binding.version, merge_fields=('active',)))
        mutated = {op.path for op in ops}
        authority = {path: doc for path, doc in guards.items() if path not in mutated}
        _GuardedStorage(self.storage, authority).commit(ops)

    def _send(self, uid, caretaker, profile, directory_revision=None):
        caretaker = require_safe_patient_id(caretaker)
        target = self._profile(caretaker, 'caretaker')
        if uid == caretaker:
            raise HospitalDemoRefused('access_denied', 403)
        directory = None
        if directory_revision is not None:
            if not isinstance(directory_revision, str) or not 0 < len(directory_revision) <= 256:
                raise HospitalDemoRefused('invalid_request', 400)
            directory = self.storage.get(f'caretakerDirectory/{caretaker}')
            if directory is None or directory.version != directory_revision:
                raise HospitalDemoRefused('directory_changed_reload', 409)
            selected = directory_row(caretaker, directory)
        state = self._state(uid)
        if state is not None and state.data['phase'] != 'free':
            if state.data['phase'] == 'pending_link':
                pending = self._request(state.data.get('pendingLinkRequestId'))
                if pending.data['caretakerId'] == caretaker and pending.data['patientId'] == uid:
                    return  # Reload resolves a lost response; do not create a second request.
            raise HospitalDemoRefused('patient_pending_or_linked', 409)
        if state is not None and any(state.data.get(key) is not None for key in
                ('activeLinkId', 'activeCaretakerId', 'pendingLinkRequestId', 'pendingUnlinkRequestId')):
            raise HospitalDemoRefused('link_state_unavailable', 403)
        request_id = 'applink_' + uuid.uuid4().hex
        stamp = self.clock()
        request = {'requestId': request_id, 'patientId': uid, 'caretakerId': caretaker, 'status': 'pending',
                   'patientDisplayName': self._name(profile, uid),
                   'caretakerDisplayName': self._name(target, caretaker) if directory is None else selected['displayName'],
                   'createdAt': stamp, 'resolvedAt': None}
        state_data = {'patientId': uid, 'phase': 'pending_link', 'pendingLinkRequestId': request_id,
                      'activeLinkId': None, 'activeCaretakerId': None, 'pendingUnlinkRequestId': None, 'updatedAt': stamp}
        guards = {f'users/{uid}': profile, f'users/{caretaker}': target}
        if directory is not None:
            guards[f'caretakerDirectory/{caretaker}'] = directory
        guarded = _GuardedStorage(self.storage, guards)
        guarded.commit([WriteOp(f'linkRequests/{request_id}', request, require_absent=True),
                        self._state_write(uid, state, state_data)])

    @staticmethod
    def _state_write(patient, previous, data):
        return WriteOp(f'patientLinkState/{patient}', data, require_absent=previous is None,
                       expected_version=None if previous is None else previous.version,
                       merge_fields=None if previous is None else tuple(data))

    def _decide(self, uid, request_id, accepted, profile):
        request = self._request(request_id)
        data = request.data
        if data['caretakerId'] != uid:
            raise HospitalDemoRefused('access_denied', 403)
        patient = data['patientId']
        owner = self._profile(patient, 'patient')
        decision = 'accepted' if accepted else 'rejected'
        if data['status'] != 'pending':
            if data['status'] != decision:
                raise HospitalDemoRefused('decision_conflict', 409)
            if accepted:
                caretaker, link, _ = patient_link(self.storage, patient)
                if caretaker != uid or link != 'rel_' + request_id:
                    raise HospitalDemoRefused('relationship_changed', 409)
            return
        state = self._pending(patient, request_id)
        stamp = self.clock()
        link = 'rel_' + request_id
        state_data = {'patientId': patient, 'phase': 'linked' if accepted else 'free',
                      'pendingLinkRequestId': None, 'activeLinkId': link if accepted else None,
                      'activeCaretakerId': uid if accepted else None, 'pendingUnlinkRequestId': None, 'updatedAt': stamp}
        ops = [WriteOp(f'linkRequests/{request_id}', {'status': decision, 'resolvedAt': stamp},
                       expected_version=request.version, merge_fields=('status', 'resolvedAt')),
               self._state_write(patient, state, state_data)]
        if accepted:
            ops.append(WriteOp(f'relationships/{link}', {
                'linkId': link, 'patientId': patient, 'caretakerId': uid, 'sourceLinkRequestId': request_id,
                'status': 'active', 'patientDisplayName': self._name(owner, patient),
                'caretakerDisplayName': self._name(profile, uid), 'establishedAt': stamp, 'endedAt': None,
            }, require_absent=True))
        _GuardedStorage(self.storage, {f'users/{patient}': owner, f'users/{uid}': profile}).commit(ops)

    def _patient_history(self, uid, profile, body):
        if profile.data['role'] != 'caretaker':
            raise HospitalDemoRefused('access_denied', 403)
        patient = require_safe_patient_id(body['patientUid'])
        requested_link = require_safe_document_id(body['linkId'], field='linkId')
        caretaker, current_link, guards = patient_link(self.storage, patient)
        if caretaker != uid or current_link != requested_link or guards[f'users/{uid}'].version != profile.version:
            raise HospitalDemoRefused('access_denied', 403)
        if body['action'] == 'patient_activity_risk':
            result = read_patient_sensor_risk(self.storage, patient, now=self.clock(), activity=True, link=current_link)
            self._stable(guards)
            return {**result, 'linkId': current_link}
        history = LinkedPatientHistory(self.storage, caretaker=uid, link=current_link)
        result = (history.recent(patient) if body['action'] == 'patient_recent' else
                  history.read(patient, body['fallDocumentId']))
        self._stable(guards)
        return {'patientId': patient, 'linkId': current_link, 'history': result}

    def handle(self, id_token, body):
        try:
            identity = (self.verifier.verify_directory(id_token) if isinstance(body, dict)
                        and body.get('action') == 'publish_directory' else self.verifier.verify(id_token))
            uid = require_safe_patient_id(identity.uid)
            profile = self._profile(uid)
            role = profile.data['role']
            fields = {'overview': {'action'}, 'request': {'action', 'caretakerUid'},
                      'accept': {'action', 'requestId'}, 'reject': {'action', 'requestId'},
                      'request_unlink': {'action', 'linkId'},
                      'approve_unlink': {'action', 'requestId'}, 'reject_unlink': {'action', 'requestId'},
                      'patient_activity_risk': {'action', 'patientUid', 'linkId'},
                      'patient_recent': {'action', 'patientUid', 'linkId'},
                      'patient_history': {'action', 'patientUid', 'linkId', 'fallDocumentId'},
                      'search_caretakers': {'action', 'query'},
                      'publish_directory': {'action', 'displayName', 'email'}, 'hide_directory': {'action'}}
            searched_request = (isinstance(body, dict) and body.get('action') == 'request'
                                and set(body) == {'action', 'caretakerUid', 'directoryRevision'}
                                and body.get('directoryRevision') is not None)
            if (not isinstance(body, dict) or not isinstance(body.get('action'), str)
                    or not searched_request and set(body) != fields.get(body['action'])):
                raise HospitalDemoRefused('invalid_request', 400)
            action = body['action']
            if action == 'search_caretakers':
                if role != 'patient':
                    raise HospitalDemoRefused('access_denied', 403)
                result = CaretakerSearchDirectory(self.storage, clock=self.clock).search(uid, profile, body['query'])
                return 200, {'schemaVersion': 1, 'projectId': PRODUCTION_AUTH_PROJECT_ID, 'ownerUid': uid,
                             'role': role, 'hospitalId': None, 'result': result}
            if action in ('patient_recent', 'patient_history', 'patient_activity_risk'):
                result = self._patient_history(uid, profile, body)
                return 200, {'schemaVersion': 1, 'projectId': PRODUCTION_AUTH_PROJECT_ID, 'ownerUid': uid,
                             'role': role, 'hospitalId': None, 'result': result}
            if action == 'request':
                if role != 'patient':
                    raise HospitalDemoRefused('access_denied', 403)
                self._send(uid, body['caretakerUid'], profile, body.get('directoryRevision'))
            elif action in ('accept', 'reject'):
                if role != 'caretaker':
                    raise HospitalDemoRefused('access_denied', 403)
                self._decide(uid, body['requestId'], action == 'accept', profile)
            elif action == 'request_unlink':
                if role != 'patient':
                    raise HospitalDemoRefused('access_denied', 403)
                self._request_unlink(uid, body['linkId'])
            elif action in ('approve_unlink', 'reject_unlink'):
                if role != 'caretaker':
                    raise HospitalDemoRefused('access_denied', 403)
                self._decide_unlink(uid, body['requestId'], action == 'approve_unlink')
            elif action in ('publish_directory', 'hide_directory'):
                if role != 'caretaker':
                    raise HospitalDemoRefused('access_denied', 403)
                directory = CaretakerSearchDirectory(self.storage, clock=self.clock)
                if action == 'publish_directory':
                    directory.publish(uid, profile, identity, display_name=body['displayName'], email=body['email'])
                else:
                    directory.hide(uid, profile)
            current = self._profile(uid, role)
            if action == 'overview' and current.version != profile.version:
                raise HospitalDemoRefused('access_denied', 403)
            return 200, {'schemaVersion': 1, 'projectId': PRODUCTION_AUTH_PROJECT_ID, 'ownerUid': uid,
                         'role': role, 'hospitalId': None, 'result': self._overview(uid, current)}
        except ProductionAuthRejected:
            return 401, {'error': 'unauthenticated'}
        except HospitalDemoRefused as exc:
            return exc.status, {'error': str(exc)}
        except PreconditionFailed:
            return 409, {'error': 'links_changed_reload'}
        except (ValueError, TypeError, KeyError):
            return 403, {'error': 'access_denied'}
