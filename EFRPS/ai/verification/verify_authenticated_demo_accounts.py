"""One integrated registration and Admin lifecycle rehearsal with fake Auth."""

import unittest
from datetime import datetime, timezone

from ai.runtime.records.authenticated_demo_accounts import AuthenticatedDemoAccounts
from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.production_auth_verifier import VerifiedDirectoryIdentity, VerifiedFirebaseIdentity
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp


class FakeVerifier:
    def verify(self, token):
        return VerifiedFirebaseIdentity(uid=token)

    def verify_directory(self, token):
        return VerifiedDirectoryIdentity(uid=token, email=f'{token}@example.invalid',
                                         email_verified=token != 'unverified')


class DemoAccountTests(unittest.TestCase):
    def test_registration_approval_access_deactivation_and_archive(self):
        storage = InMemoryRecordStorage()
        storage.commit([WriteOp('users/admin', {'role': 'admin', 'status': 'active'}, require_absent=True)])
        verifier = FakeVerifier()
        accounts = AuthenticatedDemoAccounts(storage, verifier)
        hospital = AuthenticatedHospitalAccess(
            storage, verifier, None, clock=lambda: datetime.now(timezone.utc),
        )
        self.assertEqual(accounts.handle('unverified', {
            'action': 'enroll', 'role': 'patient', 'displayName': 'Unverified',
        })[0], 403)
        for uid, role in (('new-patient', 'patient'), ('new-caretaker', 'caretaker')):
            request = {'action': 'enroll', 'role': role, 'displayName': 'New ' + role}
            self.assertEqual(accounts.handle(uid, request)[0], 200)
            self.assertEqual(accounts.handle(uid, request)[0], 200)
            self.assertEqual(accounts.handle(uid, {**request, 'role': 'admin'})[0], 400)
            self.assertEqual(accounts.handle(uid, {'action': 'accounts', 'role': role})[0], 403)
            status, listing = accounts.handle('admin', {'action': 'accounts', 'role': role})
            self.assertEqual(status, 200)
            self.assertEqual([row['uid'] for row in listing['result']['accounts']], [uid])
            self.assertEqual(accounts.handle(uid, {'action': 'set_status', 'uid': uid, 'status': 'inactive'})[0], 403)
            for state in ('inactive', 'active'):
                self.assertEqual(accounts.handle('admin', {
                    'action': 'set_status', 'uid': uid, 'status': state,
                })[0], 200)
                _, reply = accounts.handle(uid, {'action': 'profile'})
                self.assertEqual(reply['result']['profile']['status'], state)

        uid = 'new-hospital'
        request = {'action': 'request_hospital', 'details': {
            'name': 'New Hospital', 'email': f'{uid}@example.invalid',
            'contact': '1234567', 'address': 'Test Street', 'latitude': 33.7, 'longitude': 73.0,
        }}
        wrong_email = {**request, 'details': {**request['details'], 'email': 'other@example.invalid'}}
        self.assertEqual(accounts.handle(uid, wrong_email)[0], 400)
        status, reply = accounts.handle(uid, request)
        self.assertEqual(status, 200)
        hospital_id = reply['result']['registrationId']
        self.assertEqual(accounts.handle(uid, request), (status, reply))
        registration = f'hospitalDemoRegistrations/{hospital_id}'
        self.assertFalse(storage.get(registration).data['active'])
        self.assertEqual(hospital.handle(uid, {'action': 'session'})[0], 403)
        review = {'action': 'review', 'hospital': hospital_id, 'value': 'approved'}
        self.assertEqual(hospital.handle(uid, review)[0], 403)
        self.assertEqual(hospital.handle('admin', review)[0], 200)
        self.assertEqual(hospital.handle(uid, {'action': 'session'})[1]['hospitalId'], hospital_id)
        update = {'action': 'availability', 'hospital': hospital_id}
        self.assertEqual(hospital.handle('admin', {**update, 'value': 'archive'})[0], 409)
        self.assertEqual(hospital.handle('admin', {**update, 'value': 'inactive'})[0], 200)
        self.assertEqual(hospital.handle(uid, {'action': 'session'})[0], 403)
        self.assertEqual(hospital.handle('admin', {**update, 'value': 'archive'})[0], 200)
        self.assertTrue(storage.get(registration).data['archived'])
        self.assertEqual(hospital.handle('admin', {**update, 'value': 'active'})[0], 409)
        self.assertEqual(hospital.handle('admin', {**update, 'value': 'restore'})[0], 200)
        self.assertFalse(storage.get(registration).data['active'])
        self.assertEqual(hospital.handle('admin', {**update, 'value': 'active'})[0], 200)
        self.assertEqual(hospital.handle(uid, {'action': 'session'})[0], 200)
