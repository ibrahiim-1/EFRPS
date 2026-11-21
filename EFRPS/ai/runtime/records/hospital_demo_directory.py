"""Local-emulator hospital registrations for the dispatch demo."""

import re

from .storage import PreconditionFailed, RecordStorage, WriteOp

COLLECTION = 'hospitalDemoRegistrations'
_ID = re.compile(r'hreg-[a-z0-9-]{1,80}')


class HospitalDemoRefused(ValueError):
    def __init__(self, code: str, status: int = 400):
        super().__init__(code)
        self.status = status


def valid_coordinates(latitude, longitude):
    return (
        type(latitude) in (int, float) and -90 <= latitude <= 90
        and type(longitude) in (int, float) and -180 <= longitude <= 180
    )


class HospitalDemoDirectory:
    def __init__(self, storage: RecordStorage):
        self.storage = storage

    def registrations(self):
        return [
            {**{key: value for key, value in record.data.items() if key != 'deletionLogin'}, 'id': hospital_id}
            for hospital_id, record in self.records().items()
            if record.data.get('status') != 'deleted'
        ]

    def records(self):
        return dict(self.storage.list_documents(COLLECTION))

    def eligibility_guard(self, hospital_id, stored):
        return WriteOp(self._path(hospital_id), stored.data, expected_version=stored.version)

    def submit(self, hospital_id, details, *, owner_uid=None, profile_path=None):
        limits = {'name': 100, 'email': 150, 'contact': 40, 'address': 250}
        if not isinstance(details, dict) or set(details) != {*limits, 'latitude', 'longitude'}:
            raise HospitalDemoRefused('invalid_registration')
        normalized = {}
        for field, limit in limits.items():
            value = details[field]
            if not isinstance(value, str) or not 0 < len(value.strip()) <= limit:
                raise HospitalDemoRefused('invalid_registration')
            normalized[field] = value.strip()
        if not re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+', normalized['email']):
            raise HospitalDemoRefused('invalid_registration')
        latitude, longitude = details['latitude'], details['longitude']
        if not valid_coordinates(latitude, longitude):
            raise HospitalDemoRefused('invalid_coordinates')
        normalized.update(latitude=latitude, longitude=longitude)
        if owner_uid is not None:
            normalized['ownerUid'] = owner_uid
        path = self._path(hospital_id)
        ops = [WriteOp(
            path, {**normalized, 'status': 'pending', 'active': False}, require_absent=True,
        )]
        if profile_path is not None:
            ops.append(WriteOp(profile_path, {
                'role': 'hospital', 'status': 'pending',
                'displayName': normalized['name'], 'email': normalized['email'],
            }, require_absent=True))
        try:
            self.storage.commit(ops)
        except PreconditionFailed:
            existing = self.storage.get(path)
            if existing is None or any(existing.data.get(key) != value for key, value in normalized.items()):
                raise HospitalDemoRefused('registration_conflict', 409) from None

    def update(self, hospital_id, action, value):
        path = self._path(hospital_id)
        for _ in range(3):
            stored = self.storage.get(path)
            if stored is None:
                raise HospitalDemoRefused('registration_not_found', 404)
            current = stored.data
            status = current['status']
            if status in ('deleting', 'deleted'):
                raise HospitalDemoRefused('registration_deletion_started', 409)
            archived = current.get('archived') is True
            if action == 'review' and value in ('approved', 'rejected'):
                if status == value:
                    return
                if status != 'pending':
                    raise HospitalDemoRefused('registration_reviewed', 409)
                updated = {**current, 'status': value, 'active': value == 'approved'}
            elif action == 'availability' and value in ('active', 'inactive'):
                if status != 'approved' or archived:
                    raise HospitalDemoRefused('registration_not_approved', 409)
                updated = {**current, 'active': value == 'active'}
            elif action == 'availability' and value in ('archive', 'restore'):
                if status == 'pending' or current.get('active') is True:
                    raise HospitalDemoRefused('deactivate_before_archiving', 409)
                if archived == (value == 'archive'):
                    return
                updated = {**current, 'archived': value == 'archive'}
            else:
                raise HospitalDemoRefused('invalid_registration_action')
            if updated == current:
                return
            ops = [WriteOp(path, updated, expected_version=stored.version)]
            if (owner := current.get('ownerUid')) is not None:
                profile_path = f'users/{owner}'
                profile = self.storage.get(profile_path)
                if profile is None or profile.data.get('role') != 'hospital':
                    raise HospitalDemoRefused('registration_owner_unavailable', 409)
                profile_status = 'active' if updated['active'] else (
                    'rejected' if updated['status'] == 'rejected' else 'inactive'
                )
                ops.append(WriteOp(profile_path, {'status': profile_status},
                                    expected_version=profile.version, merge_fields=('status',)))
                if action == 'review' and value == 'approved':
                    ops.append(WriteOp(f'hospitalAccountBindings/{owner}', {
                        'schemaVersion': 1, 'ownerUid': owner,
                        'hospitalId': hospital_id, 'active': True,
                    }, require_absent=True))
            try:
                self.storage.commit(ops)
                return
            except PreconditionFailed:
                continue
        raise HospitalDemoRefused('registration_conflict', 409)

    @staticmethod
    def _path(hospital_id):
        if not isinstance(hospital_id, str) or not _ID.fullmatch(hospital_id):
            raise HospitalDemoRefused('invalid_hospital')
        return f'{COLLECTION}/{hospital_id}'
