"""Confirmed Admin removal of one inactive local account and its Firebase login."""

import re
from dataclasses import dataclass
from datetime import datetime, timezone
from hashlib import sha256

from .hospital_demo_directory import HospitalDemoDirectory, HospitalDemoRefused
from .storage import StoredDocument, WriteOp
from .validation import require_safe_patient_id


@dataclass(frozen=True)
class AuthLogin:
    email: str | None
    created_at: int | None

    @property
    def fingerprint(self):
        return sha256(repr((self.email, self.created_at)).encode()).hexdigest()


@dataclass(frozen=True)
class RemovalTarget:
    role: str
    key: str
    uid: str | None
    profile: StoredDocument | None
    registration: StoredDocument | None = None
    binding: StoredDocument | None = None

    @property
    def primary(self):
        return self.registration if self.registration is not None else self.profile

    @property
    def primary_path(self):
        return (HospitalDemoDirectory._path(self.key) if self.registration is not None
                else f'users/{self.uid}')

    @property
    def name(self):
        data = self.primary.data
        return data.get('name' if self.registration is not None else 'displayName') or f'Unnamed {self.role}'

    def confirmation(self, admin_uid, fingerprint):
        versions = tuple(doc.version if doc else None for doc in (self.profile, self.registration, self.binding))
        return sha256(repr((admin_uid, self.role, self.key, self.uid, versions, fingerprint)).encode()).hexdigest()


class DemoAccountRemoval:
    def __init__(self, lookup_login, delete_login=None):
        self.lookup_login, self.delete_login = lookup_login, delete_login

    def _target(self, storage, role, key):
        if role in ('patient', 'caretaker'):
            if not isinstance(key, str):
                raise HospitalDemoRefused('invalid_account_target')
            uid = require_safe_patient_id(key)
            profile = storage.get(f'users/{uid}')
            if profile is None or profile.data.get('role') != role:
                raise HospitalDemoRefused('account_not_found', 404)
            if profile.data.get('status') not in ('inactive', 'deleting', 'deleted'):
                raise HospitalDemoRefused('account_must_be_inactive', 409)
            return RemovalTarget(role, key, uid, profile)
        if role != 'hospital':
            raise HospitalDemoRefused('invalid_account_role')
        path = HospitalDemoDirectory._path(key)
        registration = storage.get(path)
        if registration is None:
            raise HospitalDemoRefused('account_not_found', 404)
        data = registration.data
        if (data.get('status') not in ('pending', 'approved', 'rejected', 'deleting', 'deleted')
                or data.get('active') is not False):
            raise HospitalDemoRefused('account_must_be_inactive', 409)
        uid = data.get('ownerUid')
        if uid is None and data['status'] != 'deleted':
            bindings = [(key_uid, doc) for key_uid, doc in storage.list_documents('hospitalAccountBindings')
                        if doc.data.get('hospitalId') == key]
            if len(bindings) > 1:
                raise HospitalDemoRefused('hospital_binding_ambiguous', 409)
            if bindings:
                uid = bindings[0][0]
        profile = binding = None
        if uid is not None:
            uid = require_safe_patient_id(uid)
            profile = storage.get(f'users/{uid}')
            binding = storage.get(f'hospitalAccountBindings/{uid}')
            if (profile is None or profile.data.get('role') != 'hospital'
                    or profile.data.get('status') == 'deleted'
                    or (binding is not None and (
                        binding.data.get('ownerUid') != uid or binding.data.get('hospitalId') != key))):
                raise HospitalDemoRefused('hospital_binding_changed', 409)
        return RemovalTarget(role, key, uid, profile, registration, binding)

    def _lookup(self, target):
        login = self.lookup_login(target.uid) if target.uid is not None else None
        fingerprint = login.fingerprint if login else 'missing'
        if target.primary.data.get('status') == 'deleting' and login is not None:
            if target.primary.data.get('deletionLogin') != fingerprint:
                raise HospitalDemoRefused('account_auth_identity_changed', 409)
        return login, fingerprint

    def preview(self, storage, admin_uid, role, key):
        target = self._target(storage, role, key)
        if target.primary.data.get('status') == 'deleted':
            raise HospitalDemoRefused('account_not_found', 404)
        login, fingerprint = self._lookup(target)
        storage.check()
        return {
            'displayName': target.name, 'authEmail': login.email if login else None,
            'hasLogin': login is not None, 'canDelete': login is None or self.delete_login is not None,
            'confirmation': target.confirmation(admin_uid, fingerprint),
        }

    def delete(self, storage, admin_uid, role, key, confirmation):
        target = self._target(storage, role, key)
        if not isinstance(confirmation, str) or re.fullmatch('[0-9a-f]{64}', confirmation) is None:
            raise HospitalDemoRefused('confirm_account_deletion')
        if target.primary.data.get('status') == 'deleted':
            storage.check()
            return {'status': 'deleted'}
        login, fingerprint = self._lookup(target)
        if confirmation != target.confirmation(admin_uid, fingerprint):
            raise HospitalDemoRefused('account_changed_reload', 409)
        if login is not None and self.delete_login is None:
            raise HospitalDemoRefused('auth_delete_permission_required', 503)
        if target.primary.data.get('status') != 'deleting':
            ops = [WriteOp(target.primary_path, {
                **target.primary.data, 'status': 'deleting', 'deletionLogin': fingerprint,
            }, expected_version=target.primary.version)]
            if target.registration is not None and target.profile is not None:
                ops.append(WriteOp(f'users/{target.uid}', {'status': 'deleting'},
                                    expected_version=target.profile.version, merge_fields=('status',)))
            storage.commit(ops)
            target = self._target(storage, role, key)
        # A crash after deleting Auth leaves the account frozen. A fresh preview
        # can finish the local step after the reader confirms the login is absent.
        current_login, _ = self._lookup(target)
        if current_login is not None:
            storage.check()
            self.delete_login(target.uid)
        self._finish(storage, target)
        return {'status': 'deleted'}

    def _finish(self, storage, target):
        tombstone = {'status': 'deleted'}
        if target.registration is not None:
            tombstone.update(name=target.name, active=False)
        else:
            tombstone['role'] = target.role
        ops = [WriteOp(target.primary_path, tombstone, expected_version=target.primary.version)]
        if target.registration is not None and target.profile is not None:
            ops.append(WriteOp(f'users/{target.uid}', {'role': 'hospital', 'status': 'deleted'},
                                expected_version=target.profile.version))
        if target.binding is not None:
            ops.append(WriteOp(f'hospitalAccountBindings/{target.uid}', {'active': False},
                                expected_version=target.binding.version, merge_fields=('active',)))
        if target.role == 'caretaker':
            directory_path = f'caretakerDirectory/{target.uid}'
            directory = storage.get(directory_path)
            if directory is not None:
                ops.append(WriteOp(directory_path, {'caretakerId': target.uid, 'status': 'deleted'},
                                    expected_version=directory.version))
            ops.extend(self._release_caretaker_links(storage, target.uid))
        storage.commit(ops)

    @staticmethod
    def _release_caretaker_links(storage, uid):
        stamp = datetime.now(timezone.utc).isoformat()
        ops = []
        for patient, state in storage.list_documents('patientLinkState'):
            data = state.data
            request_id = data.get('pendingLinkRequestId')
            pending = storage.get(f'linkRequests/{request_id}') if request_id else None
            linked = data.get('phase') in ('linked', 'pending_unlink') and data.get('activeCaretakerId') == uid
            requested = (data.get('phase') == 'pending_link' and pending is not None
                         and pending.data.get('patientId') == patient and pending.data.get('caretakerId') == uid)
            if not (linked or requested):
                continue
            if link_id := data.get('activeLinkId'):
                path = f'relationships/{link_id}'
                link = storage.get(path)
                if link and link.data.get('patientId') == patient and link.data.get('caretakerId') == uid:
                    ops.append(WriteOp(path, {'status': 'ended', 'endedAt': stamp},
                                        expected_version=link.version, merge_fields=('status', 'endedAt')))
            for collection, request_id in (('linkRequests', request_id),
                                           ('unlinkRequests', data.get('pendingUnlinkRequestId'))):
                if not request_id:
                    continue
                path = f'{collection}/{request_id}'
                request = storage.get(path)
                if (request and request.data.get('patientId') == patient
                        and request.data.get('caretakerId') == uid and request.data.get('status') == 'pending'):
                    ops.append(WriteOp(path, {'status': 'rejected', 'resolvedAt': stamp},
                                        expected_version=request.version, merge_fields=('status', 'resolvedAt')))
            ops.append(WriteOp(f'patientLinkState/{patient}', {
                **data, 'phase': 'free', 'activeLinkId': None, 'activeCaretakerId': None,
                'pendingLinkRequestId': None, 'pendingUnlinkRequestId': None, 'updatedAt': stamp,
            }, expected_version=state.version))
        return ops
