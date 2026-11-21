"""Opted-in name/email directory for the authenticated local Patient demo."""

from .authenticated_hospital_access import _GuardedStorage
from .family_email_alerts import require_email_address
from .hospital_demo_directory import HospitalDemoRefused
from .storage import WriteOp
from .validation import require_safe_patient_id


def name_key(value):
    if (not isinstance(value, str) or not 2 <= len(value.strip()) <= 100
            or any(ord(char) < 32 for char in value)):
        raise HospitalDemoRefused('invalid_name', 400)
    return value.strip().lower()


def directory_row(uid, stored):
    data = stored.data
    if (data.get('caretakerId') != uid or data.get('status') != 'active'
            or data.get('emailSource') != 'verified_id_token' or data.get('nameKey') != name_key(data.get('displayName'))):
        raise HospitalDemoRefused('caretaker_unavailable', 403)
    email = require_email_address(data.get('email'))
    return {'caretakerUid': uid, 'displayName': data['displayName'], 'email': email, 'revision': stored.version}


class CaretakerSearchDirectory:
    def __init__(self, storage, *, clock):
        self.storage, self.clock = storage, clock

    def publish(self, uid, profile, identity, *, display_name, email):
        key = name_key(display_name)
        profile_name = profile.data.get('displayName')
        if isinstance(profile_name, str) and profile_name.strip().casefold() != uid.casefold():
            try:
                profile_key = name_key(profile_name)
            except HospitalDemoRefused:
                pass  # Legacy profiles may have no usable directory name.
            else:
                if display_name.strip() != profile_name.strip():
                    raise HospitalDemoRefused('directory_changed_reload', 409)
                key = profile_key
        verified = getattr(identity, 'email', None)
        try:
            verified = require_email_address(verified)
        except ValueError:
            raise HospitalDemoRefused('account_email_unavailable', 403) from None
        if not isinstance(email, str) or email.strip().casefold() != verified.casefold():
            raise HospitalDemoRefused('account_email_mismatch', 403)
        path = f'caretakerDirectory/{uid}'
        previous = self.storage.get(path)
        if previous is not None and previous.data.get('caretakerId') != uid:
            raise HospitalDemoRefused('directory_conflict', 409)
        fields = {'caretakerId': uid, 'displayName': display_name.strip(), 'nameKey': key,
                  'disambiguator': uid[:6], 'email': verified, 'emailSource': 'verified_id_token', 'status': 'active'}
        guarded = _GuardedStorage(self.storage, {f'users/{uid}': profile})
        if previous is not None and all(previous.data.get(key) == value for key, value in fields.items()):
            guarded.check()
            return
        fields['updatedAt'] = self.clock()
        if previous is None:
            guarded.commit([WriteOp(path, {**fields, 'createdAt': self.clock()}, require_absent=True)])
        else:
            guarded.commit([WriteOp(path, fields, expected_version=previous.version, merge_fields=tuple(fields))])

    def hide(self, uid, profile):
        path = f'caretakerDirectory/{uid}'
        previous = self.storage.get(path)
        if previous is None:
            return
        if previous.data.get('caretakerId') != uid:
            raise HospitalDemoRefused('directory_conflict', 409)
        if previous.data.get('status') != 'inactive':
            _GuardedStorage(self.storage, {f'users/{uid}': profile}).commit([WriteOp(
                path, {'status': 'inactive', 'updatedAt': self.clock()}, expected_version=previous.version,
                merge_fields=('status', 'updatedAt'))])

    def search(self, uid, profile, query):
        key = name_key(query)
        candidates = self.storage.search_caretaker_directory(key)
        if len(candidates) > 20:
            raise HospitalDemoRefused('directory_unavailable', 403)
        observed = {f'users/{uid}': profile}
        rows = []
        for caretaker, candidate in candidates:
            try:
                caretaker = require_safe_patient_id(caretaker)
                if caretaker == uid:
                    continue
                row = directory_row(caretaker, candidate)
                if not candidate.data['nameKey'].startswith(key):
                    continue
                owner = self.storage.get(f'users/{caretaker}')
                if owner is None or owner.data.get('role') != 'caretaker' or owner.data.get('status') != 'active':
                    continue
                observed.update({f'caretakerDirectory/{caretaker}': candidate, f'users/{caretaker}': owner})
                rows.append(row)
            except (HospitalDemoRefused, ValueError, TypeError, KeyError):
                continue
        for path, old in observed.items():
            current = self.storage.get(path)
            if current is None or current.version != old.version:
                raise HospitalDemoRefused('directory_changed_reload', 409)
        return {'query': key, 'items': rows, 'limit': 20}
