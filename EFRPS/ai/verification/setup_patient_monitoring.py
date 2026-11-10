"""Missing-only operator emulator fixtures for existing real patient/caretaker UIDs."""

import argparse
import os

from ai.runtime.records.authenticated_patient_monitoring import patient_link
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import require_safe_document_id
from ai.runtime.records.storage import WriteOp
from ai.runtime.records.validation import require_safe_patient_id
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host


def create_missing_patient_profile(storage, patient):
    patient = require_safe_patient_id(patient)
    if patient.startswith('emu_'):
        raise ValueError('existing_account_uid_required')
    path = f'users/{patient}'
    current = storage.get(path)
    if current is not None:
        if current.data.get('role') != 'patient' or current.data.get('status') != 'active':
            raise ValueError('existing_patient_profile_conflict')
        return 'left_existing'
    storage.commit([WriteOp(path, {'role': 'patient', 'status': 'active'}, require_absent=True)])
    return 'created_missing'


def create_missing_patient_link(storage, patient, caretaker, link):
    patient, caretaker = require_safe_patient_id(patient), require_safe_patient_id(caretaker)
    link = require_safe_document_id(link, field='linkId')
    if patient == caretaker or patient.startswith('emu_') or caretaker.startswith('emu_'):
        raise ValueError('existing_account_uids_required')
    expected = {
        f'users/{patient}': {'role': 'patient', 'status': 'active'},
        f'users/{caretaker}': {'role': 'caretaker', 'status': 'active'},
        f'relationships/{link}': {'linkId': link, 'patientId': patient, 'caretakerId': caretaker,
                                 'status': 'active', 'sourceLinkRequestId': 'operator_patient_monitoring_fixture'},
        f'patientLinkState/{patient}': {'patientId': patient, 'phase': 'linked', 'activeLinkId': link,
                                      'activeCaretakerId': caretaker, 'pendingLinkRequestId': None,
                                      'pendingUnlinkRequestId': None},
    }
    ops = []
    for path, fields in expected.items():
        current = storage.get(path)
        if current is None:
            ops.append(WriteOp(path, fields, require_absent=True))
        elif (path.startswith('users/') and any(current.data.get(key) != value for key, value in fields.items())
              or path.startswith('relationships/') and any(current.data.get(key) != fields[key]
                for key in ('linkId', 'patientId', 'caretakerId', 'status'))
              or path.startswith('patientLinkState/') and (
                  current.data.get('phase') not in ('linked', 'pending_unlink') or
                  any(current.data.get(key) != fields[key] for key in ('patientId', 'activeLinkId', 'activeCaretakerId')))):
            raise ValueError('existing_patient_link_conflict')
    if ops:
        storage.commit(ops)
    patient_link(storage, patient)
    return 'created_missing' if ops else 'left_existing'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--create-missing-emulator-link', action='store_true')
    modes.add_argument('--create-missing-emulator-patient-profile', action='store_true')
    parser.add_argument('--patient-uid', required=True)
    parser.add_argument('--caretaker-uid')
    parser.add_argument('--link-id')
    args = parser.parse_args()
    try:
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        if args.create_missing_emulator_patient_profile:
            if args.caretaker_uid is not None or args.link_id is not None:
                raise ValueError('profile_only_arguments_required')
            outcome = create_missing_patient_profile(storage, args.patient_uid)
            print(f'patient_profile_setup={outcome} storage=firestore_emulator host={host}')
            print('role_source=operator_emulator_fixture link_creation=none not_production_role_verification')
        else:
            if args.caretaker_uid is None or args.link_id is None:
                raise ValueError('caretaker_and_link_required')
            outcome = create_missing_patient_link(storage, args.patient_uid, args.caretaker_uid, args.link_id)
            print(f'patient_link_setup={outcome} storage=firestore_emulator host={host}')
            print('role_and_link_source=operator_emulator_fixture not_production_link_verification')
    except Exception:
        print('FAIL patient_link_fixture_refused')
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
