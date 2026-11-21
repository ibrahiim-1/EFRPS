"""Account enrollment and lifecycle controls for the local presentation backend."""

from hashlib import sha256

from .authenticated_hospital_access import _GuardedStorage
from .caretaker_search_directory import name_key
from .errors import PublicationValidationError
from .hospital_demo_directory import HospitalDemoDirectory, HospitalDemoRefused
from .production_auth_verifier import ProductionAuthRejected, PRODUCTION_AUTH_PROJECT_ID
from .storage import PreconditionFailed, WriteOp
from .validation import require_safe_patient_id


SELF_SERVICE_ROLES = ('patient', 'caretaker')
_FIELDS = {
    'profile': {'action'},
    'enroll': {'action', 'role', 'displayName'},
    'update_display_name': {'action', 'displayName'},
    'request_hospital': {'action', 'details'},
    'accounts': {'action', 'role'},
    'set_status': {'action', 'uid', 'status'},
    'preview_delete': {'action', 'role', 'target'},
    'delete_account': {'action', 'role', 'target', 'confirmation'},
}


class AuthenticatedDemoAccounts:
    def __init__(self, storage, verifier, *, removal=None):
        self.storage, self.verifier = storage, verifier
        self.removal = removal

    @staticmethod
    def _profile(data, uid, email):
        name = data.get('displayName')
        name = name.strip() if isinstance(name, str) else ''
        return {
            'uid': uid, 'displayName': name if name and name.casefold() != uid.casefold() else f"Unnamed {data['role']}",
            'email': email, 'role': data['role'], 'status': data['status'],
        }

    def _enroll(self, uid, role, name, email):
        if role not in SELF_SERVICE_ROLES or not isinstance(name, str) or not 0 < len(name.strip()) <= 100:
            raise HospitalDemoRefused('invalid_enrollment')
        path = f'users/{uid}'
        profile = {'role': role, 'displayName': name.strip(), 'email': email, 'status': 'active'}
        try:
            self.storage.commit([WriteOp(path, profile, require_absent=True)])
        except PreconditionFailed:
            existing = self.storage.get(path)
            if existing is None or existing.data != profile:
                raise HospitalDemoRefused('account_already_registered', 409) from None
        return self._profile(profile, uid, email)

    def _request_hospital(self, uid, email, details):
        official = details.get('email') if isinstance(details, dict) else None
        if not isinstance(official, str) or official.strip().casefold() != email.casefold():
            raise HospitalDemoRefused('official_email_must_match_account')
        hospital_id = 'hreg-account-' + sha256(uid.encode()).hexdigest()
        HospitalDemoDirectory(self.storage).submit(
            hospital_id, {**details, 'email': email}, owner_uid=uid, profile_path=f'users/{uid}',
        )
        return {'registrationId': hospital_id}

    def _update_display_name(self, uid, profile, name, email):
        if (profile is None or profile.data.get('role') not in SELF_SERVICE_ROLES
                or profile.data.get('status') != 'active'):
            raise HospitalDemoRefused('access_denied', 403)
        key = name_key(name)
        name = name.strip()
        if name.casefold() == uid.casefold():
            raise HospitalDemoRefused('invalid_name')
        writes = [WriteOp(f'users/{uid}', {'displayName': name},
                          expected_version=profile.version, merge_fields=('displayName',))]
        if profile.data['role'] == 'caretaker':
            path = f'caretakerDirectory/{uid}'
            directory = self.storage.get(path)
            if directory is None:
                writes.append(WriteOp(path, {}, require_absent=True, verify_only=True))
            elif directory.data.get('caretakerId') != uid:
                raise HospitalDemoRefused('directory_conflict', 409)
            else:
                fields = {'displayName': name, 'nameKey': key}
                writes.append(WriteOp(path, fields, expected_version=directory.version,
                                      merge_fields=tuple(fields)))
        self.storage.commit(writes)
        return self._profile({**profile.data, 'displayName': name}, uid, email)

    def _admin_action(self, uid, profile, action, body):
        if profile is None or profile.data.get('role') != 'admin' or profile.data.get('status') != 'active':
            raise HospitalDemoRefused('access_denied', 403)
        guarded = _GuardedStorage(self.storage, {f'users/{uid}': profile})
        if action in ('preview_delete', 'delete_account'):
            if self.removal is None:
                raise HospitalDemoRefused('account_deletion_unavailable', 503)
            if action == 'preview_delete':
                return self.removal.preview(guarded, uid, body['role'], body['target'])
            return self.removal.delete(guarded, uid, body['role'], body['target'], body['confirmation'])
        if action == 'set_status':
            target = require_safe_patient_id(body['uid'])
            status = body['status']
            path = f'users/{target}'
            stored = self.storage.get(path)
            if (stored is None or stored.data.get('role') not in SELF_SERVICE_ROLES
                    or stored.data.get('status') not in ('active', 'inactive')
                    or status not in ('active', 'inactive')):
                raise HospitalDemoRefused('invalid_account_status')
            if stored.data.get('status') != status:
                guarded.commit([WriteOp(path, {'status': status},
                                        expected_version=stored.version, merge_fields=('status',))])
            else:
                guarded.check()
            return {'uid': target, 'status': status}
        role = body['role']
        if role not in SELF_SERVICE_ROLES:
            raise HospitalDemoRefused('invalid_account_role')
        rows = []
        for target, doc in self.storage.list_documents('users'):
            if doc.data.get('role') == role and doc.data.get('status') in ('active', 'inactive', 'deleting'):
                row = self._profile(doc.data, target, '')
                del row['email']
                rows.append(row)
        guarded.check()
        return {'accounts': sorted(rows, key=lambda row: (row['displayName'].casefold(), row['uid']))}

    def handle(self, id_token, body):
        try:
            action = body.get('action') if isinstance(body, dict) else None
            if not isinstance(action, str) or set(body) != _FIELDS.get(action):
                raise HospitalDemoRefused('invalid_request')
            if action in ('profile', 'enroll', 'request_hospital', 'update_display_name'):
                identity = self.verifier.verify_directory(id_token)
            else:
                identity = self.verifier.verify(id_token)
            uid = require_safe_patient_id(identity.uid)
            profile = self.storage.get(f'users/{uid}')
            if action == 'profile':
                result = {'profile': self._profile(profile.data, uid, identity.email or '') if profile else None}
            elif action in ('enroll', 'request_hospital', 'update_display_name'):
                if identity.email_verified is not True or not identity.email:
                    raise HospitalDemoRefused('verify_account_email_first', 403)
                if action == 'enroll':
                    result = {'profile': self._enroll(uid, body['role'], body['displayName'], identity.email)}
                elif action == 'update_display_name':
                    result = {'profile': self._update_display_name(uid, profile, body['displayName'], identity.email)}
                else:
                    result = self._request_hospital(uid, identity.email, body['details'])
            else:
                result = self._admin_action(uid, profile, action, body)
            return 200, {'schemaVersion': 1, 'projectId': PRODUCTION_AUTH_PROJECT_ID,
                         'ownerUid': uid, 'result': result}
        except ProductionAuthRejected:
            return 401, {'error': 'unauthenticated'}
        except HospitalDemoRefused as error:
            return error.status, {'error': str(error)}
        except PreconditionFailed:
            return 409, {'error': 'account_changed_reload'}
        except (PublicationValidationError, KeyError, TypeError, ValueError):
            return 400, {'error': 'invalid_request'}
