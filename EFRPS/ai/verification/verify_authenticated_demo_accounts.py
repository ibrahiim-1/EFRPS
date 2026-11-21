"""One integrated registration and Admin lifecycle rehearsal with fake Auth."""

import unittest
from datetime import datetime, timezone

from ai.runtime.records.authenticated_demo_accounts import AuthenticatedDemoAccounts
from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.demo_account_removal import AuthLogin, DemoAccountRemoval
from ai.runtime.records.production_auth_verifier import VerifiedDirectoryIdentity, VerifiedFirebaseIdentity
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp


class FakeVerifier:
    def verify(self, token):
        return VerifiedFirebaseIdentity(uid=token)

    def verify_directory(self, token):
        return VerifiedDirectoryIdentity(uid=token, email=f'{token}@example.invalid',
                                         email_verified=token != 'unverified')


class DemoAccountTests(unittest.TestCase):
    def test_verified_owner_renames_only_own_active_profile(self):
        storage = InMemoryRecordStorage()
        service = AuthenticatedDemoAccounts(storage, FakeVerifier())
        people = {'patient-a': 'patient', 'caretaker-a': 'caretaker',
                  'unverified': 'patient', 'admin': 'admin', 'hospital': 'hospital'}
        storage.commit([WriteOp(f'users/{uid}', {
            'role': role, 'status': 'active', 'displayName': 'Old name',
            'email': f'{uid}@example.invalid', 'metadata': 'keep',
        }, require_absent=True) for uid, role in people.items()])
        rename = {'action': 'update_display_name', 'displayName': '  New Name  '}
        before = storage.snapshot()
        for uid in ('unverified', 'admin', 'hospital', 'unknown'):
            self.assertEqual(service.handle(uid, rename)[0], 403)
        for invalid in (' ', 'x', 'a\nb', 'patient-a', 'x' * 101, []):
            self.assertEqual(service.handle('patient-a', {**rename, 'displayName': invalid})[0], 400)
        for field in ('email', 'uid', 'status', 'role'):
            self.assertEqual(service.handle('patient-a', {**rename, field: 'other'})[0], 400)
        self.assertEqual(storage.snapshot(), before)
        for uid in ('patient-a', 'caretaker-a'):
            status, reply = service.handle(uid, rename)
            self.assertEqual(status, 200)
            self.assertEqual(reply, service.handle(uid, {'action': 'profile'})[1])
            self.assertEqual(storage.get(f'users/{uid}').data, {
                **before[f'users/{uid}'], 'displayName': 'New Name',
            })
        directory = 'caretakerDirectory/caretaker-a'
        self.assertIsNone(storage.get(directory))  # No implicit opt-in.
        storage.commit([WriteOp(directory, {
            'caretakerId': 'caretaker-a', 'status': 'active', 'displayName': 'New Name',
            'nameKey': 'new name', 'email': 'caretaker-a@example.invalid',
            'emailSource': 'verified_id_token',
        }, require_absent=True)])
        self.assertEqual(service.handle('caretaker-a', {
            **rename, 'displayName': 'Searchable New',
        })[0], 200)
        self.assertEqual(len(storage.search_caretaker_directory('searchable')), 1)
        self.assertEqual(storage.search_caretaker_directory('new name'), [])
        stored = storage.get(directory)
        storage.commit([WriteOp(directory, {'status': 'inactive'},
                                expected_version=stored.version, merge_fields=('status',))])
        self.assertEqual(service.handle('caretaker-a', rename)[0], 200)
        self.assertEqual(storage.get(directory).data['status'], 'inactive')
        self.assertEqual(storage.get(directory).data['displayName'], 'New Name')
        self.assertEqual(storage.search_caretaker_directory('new name'), [])

        def deactivate_while_saving(_):
            storage.fail_before_commit = None
            path = 'users/patient-a'
            stored = storage.get(path)
            storage.commit([WriteOp(path, {'status': 'inactive'},
                                    expected_version=stored.version, merge_fields=('status',))])

        storage.fail_before_commit = deactivate_while_saving
        self.assertEqual(service.handle('patient-a', {**rename, 'displayName': 'Unsafe race'})[0], 409)
        self.assertEqual(storage.get('users/patient-a').data['displayName'], 'New Name')
        self.assertEqual(service.handle('patient-a', rename)[0], 403)

    def test_admin_permanent_removal_resumes_after_auth_delete_and_keeps_history(self):
        storage = InMemoryRecordStorage()
        verifier = FakeVerifier()
        storage.commit([
            WriteOp('users/admin', {'role': 'admin', 'status': 'active'}, require_absent=True),
            WriteOp('users/test-caretaker', {'role': 'caretaker', 'status': 'active',
                    'displayName': 'Caretaker A', 'email': 'placeholder@example.invalid'}, require_absent=True),
            WriteOp('patientLinkState/patient', {
                'activeCaretakerId': 'test-caretaker', 'activeLinkId': 'rel_old', 'phase': 'linked',
            }, require_absent=True),
            WriteOp('relationships/rel_old', {
                'patientId': 'patient', 'caretakerId': 'test-caretaker', 'status': 'active',
            }, require_absent=True),
            WriteOp('hospitalDemoRuns/old-case', {'assignedHospital': 'hreg-test'}, require_absent=True),
            WriteOp('hospitalDemoRegistrations/hreg-test', {
                'name': 'Old Hospital', 'status': 'pending', 'active': False, 'email': 'test@example.invalid',
            }, require_absent=True),
            WriteOp('users/test-patient', {'role': 'patient', 'status': 'inactive'}, require_absent=True),
        ])
        logins = {'test-caretaker': AuthLogin('test-caretaker@example.invalid', 1)}
        deleted = []

        def lose_delete_response(uid):
            del logins[uid]
            deleted.append(uid)
            raise RuntimeError('lost response')

        service = AuthenticatedDemoAccounts(
            storage, verifier, removal=DemoAccountRemoval(logins.get, lose_delete_response),
        )
        reader_only = AuthenticatedDemoAccounts(storage, verifier, removal=DemoAccountRemoval(logins.get))

        def request(action, role='caretaker', key='test-caretaker', **fields):
            return {'action': action, 'role': role, 'target': key, **fields}

        preview = request('preview_delete')
        self.assertEqual(service.handle('test-caretaker', preview)[0], 403)
        self.assertEqual(service.handle('admin', preview)[0], 409)
        change = {'action': 'set_status', 'uid': 'test-caretaker', 'status': 'inactive'}
        self.assertEqual(service.handle('admin', change)[0], 200)
        _, reply = reader_only.handle('admin', preview)
        self.assertFalse(reply['result']['canDelete'])
        delete = request('delete_account', confirmation=reply['result']['confirmation'])
        self.assertEqual(reader_only.handle('admin', delete)[0], 503)
        self.assertEqual(storage.get('users/test-caretaker').data['status'], 'inactive')
        self.assertEqual(service.handle('admin', {**delete, 'confirmation': '0' * 64})[0], 409)
        with self.assertRaisesRegex(RuntimeError, 'lost response'):
            service.handle('admin', delete)
        self.assertEqual(storage.get('users/test-caretaker').data['status'], 'deleting')
        self.assertEqual(service.handle('admin', {**change, 'status': 'active'})[0], 400)
        _, reply = reader_only.handle('admin', preview)
        self.assertFalse(reply['result']['hasLogin'])
        self.assertEqual(reader_only.handle('admin', {
            **delete, 'confirmation': reply['result']['confirmation'],
        })[0], 200)
        self.assertEqual(deleted, ['test-caretaker'])
        self.assertEqual(storage.get('users/test-caretaker').data, {'role': 'caretaker', 'status': 'deleted'})
        self.assertEqual(storage.get('patientLinkState/patient').data['phase'], 'free')
        self.assertEqual(storage.get('relationships/rel_old').data['status'], 'ended')

        for role, key in [('hospital', 'hreg-test'), ('patient', 'test-patient')]:
            _, reply = service.handle('admin', request('preview_delete', role, key))
            self.assertTrue(reply['result']['canDelete'])
            self.assertEqual(service.handle('admin', request(
                'delete_account', role, key, confirmation=reply['result']['confirmation'],
            ))[0], 200)
        self.assertEqual(storage.get('hospitalDemoRegistrations/hreg-test').data,
                         {'name': 'Old Hospital', 'status': 'deleted', 'active': False})
        self.assertEqual(storage.get('hospitalDemoRuns/old-case').data['assignedHospital'], 'hreg-test')
        self.assertEqual(storage.get('users/test-patient').data, {'role': 'patient', 'status': 'deleted'})

        owned = 'hospital-owner'
        _, reply = service.handle(owned, {'action': 'request_hospital', 'details': {
            'name': 'Hospital Owner Test', 'email': f'{owned}@example.invalid',
            'contact': '1234567', 'address': 'Test Street', 'latitude': 33.7, 'longitude': 73.0,
        }})
        key = reply['result']['registrationId']
        hospital = AuthenticatedHospitalAccess(storage, verifier, None, clock=lambda: datetime.now(timezone.utc))
        review = {'action': 'review', 'hospital': key, 'value': 'approved'}
        self.assertEqual(hospital.handle('admin', review)[0], 200)
        self.assertEqual(service.handle('admin', request('preview_delete', 'hospital', key))[0], 409)
        self.assertEqual(hospital.handle('admin', {
            'action': 'availability', 'hospital': key, 'value': 'inactive',
        })[0], 200)
        logins[owned] = AuthLogin(f'{owned}@example.invalid', 2)
        clean_write = AuthenticatedDemoAccounts(
            storage, verifier, removal=DemoAccountRemoval(logins.get, logins.pop),
        )
        _, reply = clean_write.handle('admin', request('preview_delete', 'hospital', key))
        self.assertEqual(reply['result']['authEmail'], f'{owned}@example.invalid')
        self.assertEqual(clean_write.handle('admin', request(
            'delete_account', 'hospital', key, confirmation=reply['result']['confirmation'],
        ))[0], 200)
        self.assertNotIn(owned, logins)
        self.assertFalse(storage.get(f'hospitalAccountBindings/{owned}').data['active'])
        self.assertEqual(storage.get(f'users/{owned}').data, {'role': 'hospital', 'status': 'deleted'})
        self.assertEqual(hospital.handle('admin', {'action': 'registrations'})[1]['result']['registrations'], [])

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
