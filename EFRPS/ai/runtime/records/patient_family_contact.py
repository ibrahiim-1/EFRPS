"""Owner-only primary family email settings for the local Patient demo API."""

from .authenticated_hospital_access import _GuardedStorage
from .family_email_alerts import family_email_contact_path, require_email_address
from .hospital_demo_directory import HospitalDemoRefused
from .storage import PreconditionFailed, WriteOp
from .validation import require_safe_patient_id


def saved_family_contact(storage, uid):
    """Return validated saved data; never invent or overwrite a recipient."""
    stored = storage.get(family_email_contact_path(uid))
    if stored is None:
        return None
    data = stored.data
    if (set(data) != {'patientId', 'email', 'enabled'} or data['patientId'] != uid
            or type(data['enabled']) is not bool):
        raise HospitalDemoRefused('family_contact_unavailable', 403)
    require_email_address(data['email'])
    return stored


class PatientFamilyContact:
    def __init__(self, storage):
        self.storage = storage

    def _authorized(self, uid):
        uid = require_safe_patient_id(uid)
        path = f'users/{uid}'
        profile = self.storage.get(path)
        if profile is None or profile.data.get('role') != 'patient' or profile.data.get('status') != 'active':
            raise HospitalDemoRefused('access_denied', 403)
        return _GuardedStorage(self.storage, {path: profile})

    @staticmethod
    def _result(stored):
        return {'email': None if stored is None else stored.data['email'],
                'enabled': False if stored is None else stored.data['enabled'],
                'revision': None if stored is None else stored.version}

    def read(self, uid):
        guarded = self._authorized(uid)
        contact = saved_family_contact(guarded, uid)
        guarded.check()
        return self._result(contact)

    def save(self, uid, *, email, enabled, revision):
        guarded = self._authorized(uid)
        # Validate on the server; reject headers, lists and malformed addresses.
        if (not isinstance(email, str) or type(enabled) is not bool
                or revision is not None and (not isinstance(revision, str) or not 0 < len(revision) <= 256)):
            raise HospitalDemoRefused('invalid_family_contact', 400)
        try:
            email = require_email_address(email.strip())
        except ValueError:
            raise HospitalDemoRefused('invalid_email', 400) from None
        old = saved_family_contact(guarded, uid)
        if revision != (None if old is None else old.version):
            raise HospitalDemoRefused('family_contact_changed_reload', 409)
        data = {'patientId': uid, 'email': email, 'enabled': enabled}
        if old is not None and old.data == data:
            guarded.check()
            return self._result(old)
        try:
            guarded.commit([WriteOp(family_email_contact_path(uid), data,
                                   require_absent=old is None, expected_version=revision)])
        except PreconditionFailed:
            raise HospitalDemoRefused('family_contact_changed_reload', 409) from None
        current = saved_family_contact(guarded, uid)
        guarded.check()
        if current is None or current.data != data:
            raise HospitalDemoRefused('family_contact_changed_reload', 409)
        return self._result(current)
