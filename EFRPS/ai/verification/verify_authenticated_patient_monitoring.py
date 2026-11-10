"""Focused fake patient identity/link, real processor and mocked delivery checks."""

import io
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timezone
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import Mock, patch

from ai.runtime.records.authenticated_patient_monitoring import AuthenticatedPatientMonitoring
from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.caretaker_hospital_response import read_caretaker_hospital_response
from ai.runtime.records.fall_response import FixedClock
from ai.runtime.records.hospital_demo_directory import HospitalDemoDirectory
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow
from ai.runtime.records.production_auth_verifier import VerifiedFirebaseIdentity, ProductionAuthRejected
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.setup_patient_monitoring import create_missing_patient_link
from ai.verification.shared_emergency_demo import prepare_shared_run, send_shared_push, send_shared_email, _FakeFcm
from ai.verification.serve_authenticated_hospital import HospitalAccessHandler, PATIENT_PATH

PATIENT, CARETAKER, LINK, RUN = 'existing-patient-fixture', 'existing-caretaker-fixture', 'rel-patient-fixture', 'e' * 32
FIX = {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15}


class PatientMonitoringTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.clock = FixedClock(datetime(2026, 11, 10, 12, tzinfo=timezone.utc))
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = self.temp.name
        self.no_network = patch('socket.socket', side_effect=AssertionError('No network allowed in fake tests'))
        self.no_network.start()
        self.addCleanup(self.no_network.stop)
        create_missing_patient_link(self.storage, PATIENT, CARETAKER, LINK)
        self.verifier = Mock()
        self.verifier.verify.side_effect = lambda token: VerifiedFirebaseIdentity(uid=token)
        self.service = AuthenticatedPatientMonitoring(self.storage, self.verifier, clock=self.clock.now)

    def put(self, path, data):
        old = self.storage.get(path)
        self.storage.commit([WriteOp(path, data, require_absent=old is None,
                                     expected_version=None if old is None else old.version)])

    def prepare(self):
        return prepare_shared_run(self.storage, uid=CARETAKER, recipient='family@example.invalid',
                                  clock=self.clock, state_root=self.root, run_id=RUN,
                                  patient_uid=PATIENT, locked_monitoring=True)

    def request(self, action='session', uid=PATIENT, **fields):
        return self.service.handle(uid, {'action': action, **({'runId': RUN} if action != 'session' else {}), **fields})

    def test_missing_only_setup_preserves_metadata_and_refuses_conflicting_existing_link(self):
        self.put(f'users/{PATIENT}', {'role': 'patient', 'status': 'active', 'createdAt': {'typed': 'metadata'}})
        before = self.storage.snapshot()
        self.assertEqual(create_missing_patient_link(self.storage, PATIENT, CARETAKER, LINK), 'left_existing')
        self.assertEqual(self.storage.snapshot(), before)
        with self.assertRaises(ValueError):
            create_missing_patient_link(self.storage, PATIENT, 'different-caretaker', 'rel-different')
        self.assertEqual(self.storage.snapshot(), before)

    def test_existing_family_contact_conflict_refuses_before_creating_incident(self):
        from ai.runtime.records.family_email_alerts import family_email_contact_path
        from ai.verification.shared_emergency_demo import SharedDemoRefused
        self.put(family_email_contact_path(PATIENT), {'patientId': PATIENT, 'email': 'original@example.invalid', 'enabled': True})
        before = self.storage.snapshot()
        with self.assertRaisesRegex(SharedDemoRefused, 'existing_family_contact_conflict'):
            self.prepare()
        self.assertEqual(self.storage.snapshot(), before)

    def test_real_uid_and_exact_link_select_run_without_client_owner_or_actor(self):
        result = self.prepare()  # Monitoring preparation does not require active FCM enrollment.
        self.assertEqual(result['patientId'], PATIENT)
        self.assertEqual(result['linkId'], LINK)
        self.assertEqual(self.storage.list_documents('users')[0][0], CARETAKER)
        self.assertEqual(set(key for key, _ in self.storage.list_documents('users')), {PATIENT, CARETAKER})
        status, session = self.request()
        self.assertEqual(status, 200)
        self.assertEqual(session['result']['caretakerUid'], CARETAKER)
        self.assertEqual(session['ownerUid'], PATIENT)
        self.assertEqual(self.request(uid=CARETAKER)[0], 403)
        self.assertEqual(self.request(uid='different-patient')[0], 403)
        self.assertEqual(self.request(actor='patient')[0], 400)
        self.assertEqual(self.request(ownerUid=PATIENT)[0], 400)
        self.assertEqual(self.request('view', runId='a' * 32)[0], 409)
        self.assertEqual(self.request('trigger_monitoring_fall')[0], 400)
        self.verifier.verify.side_effect = ProductionAuthRejected('revoked')
        self.assertEqual(self.request()[0], 401)

    def test_real_patient_incident_reaches_fake_push_email_hospital_and_caretaker_response(self):
        upsert_android_device_registration(self.storage, project_id='efrps-development-35b58', owner_uid=CARETAKER,
            installation_id='patient-integration-install', registration_token='synthetic-patient-integration-token',
            android_app_id='com.example.efrps_mobile', now=self.clock.now())
        manifest = self.prepare()
        directory = HospitalDemoDirectory(self.storage)
        directory.submit('hreg-patient-near', {'name': 'Patient near hospital', 'email': 'hospital@example.invalid',
            'contact': '00000000000', 'address': 'Synthetic address', 'latitude': 33.71, 'longitude': 73.05})
        directory.update('hreg-patient-near', 'review', 'approved')
        self.assertEqual(self.request('monitoring_ready', location=FIX)[0], 200)
        hospital = stored_run_workflow(self.storage, RUN, clock=self.clock.now)
        self.assertEqual(hospital.trigger_monitoring_fall(), manifest['fallDocumentId'])
        off = self.request('monitoring_location', location={'status': 'unavailable'})
        self.assertEqual(off[0], 200)
        self.assertIsNone(off[1]['result']['assignedHospital'])
        fcm = _FakeFcm()
        summary = send_shared_push(self.storage, uid=CARETAKER, run_id=RUN, clock=self.clock,
                                  state_root=self.root, transport_factory=lambda: (fcm, fcm.post))
        self.assertEqual(summary.targets_accepted, 1)
        self.assertEqual(fcm.payloads[0]['fallDocumentId'], manifest['fallDocumentId'])
        messages = []
        result = send_shared_email(self.storage, run_id=RUN, clock=self.clock, state_root=self.root,
                                  transport_factory=lambda: lambda address, incident: messages.append((address, incident)))
        self.assertEqual(result, 'accepted')
        self.assertEqual(messages, [('family@example.invalid', manifest['fallDocumentId'])])
        on = self.request('monitoring_location', location=FIX)
        self.assertEqual(on[1]['result']['assignedHospital'], 'hreg-patient-near')
        self.put('users/hospital-fixture', {'role': 'hospital', 'status': 'active'})
        self.put('hospitalAccountBindings/hospital-fixture', {'schemaVersion': 1, 'ownerUid': 'hospital-fixture',
                 'hospitalId': 'hreg-patient-near', 'active': True})
        access = AuthenticatedHospitalAccess(self.storage, self.verifier, None, clock=self.clock.now)
        self.assertEqual(access.handle('hospital-fixture', {'action': 'cases'})[1]['result']['cases'][0]['incidentId'],
                         manifest['fallDocumentId'])
        for action in ('acknowledge', 'ambulance_dispatched'):
            self.assertEqual(access.handle('hospital-fixture', {'action': action, 'runId': RUN})[0], 200)
        response, observations = read_caretaker_hospital_response(self.storage, patient_id=PATIENT,
                                                                fall_document_id=manifest['fallDocumentId'])
        self.assertEqual(response['patientId'], PATIENT)
        self.assertEqual(response['incidentId'], manifest['fallDocumentId'])
        self.assertEqual(response['routingStatus'], 'ambulance_dispatched')
        self.assertTrue(any('hospitalIncidentRuns/' in path for path, _ in observations))

    def test_link_revocation_racing_readiness_cannot_commit(self):
        self.prepare()
        before = self.storage.get(f'hospitalDemoRuns/{RUN}').data
        def revoke(_ops):
            self.storage.fail_before_commit = None
            old = self.storage.get(f'relationships/{LINK}').data
            self.put(f'relationships/{LINK}', {**old, 'status': 'ended'})
        self.storage.fail_before_commit = revoke
        self.assertEqual(self.request('monitoring_ready', location=FIX)[0], 403)
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{RUN}').data, before)

    def test_relink_and_late_profile_change_discard_access(self):
        self.prepare()
        path = f'patientLinkState/{PATIENT}'
        original = self.storage.get(path).data
        self.put(path, {**original, 'activeLinkId': 'rel-other'})
        self.assertEqual(self.request()[0], 403)
        self.put(path, original)
        from ai.runtime.records.hospital_demo_workflow import HospitalDemoWorkflow
        execute = HospitalDemoWorkflow.execute
        def changed(workflow, **fields):
            result = execute(workflow, **fields)
            self.put(f'users/{PATIENT}', {'role': 'caretaker', 'status': 'active'})
            return result
        with patch.object(HospitalDemoWorkflow, 'execute', changed):
            self.assertEqual(self.request()[0], 403)

    def test_http_patient_route_requires_bearer_and_never_uses_hospital_actor(self):
        from ai.verification.verify_authenticated_enrollment_launcher import _MemorySocket
        service = Mock()
        service.handle.return_value = (200, {'ok': True})
        for bearer, expected in ((True, 200), (False, 401)):
            auth = 'Authorization: Bearer synthetic-patient-token\r\n' if bearer else ''
            body = '{"action":"session"}'
            request = f'POST {PATIENT_PATH} HTTP/1.1\r\nHost: localhost\r\n{auth}Content-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n{body}'
            sock = _MemorySocket(request.encode())
            with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                HospitalAccessHandler(sock, ('127.0.0.1', 123), SimpleNamespace(patient_service=service))
            self.assertEqual(int(bytes(sock.output).split(b' ')[1]), expected)
        service.handle.assert_called_once_with('synthetic-patient-token', {'action': 'session'})


if __name__ == '__main__':
    unittest.main()
