"""Focused fake name/email directory, opt-in and stale-selection checks."""

import unittest
from unittest.mock import patch

from ai.verification import verify_authenticated_account_links as fixtures
from ai.runtime.records.authenticated_patient_monitoring import patient_link
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.production_auth_verifier import VerifiedDirectoryIdentity

P, C, OTHER = fixtures.PATIENT, fixtures.CARETAKER, fixtures.OTHER
EMAILS = {C: 'first@example.invalid', OTHER: 'second@example.invalid'}


class CaretakerSearchTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.AccountLinkTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.storage = self.fixture.storage
        self.fixture.verifier.verify_directory.side_effect = lambda token: VerifiedDirectoryIdentity(uid=token, email=EMAILS.get(token))

    def publish(self, uid=C, **fields):
        return self.fixture.request(uid, 'publish_directory', **{
            'displayName': 'Same Name', 'email': EMAILS.get(uid), **fields})

    def search(self, query='sa', uid=P):
        return self.fixture.request(uid, 'search_caretakers', query=query)

    def test_duplicate_names_keep_distinct_emails_and_selected_uid_gets_request(self):
        self.assertEqual(self.publish()[0], 200)
        self.assertEqual(self.publish(OTHER)[0], 200)
        status, reply = self.search('  SAME  ')
        self.assertEqual(status, 200)
        rows = reply['result']['items']
        self.assertEqual([row['displayName'] for row in rows], ['Same Name', 'Same Name'])
        self.assertEqual({row['email'] for row in rows}, set(EMAILS.values()))
        selected = next(row for row in rows if row['email'] == EMAILS[OTHER])
        status, reply = self.fixture.request(action='request', caretakerUid=selected['caretakerUid'], directoryRevision=selected['revision'])
        self.assertEqual(status, 200)
        key = reply['result']['patientState']['requestId']
        self.assertEqual(self.storage.get(f'linkRequests/{key}').data['caretakerId'], OTHER)
        self.assertEqual(self.fixture.request(OTHER, 'accept', requestId=key)[0], 200)
        self.assertEqual(patient_link(self.storage, P)[:2], (OTHER, 'rel_' + key))

    def test_only_owner_publishes_matching_verified_email_and_patient_search_role_is_required(self):
        self.assertEqual(self.publish(email='spoofed@example.invalid')[0], 403)
        self.assertIsNone(self.storage.get(f'caretakerDirectory/{C}'))
        self.assertEqual(self.publish(uid=P, email='patient@example.invalid')[0], 403)
        self.assertEqual(self.search(uid=C)[0], 403)
        self.assertEqual(self.search('x')[0], 400)
        self.assertEqual(self.fixture.request(P, 'search_caretakers', query='sa', ownerUid=OTHER)[0], 400)
        self.fixture.verifier.verify_directory.side_effect = lambda token: VerifiedDirectoryIdentity(uid=token, email=None)
        self.assertEqual(self.publish()[0], 403)

    def test_hidden_disabled_or_unpublished_entries_are_excluded_and_stale_selection_cannot_send(self):
        self.assertEqual(self.publish()[0], 200)
        row = self.search()[1]['result']['items'][0]
        self.assertEqual(self.fixture.request(C, 'hide_directory')[0], 200)
        self.assertEqual(self.search()[1]['result']['items'], [])
        self.assertEqual(self.fixture.request(action='request', caretakerUid=C, directoryRevision=row['revision'])[0], 409)
        self.assertEqual(self.storage.list_documents('linkRequests'), [])
        self.assertEqual(self.publish()[0], 200)
        profile = self.storage.get(f'users/{C}').data
        self.fixture.put(f'users/{C}', {**profile, 'status': 'disabled'})
        self.assertEqual(self.search()[1]['result']['items'], [])
        self.fixture.put(f'users/{C}', profile)
        self.fixture.put(f'caretakerDirectory/{OTHER}', {'caretakerId': OTHER, 'status': 'active',
            'displayName': 'Same Name', 'nameKey': 'same name'})
        self.assertEqual(len(self.search()[1]['result']['items']), 1)  # Legacy name-only entry does not leak a profile email.

    def test_read_only_search_preserves_metadata_and_racing_hide_discards_reply(self):
        path = f'caretakerDirectory/{C}'
        created = self.fixture.clock.now()
        self.fixture.put(path, {'caretakerId': C, 'displayName': 'Old Name', 'nameKey': 'old name',
                               'status': 'active', 'createdAt': created, 'syntheticMetadata': 'preserved'})
        self.assertEqual(self.publish()[0], 200)
        self.assertEqual(self.storage.get(path).data['createdAt'], created)
        self.assertEqual(self.storage.get(path).data['syntheticMetadata'], 'preserved')
        before = self.storage.snapshot()
        with patch.object(self.storage, 'commit', side_effect=AssertionError('Search cannot write')):
            self.assertEqual(len(self.search()[1]['result']['items']), 1)
        self.assertEqual(self.storage.snapshot(), before)
        original = self.storage.search_caretaker_directory
        def hidden(prefix):
            rows = original(prefix)
            self.fixture.put(path, {**self.storage.get(path).data, 'status': 'inactive'})
            return rows
        with patch.object(self.storage, 'search_caretaker_directory', hidden):
            status, reply = self.search()
        self.assertEqual(status, 409)
        self.assertNotIn('result', reply)

    def test_directory_query_is_prefix_filtered_and_bounded(self):
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as call:
            self.assertEqual(adapter.search_caretaker_directory('same'), [])
            query = call.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['from'], [{'collectionId': 'caretakerDirectory'}])
            self.assertEqual(query['limit'], 20)
            filters = query['where']['compositeFilter']['filters']
            self.assertEqual(filters[-2]['fieldFilter']['value'], {'stringValue': 'same'})
            self.assertEqual(filters[-1]['fieldFilter']['value'], {'stringValue': 'same\uf8ff'})
        with patch.object(adapter, '_request', return_value=(200, [{'document': {'name': 'foreign/resource', 'updateTime': 'v'}}])):
            with self.assertRaises(ValueError):
                adapter.search_caretaker_directory('same')


if __name__ == '__main__':
    unittest.main()
