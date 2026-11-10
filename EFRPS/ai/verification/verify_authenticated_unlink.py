"""Focused fake unlink approval, revocation, race and historical-data checks."""

import unittest
from tempfile import TemporaryDirectory
from unittest.mock import patch

from ai.verification import verify_authenticated_account_links as fixtures
from ai.runtime.records.authenticated_patient_monitoring import AuthenticatedPatientMonitoring, patient_link
from ai.runtime.records.caretaker_emergency_alert_push import locked_relationship_still_authorizes
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.hospital_demo_directory import HospitalDemoDirectory
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow
from ai.verification.setup_patient_monitoring import create_missing_patient_link
from ai.verification.shared_emergency_demo import prepare_shared_run

P, C, OTHER = fixtures.PATIENT, fixtures.CARETAKER, fixtures.OTHER
FIX = {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 10}


class UnlinkTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.AccountLinkTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.storage, self.clock = self.fixture.storage, self.fixture.clock
        self.api = AuthenticatedPatientMonitoring(self.storage, self.fixture.verifier, clock=self.clock.now)

    def activate(self):
        self.link = 'rel_' + self.fixture.approve()

    def pending(self):
        link = patient_link(self.storage, P)[1]
        status, reply = self.fixture.request(action='request_unlink', linkId=link)
        self.assertEqual(status, 200)
        return reply['result']['patientState']['requestId']

    def decide(self, key, approved=True, uid=C):
        return self.fixture.request(uid, 'approve_unlink' if approved else 'reject_unlink', requestId=key)

    def test_approval_disables_exact_monitoring_and_preserves_saved_incident_and_hospital_history(self):
        self.activate()
        with TemporaryDirectory() as root:
            directory = HospitalDemoDirectory(self.storage)
            directory.submit('hreg-unlink-near', {'name': 'Unlink history hospital', 'email': 'hospital@example.invalid',
                'contact': '00000000000', 'address': 'Synthetic address', 'latitude': 33.71, 'longitude': 73.05})
            directory.update('hreg-unlink-near', 'review', 'approved')
            manifest = prepare_shared_run(self.storage, uid=C, clock=self.clock, state_root=root,
                run_id='f' * 32, patient_uid=P, locked_monitoring=True)
            body = {'action': 'monitoring_ready', 'runId': 'f' * 32, 'location': FIX}
            self.assertEqual(self.api.handle(P, body)[0], 200)
            workflow = stored_run_workflow(self.storage, 'f' * 32, clock=self.clock.now)
            workflow.trigger_monitoring_fall()
            self.assertEqual(self.api.handle(P, {**body, 'action': 'monitoring_location'})[0], 200)
            for action in ('acknowledge', 'ambulance_dispatched'):
                workflow.execute(actor='hreg-unlink-near', action=action, run_id='f' * 32)
            read = {'action': 'read_history', 'fallDocumentId': manifest['fallDocumentId']}
            before = self.api.handle(P, read)
            self.assertEqual(before[0], 200)
            self.assertIsNotNone(before[1]['result']['hospital']['dispatchedAt'])
            saved = {path: data for path, data in self.storage.snapshot().items()
                     if path.startswith(f'patients/{P}/') or path == workflow.path}
            key = self.pending()
            self.assertEqual(self.pending(), key)
            self.assertEqual(len(self.storage.list_documents('unlinkRequests')), 1)
            self.assertEqual(self.api.handle(P, {'action': 'session'})[0], 200)  # Pending unlink remains authorized.
            self.assertEqual(self.decide(key)[0], 200)
            self.assertFalse(self.storage.get(f'patientMonitoringBindings/{P}').data['active'])
            self.assertEqual(self.storage.get(f'relationships/{self.link}').data['status'], 'ended')
            self.assertEqual(self.api.handle(P, {'action': 'session'})[0], 403)
            self.assertEqual(self.api.handle(P, body)[0], 403)
            self.assertFalse(locked_relationship_still_authorizes(self.storage, patient_id=P, caretaker_id=C, link_id=self.link))
            self.assertEqual(self.api.handle(P, read), before)
            self.assertEqual(self.api.handle(P, {'action': 'recent'})[1]['result']['items'][0]['fallDocumentId'], manifest['fallDocumentId'])
            for path, data in saved.items():
                self.assertEqual(self.storage.get(path).data, data)

    def test_rejection_keeps_link_and_monitoring_authority(self):
        self.activate()
        key = self.pending()
        metadata = self.storage.get(f'relationships/{self.link}').data
        self.assertEqual(self.decide(key, approved=False)[0], 200)
        self.assertEqual(patient_link(self.storage, P)[:2], (C, self.link))
        self.assertEqual(self.storage.get(f'patientLinkState/{P}').data['phase'], 'linked')
        self.assertEqual(self.storage.get(f'relationships/{self.link}').data, metadata)
        self.assertEqual(self.decide(key)[0], 409)

    def test_wrong_caretaker_role_and_owner_override_never_end_link(self):
        self.activate()
        key = self.pending()
        before = self.storage.snapshot()
        self.assertEqual(self.fixture.request(OTHER)[1]['result']['unlinkRequests'], [])
        self.assertEqual(self.decide(key, uid=OTHER)[0], 403)
        self.assertEqual(self.decide(key, uid=P)[0], 403)
        self.assertEqual(self.fixture.request(C, 'request_unlink', linkId=self.link)[0], 403)
        self.assertEqual(self.fixture.request(action='request_unlink', linkId='other-link')[0], 409)
        self.assertEqual(self.fixture.request(action='request_unlink', linkId=self.link, ownerUid='other')[0], 400)
        self.assertEqual(self.storage.snapshot(), before)

    def test_racing_binding_change_cancels_entire_approval(self):
        self.activate()
        path = f'patientMonitoringBindings/{P}'
        original = {'schemaVersion': 1, 'ownerUid': P, 'linkId': self.link, 'runId': 'e' * 32, 'active': True}
        self.fixture.put(path, original)
        key = self.pending()
        def rebind(_ops):
            self.storage.fail_before_commit = None
            self.fixture.put(path, {**original, 'runId': 'd' * 32})
        self.storage.fail_before_commit = rebind
        self.assertEqual(self.decide(key)[0], 409)
        self.assertEqual(self.storage.get(f'unlinkRequests/{key}').data['status'], 'pending')
        self.assertEqual(self.storage.get(f'relationships/{self.link}').data['status'], 'active')
        self.assertEqual(self.storage.get(f'patientLinkState/{P}').data['phase'], 'pending_unlink')
        self.assertTrue(self.storage.get(path).data['active'])

    def test_approval_replay_cannot_end_a_later_link_or_binding(self):
        self.activate()
        key = self.pending()
        self.assertEqual(self.decide(key)[0], 200)
        status, reply = self.fixture.request(action='request', caretakerUid=OTHER)
        self.assertEqual(status, 200)
        new_key = reply['result']['patientState']['requestId']
        self.assertEqual(self.fixture.request(OTHER, 'accept', requestId=new_key)[0], 200)
        new_link = 'rel_' + new_key
        self.fixture.put(f'patientMonitoringBindings/{P}', {'schemaVersion': 1, 'ownerUid': P,
                         'linkId': new_link, 'runId': 'b' * 32, 'active': True})
        before = self.storage.snapshot()
        self.assertEqual(self.decide(key)[0], 200)
        self.assertEqual(self.storage.snapshot(), before)
        self.assertEqual(patient_link(self.storage, P)[:2], (OTHER, new_link))

    def test_legacy_operator_link_can_unlink_and_query_is_owner_scoped(self):
        create_missing_patient_link(self.storage, P, C, 'rel-legacy-unlink')
        key = self.pending()
        rows = self.fixture.request(C)[1]['result']['unlinkRequests']
        self.assertEqual(rows[0]['linkId'], 'rel-legacy-unlink')
        self.assertEqual(self.decide(key)[0], 200)
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as call:
            self.assertEqual(adapter.pending_caretaker_unlink_requests(C), [])
            query = call.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['from'], [{'collectionId': 'unlinkRequests'}])
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['where']['compositeFilter']['filters'][0]['fieldFilter']['value'], {'stringValue': C})


if __name__ == '__main__':
    unittest.main()
