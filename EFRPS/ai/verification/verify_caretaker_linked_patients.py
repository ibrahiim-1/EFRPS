"""Focused read-only owner-scoped active linked-Patient list checks."""

import unittest
from unittest.mock import patch

from ai.verification import verify_authenticated_account_links as fixtures
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage

P, C, OTHER = fixtures.PATIENT, fixtures.CARETAKER, fixtures.OTHER


class LinkedPatientTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.AccountLinkTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.storage = self.fixture.storage

    def rows(self, uid=C):
        status, reply = self.fixture.request(uid)
        self.assertEqual(status, 200)
        return reply['result']['linkedPatients']

    def activate(self):
        self.link = 'rel_' + self.fixture.approve()

    def test_accepted_patient_visible_after_service_restart_without_any_write(self):
        self.activate()
        before = self.storage.snapshot()
        expected = [{'patientUid': P, 'patientName': P, 'caretakerUid': C, 'linkId': self.link, 'phase': 'linked'}]
        with patch.object(self.storage, 'commit', side_effect=AssertionError('List must not mutate')):
            self.assertEqual(self.rows(), expected)
            previous = self.fixture.service
            self.fixture.service = type(previous)(self.storage, self.fixture.verifier, clock=self.fixture.clock.now)
            self.assertEqual(self.rows(), expected)
        self.assertEqual(self.storage.snapshot(), before)

    def test_pending_link_hidden_pending_unlink_retained_and_approval_removes_patient(self):
        key = self.fixture.pending()
        self.assertEqual(self.rows(), [])
        accepted = self.fixture.request(C, 'accept', requestId=key)
        self.assertEqual(accepted[1]['result']['linkedPatients'][0]['patientUid'], P)
        link = 'rel_' + key
        for approve in (False, True):
            status, reply = self.fixture.request(action='request_unlink', linkId=link)
            self.assertEqual(status, 200)
            unlink = reply['result']['patientState']['requestId']
            self.assertEqual(self.rows()[0]['phase'], 'pending_unlink')
            status, reply = self.fixture.request(C, 'approve_unlink' if approve else 'reject_unlink', requestId=unlink)
            self.assertEqual(status, 200)
            rows = reply['result']['linkedPatients']
            self.assertEqual(rows, [] if approve else [
                {'patientUid': P, 'patientName': P, 'caretakerUid': C, 'linkId': link, 'phase': 'linked'}])

    def test_wrong_caretaker_disabled_profile_stale_state_and_missing_approval_are_excluded(self):
        self.activate()
        self.assertEqual(self.rows(OTHER), [])
        self.assertEqual(self.rows(P), [])
        self.assertEqual(self.fixture.request(C, ownerUid=OTHER)[0], 400)
        changes = [
            (f'users/{P}', {'status': 'disabled'}),
            (f'patientLinkState/{P}', {'activeLinkId': 'rel-stale'}),
            (f'linkRequests/{self.link.removeprefix("rel_")}', {'status': 'pending'}),
            (f'relationships/{self.link}', {'status': 'ended'}),
        ]
        for path, fields in changes:
            original = self.storage.get(path).data
            self.fixture.put(path, {**original, **fields})
            self.assertEqual(self.rows(), [])
            self.fixture.put(path, original)
        self.fixture.put(f'users/{C}', {'role': 'caretaker', 'status': 'disabled'})
        self.assertEqual(self.fixture.request(C)[0], 403)

    def test_relation_change_before_reply_discards_the_patient_list(self):
        from ai.runtime.records import authenticated_account_links as module
        self.activate()
        original = module.patient_link
        def revoked(*args):
            result = original(*args)
            path = f'relationships/{self.link}'
            self.fixture.put(path, {**self.storage.get(path).data, 'status': 'ended'})
            return result
        with patch.object(module, 'patient_link', revoked):
            status, reply = self.fixture.request(C)
        self.assertEqual(status, 409)
        self.assertNotIn('result', reply)

    def test_candidate_query_is_bounded_and_filtered_by_exact_verified_owner(self):
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as call:
            self.assertEqual(adapter.active_caretaker_relationships(C), [])
            query = call.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['from'], [{'collectionId': 'relationships'}])
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['orderBy'][0]['field']['fieldPath'], '__name__')
            filters = query['where']['compositeFilter']['filters']
            self.assertEqual(filters[0]['fieldFilter']['value'], {'stringValue': C})
            self.assertEqual(filters[1]['fieldFilter']['value'], {'stringValue': 'active'})
        with patch.object(adapter, '_request', return_value=(200, [{'document': {'name': 'foreign/resource', 'updateTime': 'v'}}])):
            with self.assertRaises(ValueError):
                adapter.active_caretaker_relationships(C)
        for index in range(21):
            link = f'rel-bound-{index:02}'
            self.fixture.put(f'relationships/{link}', {'linkId': link, 'patientId': 'candidate-patient',
                                                     'caretakerId': C, 'status': 'active'})
        self.assertEqual(len(self.storage.active_caretaker_relationships(C)), 20)


if __name__ == '__main__':
    unittest.main()
