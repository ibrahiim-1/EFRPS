"""One real frozen-model recording, reused for concise fake app-session checks."""

import copy
import json
import socket
import unittest
from datetime import timedelta
from types import SimpleNamespace
from unittest.mock import Mock, patch

from ai.verification import verify_patient_session_preparation as fixtures
from ai.verification.patient_session_worker import PatientSessionWorker, main
from ai.verification.recorded_session_event import load_recorded_event, evidence_path, RECORDED_SOURCE
from ai.verification.family_email_demo import build_test_message
from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.hospital_demo_directory import HospitalDemoDirectory, HospitalDemoRefused
from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration

P, C = fixtures.P, fixtures.C
FIX = fixtures.fixture.FIX


class RecordedPatientSessionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Genuine raw recording + on-disk model, once. No fake interpreter or synthetic event.
        # Block connections without replacing socket's class during TensorFlow import.
        with (patch.object(socket.socket, 'connect', side_effect=AssertionError('Offline model check')),
              patch.object(socket.socket, 'connect_ex', side_effect=AssertionError('Offline model check'))):
            cls.recorded = load_recorded_event(P)

    def setUp(self):
        self.base = fixtures.SessionPreparationTests()
        self.base.setUp()
        self.addCleanup(self.base.doCleanups)
        self.storage, self.clock = self.base.storage, self.base.clock
        self.messages = []
        # Reuse a deep copy of the genuinely inferred event for independent guard tests.
        self.loader = patch('ai.verification.patient_session_worker.load_recorded_event',
                            side_effect=lambda owner: copy.deepcopy(self.recorded) if owner == P else None)
        self.load = self.loader.start()
        self.addCleanup(self.loader.stop)
        self.worker = self.new_worker()

    def new_worker(self, recorded=True):
        def mail(address, incident):
            self.messages.append(build_test_message('sender@example.invalid', address, incident_id=incident))
        return PatientSessionWorker(self.storage, clock=self.clock, state_root=self.base.f.root,
            delivery='fake', push_factory=lambda: (self.base.fcm, self.base.fcm.post),
            email_factory=lambda: mail, recorded_replay=recorded)

    def prepare(self):
        run = self.base.call()[1]['result']['runId']
        self.worker.tick()
        self.assertEqual(self.base.job()['status'], 'ready')
        return run

    def hospital(self, uid, hospital):
        self.base.f.put(f'users/{uid}', {'role': 'hospital', 'status': 'active'})
        self.base.f.put(f'hospitalAccountBindings/{uid}', {'schemaVersion': 1, 'ownerUid': uid,
            'hospitalId': hospital, 'active': True})
        return AuthenticatedHospitalAccess(self.storage, self.base.f.verifier, None, clock=self.clock.now)

    def test_recorded_event_auto_releases_same_app_incident_to_fake_push_email_and_hospital(self):
        upsert_android_device_registration(self.storage, project_id='efrps-development-35b58', owner_uid=C,
            installation_id='recorded-session-install', registration_token='synthetic-recorded-session-token',
            android_app_id='com.example.efrps_mobile', now=self.clock.now())
        self.base.f.put(f'users/{P}/familyEmailContacts/primary',
                       {'patientId': P, 'email': 'family@example.invalid', 'enabled': True})
        directory = HospitalDemoDirectory(self.storage)
        for key, lat in (('hreg-replay-near', 33.71), ('hreg-replay-far', 33.74)):
            directory.submit(key, {'name': key, 'email': 'hospital@example.invalid', 'contact': '00000000000',
                'address': 'Synthetic hospital', 'latitude': lat, 'longitude': 73.05})
            directory.update(key, 'review', 'approved')
        run = self.prepare()
        proof = self.storage.get(evidence_path(run)).data
        incident = proof['fallDocumentId']
        self.assertEqual(proof['identity']['sample_id'], 'sisfall_F01_SE06_R01_complete')
        self.assertEqual(proof['evidenceKind'], 'real_model_recorded_sensor_replay')
        self.assertEqual(self.base.call()[1]['result']['runId'], run)
        self.assertEqual(self.base.call('session')[1]['result']['eventSource'], RECORDED_SOURCE)
        self.worker.tick()
        self.assertEqual(self.base.fcm.payloads, [])
        self.assertEqual(self.base.call('recent')[1]['result']['items'], [])
        self.assertEqual(self.base.call('monitoring_ready', runId=run, location=FIX)[0], 200)
        self.clock.advance(timedelta(seconds=9))
        self.worker.tick()
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data['monitoring']['status'], 'ready')
        self.assertEqual(self.messages, [])
        self.clock.advance(timedelta(seconds=2))
        self.worker.tick()  # No operator trigger: release only the saved recorded event.
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data['monitoring']['status'], 'triggered')
        self.assertEqual(self.base.call('monitoring_location', runId=run, location=FIX)[0], 200)
        self.worker.tick()
        self.worker.tick()
        self.assertEqual([row['fallDocumentId'] for row in self.base.fcm.payloads], [incident])
        self.assertEqual(len(self.messages), 1)
        mail_ids = [line.removeprefix('Incident ID: ') for line in self.messages[0].get_content().splitlines()
                    if line.startswith('Incident ID: ')]
        self.assertEqual(mail_ids, [incident])
        near = self.hospital('near-login', 'hreg-replay-near')
        far = self.hospital('far-login', 'hreg-replay-far')
        assigned = near.handle('near-login', {'action': 'cases'})[1]['result']['cases'][0]['incidentId']
        self.assertEqual(assigned, incident)
        self.assertEqual(far.handle('far-login', {'action': 'view_case', 'runId': run})[0], 403)
        for action in ('acknowledge', 'prepare', 'ambulance_dispatched'):
            self.assertEqual(near.handle('near-login', {'action': action, 'runId': run})[0], 200)
        saved = self.base.call('read_history', fallDocumentId=incident)[1]['result']
        self.assertEqual(saved['fallDocumentId'], incident)
        self.assertEqual(self.load.call_count, 1)
        self.assertEqual(len(self.storage.list_documents(f'patients/{P}/fallEvents')), 1)
        print('recorded_app_session=' + json.dumps({'incident_id': incident, 'push_id': incident,
            'email_id': mail_ids[0], 'hospital_id': assigned, 'samples': proof['processedSamples'],
            'sisfall_windows': proof['inferredWindows']['sisfall'], 'event_id': proof['runtimeEventId'],
            'delivery': 'fake', 'storage': 'in_memory', 'response': proof['response']}))

    def test_restart_uses_saved_recorded_evidence_and_never_regenerates_or_sends_twice(self):
        run = self.prepare()
        original = self.storage.get(evidence_path(run)).data
        self.assertEqual(self.base.call('monitoring_ready', runId=run, location=FIX)[0], 200)
        self.clock.advance(timedelta(seconds=16))
        self.assertEqual(self.base.call('session')[0], 409)
        self.load.side_effect = AssertionError('A prepared run must not be inferred again')
        self.new_worker(recorded=False).tick()
        self.assertEqual(self.base.call('session')[0], 409)  # A manual worker cannot relabel it.
        resumed = self.new_worker()
        resumed.tick()
        resumed.tick()
        self.assertEqual(self.base.call('session')[0], 200)
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data['monitoring']['status'], 'triggered')
        self.assertEqual(self.storage.get(evidence_path(run)).data, original)
        self.assertEqual(self.load.call_count, 1)
        self.assertEqual(len(self.storage.list_documents(f'patients/{P}/fallEvents')), 1)

    def test_missing_or_absent_model_event_never_falls_back_and_live_mode_is_refused(self):
        self.load.side_effect = FileNotFoundError('Missing recorded/model artifact')
        self.base.call()
        self.worker.tick()
        self.worker.tick()
        self.assertEqual(self.base.job()['status'], 'failed')
        self.assertEqual(self.storage.list_documents(f'patients/{P}/fallEvents'), [])
        self.assertEqual(self.storage.list_documents('sharedDemoAutomaticDispatch'), [])
        empty = copy.deepcopy(self.recorded[0])
        empty.events.clear()
        with patch('ai.verification.recorded_session_event.infer_recorded_fall', return_value=SimpleNamespace(
                evidence_kind='real_model_recorded_sensor_replay', patient_id=P, engine=empty)):
            with self.assertRaises(HospitalDemoRefused):
                load_recorded_event(P)
        factory = Mock(side_effect=AssertionError('No real credential or provider factory'))
        with self.assertRaises(ValueError):
            PatientSessionWorker(self.storage, clock=self.clock, state_root=self.base.f.root,
                delivery='live', push_factory=factory, email_factory=factory, recorded_replay=True)
        with self.assertRaises(SystemExit):
            main(['--recorded-replay', '--real-delivery', '--fcm-credentials', 'unused'])
        factory.assert_not_called()

    def test_changed_evidence_or_revoked_link_blocks_automatic_release(self):
        run = self.prepare()
        self.assertEqual(self.base.call('monitoring_ready', runId=run, location=FIX)[0], 200)
        proof = self.storage.get(evidence_path(run)).data
        self.base.f.put(evidence_path(run), {**proof, 'fallDocumentId': 'b' * 64})
        self.clock.advance(timedelta(seconds=16))
        self.worker.tick()
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data['monitoring']['status'], 'ready')
        self.assertEqual(self.base.call('session')[0], 409)
        self.base.f.put(evidence_path(run), proof)
        path = 'linkRequests/' + self.base.link.removeprefix('rel_')
        self.base.f.put(path, {**self.storage.get(path).data, 'status': 'rejected'})
        self.worker.tick()
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data['monitoring']['status'], 'ready')
        self.assertEqual(self.base.fcm.payloads, [])
        self.assertEqual(self.messages, [])

    def test_relink_during_inference_cannot_prepare_under_the_new_approval(self):
        self.base.call()
        next_request = 'applink_' + 'b' * 32
        next_link = 'rel_' + next_request
        def relink(owner):
            self.base.f.put(f'linkRequests/{next_request}', {'requestId': next_request,
                'patientId': P, 'caretakerId': C, 'status': 'accepted'})
            self.base.f.put(f'relationships/{next_link}', {'linkId': next_link, 'patientId': P,
                'caretakerId': C, 'status': 'active', 'sourceLinkRequestId': next_request})
            state = self.storage.get(f'patientLinkState/{P}').data
            self.base.f.put(f'patientLinkState/{P}', {**state, 'activeLinkId': next_link})
            return copy.deepcopy(self.recorded)
        self.load.side_effect = relink
        self.worker.tick()
        self.assertEqual(self.base.job()['status'], 'failed')
        self.assertEqual(self.storage.list_documents(f'patients/{P}/fallEvents'), [])
        self.assertEqual(self.storage.list_documents('hospitalDemoRuns'), [])
        self.assertEqual(self.storage.get(f'patientLinkState/{P}').data['activeLinkId'], next_link)


if __name__ == '__main__':
    unittest.main()
