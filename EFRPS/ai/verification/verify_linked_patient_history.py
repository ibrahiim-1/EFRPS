"""Focused exact-link history authorization; real processor, fake identity/storage."""

from datetime import timedelta
import unittest
from tempfile import TemporaryDirectory
from unittest.mock import patch

from ai.verification import verify_authenticated_account_links as fixtures
from ai.runtime.records.authenticated_patient_monitoring import AuthenticatedPatientMonitoring
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow
from ai.runtime.records.linked_patient_history import LinkedPatientHistory
from ai.verification.shared_emergency_demo import prepare_shared_run

P, C, OTHER = fixtures.PATIENT, fixtures.CARETAKER, fixtures.OTHER


class LinkedHistoryTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.AccountLinkTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.storage, self.clock = self.fixture.storage, self.fixture.clock
        self.link = 'rel_' + self.fixture.approve()
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        manifest = prepare_shared_run(self.storage, uid=C, clock=self.clock, state_root=temporary.name,
            run_id='a' * 32, patient_uid=P, locked_monitoring=True)
        self.fall = manifest['fallDocumentId']
        self.patient_api = AuthenticatedPatientMonitoring(self.storage, self.fixture.verifier, clock=self.clock.now)
        fix = {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 10}
        self.assertEqual(self.patient_api.handle(P, {'action': 'monitoring_ready', 'runId': 'a' * 32, 'location': fix})[0], 200)
        stored_run_workflow(self.storage, 'a' * 32, clock=self.clock.now).trigger_monitoring_fall()
        run_path = 'hospitalDemoRuns/' + 'a' * 32
        data = self.storage.get(run_path).data
        self.stamp = '2026-11-10T16:00:03.000000Z'
        self.fixture.put('hospitalDemoRegistrations/hreg-linked-history', {'name': 'Linked History Hospital'})
        self.fixture.put(run_path, {**data, 'assignedHospital': 'hreg-linked-history', 'patientLocation': fix,
            'acknowledgedAt': '2026-11-10T16:00:01.000000Z', 'preparingAt': '2026-11-10T16:00:02.000000Z',
            'dispatchedAt': self.stamp, 'dispatch': {'candidates': ['hreg-linked-history'], 'noResponse': [], 'deadline': None},
            'responseHistory': [{'hospitalId': 'hreg-linked-history', 'status': 'ambulance_dispatched', 'recordedAt': self.stamp}]})

    def request(self, detail=False, uid=C, **changes):
        body = {'action': 'patient_history' if detail else 'patient_recent', 'patientUid': P, 'linkId': self.link}
        if detail:
            body['fallDocumentId'] = self.fall
        return self.fixture.service.handle(uid, {**body, **changes})

    def unlink(self):
        status, reply = self.fixture.request(action='request_unlink', linkId=self.link)
        self.assertEqual(status, 200)
        return reply['result']['patientState']['requestId']

    def test_wearable_history_accumulates_once_scores_mobility_and_scopes_caretaker(self):
        from ai.runtime.records.wearable_activity import activity_writes
        now = self.clock.now()
        end = now.replace(tzinfo=None)
        for offset in (3, 2, 1, 0):
            stop = end - timedelta(days=offset)
            start = stop - timedelta(hours=4)
            rows = [(start, stop, 'WALKING' if offset else 'SITTING')]
            ops = activity_writes(self.storage, P, self.link, rows)
            self.storage.commit(ops)
            self.assertEqual(activity_writes(self.storage, P, self.link, rows), [])
        self.storage.commit(activity_writes(self.storage, P, self.link, dismissal=now))
        patient = self.patient_api.handle(P, {'action': 'activity_risk'})[1]['result']
        self.assertEqual((patient['score'], patient['validBaselineDays'], patient['dismissed24h']), (23, 3, 1))
        self.assertEqual(patient['history'][-1]['seconds'], {'SITTING': 14400})
        self.assertEqual(patient['history'][-1]['score'], patient['score'])
        self.assertIsNone(patient['history'][0]['score'])
        action = 'patient_activity_risk'
        status, linked = self.request(action=action)
        self.assertEqual(status, 200)
        self.assertEqual(linked['result'], {**patient, 'linkId': self.link})
        self.assertEqual(self.request(uid=OTHER, action=action)[0], 403)
        previous = self.link
        self.fixture.request(C, 'approve_unlink', requestId=self.unlink())
        self.assertEqual(self.request(action=action)[0], 403)
        self.link = 'rel_' + self.fixture.approve()
        self.assertNotEqual(previous, self.link)
        self.assertIsNone(self.request(action=action)[1]['result']['score'])

    def test_exact_link_reopens_incident_and_latest_hospital_response_without_any_write(self):
        before = self.storage.snapshot()
        with patch.object(self.storage, 'commit', side_effect=AssertionError('History cannot mutate')):
            status, reply = self.request()
            self.assertEqual(status, 200)
            self.assertEqual(reply['ownerUid'], C)
            self.assertEqual(reply['result']['history']['items'][0]['fallDocumentId'], self.fall)
            self.assertEqual(reply['result']['linkId'], self.link)
            status, detail = self.request(detail=True)
            self.assertEqual(status, 200)
            hospital = detail['result']['history']['hospital']
            self.assertEqual(hospital['assignedHospital']['name'], 'Linked History Hospital')
            self.assertEqual(hospital['latestResponse']['status'], 'ambulance_dispatched')
            self.assertEqual(hospital['dispatchedAt'], self.stamp)
            self.assertNotIn('latitude', str(detail))
            old = self.fixture.service
            self.fixture.service = type(old)(self.storage, self.fixture.verifier, clock=self.clock.now)
            self.assertEqual(self.request(detail=True), (status, detail))
        self.assertEqual(self.storage.snapshot(), before)

    def test_other_account_owner_override_patient_or_link_selector_never_grants_access(self):
        self.assertEqual(self.request(uid=OTHER)[0], 403)
        self.assertEqual(self.request(uid=P)[0], 403)
        self.assertEqual(self.request(ownerUid=C)[0], 400)
        self.assertEqual(self.request(patientUid='other-patient')[0], 403)
        self.assertEqual(self.request(linkId='rel-unknown')[0], 403)
        self.assertEqual(self.request(detail=True, fallDocumentId='b' * 64)[0], 403)

    def test_same_caretaker_relinked_with_new_link_cannot_read_original_link_history(self):
        unlink = self.unlink()
        self.assertEqual(self.fixture.request(C, 'approve_unlink', requestId=unlink)[0], 200)
        new_key = self.fixture.approve()
        self.link = 'rel_' + new_key
        self.assertEqual(self.request()[1]['result']['history']['items'], [])
        self.assertEqual(self.request(detail=True)[0], 403)
        self.assertEqual(self.patient_api.handle(P, {'action': 'read_history', 'fallDocumentId': self.fall})[0], 200)

    def test_unlink_approval_revokes_both_reads_but_patient_history_remains(self):
        key = self.unlink()
        self.assertEqual(self.request(detail=True)[0], 200)  # Pending unlink still authorizes the original link.
        self.assertEqual(self.fixture.request(C, 'approve_unlink', requestId=key)[0], 200)
        self.assertEqual(self.request()[0], 403)
        self.assertEqual(self.request(detail=True)[0], 403)
        self.assertEqual(self.patient_api.handle(P, {'action': 'read_history', 'fallDocumentId': self.fall})[0], 200)

    def test_revocation_during_history_read_discards_reply_and_altered_alert_is_denied(self):
        original = LinkedPatientHistory.recent
        def revoked(history, patient):
            result = original(history, patient)
            path = f'relationships/{self.link}'
            self.fixture.put(path, {**self.storage.get(path).data, 'status': 'ended'})
            return result
        with patch.object(LinkedPatientHistory, 'recent', revoked):
            status, reply = self.request()
        self.assertEqual(status, 409)
        self.assertNotIn('result', reply)
        path = f'relationships/{self.link}'
        self.fixture.put(path, {**self.storage.get(path).data, 'status': 'active'})
        alert = f'relationships/{self.link}/emergencyAlerts/{self.fall}'
        self.fixture.put(alert, {**self.storage.get(alert).data, 'patientId': 'other-patient'})
        self.assertEqual(self.request(detail=True)[0], 403)
        self.assertEqual(self.request()[1]['result']['history']['items'], [])


if __name__ == '__main__':
    unittest.main()
