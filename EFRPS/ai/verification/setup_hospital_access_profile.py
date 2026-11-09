"""Explicit missing-only operator fixtures in Firestore 8280. Never real Auth."""

import argparse
import os

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.hospital_demo_directory import HospitalDemoDirectory, HospitalDemoRefused
from ai.runtime.records.storage import WriteOp
from ai.runtime.records.validation import require_safe_patient_id
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host


def create_missing_access_fixture(storage, uid, role, hospital=None):
    uid = require_safe_patient_id(uid)
    if role not in ('admin', 'hospital') or (role == 'admin') != (hospital is None):
        raise HospitalDemoRefused('invalid_fixture')
    if hospital is not None and storage.get(HospitalDemoDirectory._path(hospital)) is None:
        raise HospitalDemoRefused('registration_not_found')
    path = f'users/{uid}'
    existing = storage.get(path)
    if existing is not None and (existing.data.get('role') != role or existing.data.get('status') != 'active'):
        raise HospitalDemoRefused('existing_profile_conflict')
    ops = [] if existing is not None else [WriteOp(path, {'role': role, 'status': 'active'}, require_absent=True)]
    if hospital is not None:
        path = f'hospitalAccountBindings/{uid}'
        expected = {'schemaVersion': 1, 'ownerUid': uid, 'hospitalId': hospital, 'active': True}
        binding = storage.get(path)
        if binding is not None and binding.data != expected:
            raise HospitalDemoRefused('existing_binding_conflict')
        if binding is None:
            ops.append(WriteOp(path, expected, require_absent=True))
    if ops:
        storage.commit(ops)
    return 'created_missing' if ops else 'left_existing'


def list_access_hospitals(storage):
    return [{'id': hospital, **{key: record.data.get(key) for key in ('name', 'status', 'active')}}
            for hospital, record in storage.list_documents('hospitalDemoRegistrations')]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--create-missing-emulator-account', action='store_true')
    modes.add_argument('--list-hospitals', action='store_true')
    parser.add_argument('--uid')
    parser.add_argument('--role', choices=('admin', 'hospital'))
    parser.add_argument('--hospital-id')
    args = parser.parse_args()
    try:
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        if args.list_hospitals:
            if args.uid or args.role or args.hospital_id:
                raise ValueError('invalid_arguments')
            for hospital in list_access_hospitals(storage):
                print(f"hospitalId={hospital['id']} name={hospital['name']} status={hospital['status']} active={hospital['active']}")
            return
        outcome = create_missing_access_fixture(storage, args.uid, args.role, args.hospital_id)
        print(f'profile_setup={outcome} role={args.role} storage=firestore_emulator host={host}')
        print('role_source=operator_emulator_fixture not_production_role_verification')
    except Exception:
        print('FAIL hospital_access_fixture_refused')
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
