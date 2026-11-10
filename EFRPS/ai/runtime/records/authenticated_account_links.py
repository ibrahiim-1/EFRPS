"""Bearer-owner request/accept linking in the local presentation emulator."""

import re
import uuid

from .authenticated_hospital_access import _GuardedStorage
from .authenticated_patient_monitoring import patient_link
from .hospital_demo_directory import HospitalDemoRefused
from .production_auth_verifier import ProductionAuthRejected, PRODUCTION_AUTH_PROJECT_ID
from .storage import PreconditionFailed, WriteOp
from .validation import require_safe_patient_id


def _request_id(value):
    if not isinstance(value, str) or re.fullmatch(r'applink_[a-f0-9]{32}', value) is None:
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

    def _overview(self, uid, profile):
        observed = {f'users/{uid}': profile}
        state_result, rows = None, []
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
        self._stable(observed)
        return {'patientState': state_result, 'requests': rows}

    def _send(self, uid, caretaker, profile):
        caretaker = require_safe_patient_id(caretaker)
        target = self._profile(caretaker, 'caretaker')
        if uid == caretaker:
            raise HospitalDemoRefused('access_denied', 403)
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
                   'patientDisplayName': self._name(profile, uid), 'caretakerDisplayName': self._name(target, caretaker),
                   'createdAt': stamp, 'resolvedAt': None}
        state_data = {'patientId': uid, 'phase': 'pending_link', 'pendingLinkRequestId': request_id,
                      'activeLinkId': None, 'activeCaretakerId': None, 'pendingUnlinkRequestId': None, 'updatedAt': stamp}
        guarded = _GuardedStorage(self.storage, {f'users/{uid}': profile, f'users/{caretaker}': target})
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

    def handle(self, id_token, body):
        try:
            uid = require_safe_patient_id(self.verifier.verify(id_token).uid)
            profile = self._profile(uid)
            role = profile.data['role']
            fields = {'overview': {'action'}, 'request': {'action', 'caretakerUid'},
                      'accept': {'action', 'requestId'}, 'reject': {'action', 'requestId'}}
            if not isinstance(body, dict) or not isinstance(body.get('action'), str) or set(body) != fields.get(body['action']):
                raise HospitalDemoRefused('invalid_request', 400)
            action = body['action']
            if action == 'request':
                if role != 'patient':
                    raise HospitalDemoRefused('access_denied', 403)
                self._send(uid, body['caretakerUid'], profile)
            elif action in ('accept', 'reject'):
                if role != 'caretaker':
                    raise HospitalDemoRefused('access_denied', 403)
                self._decide(uid, body['requestId'], action == 'accept', profile)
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
