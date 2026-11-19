"""Focused owner/history/restart and read-only response checks; no live providers."""

import unittest
from datetime import timedelta
from unittest.mock import patch

from ai.runtime.records.authenticated_patient_monitoring import AuthenticatedPatientMonitoring
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow
from ai.runtime.records.fall_response import fall_path, workflow_projection_path
from ai.runtime.records.usb_monitoring_session import BLE_SOURCE, reserved_incident, sensor_path
from ai.verification import verify_authenticated_patient_monitoring as fixtures


class PatientHistoryTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.PatientMonitoringTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.manifest = self.fixture.prepare()
        self.storage = self.fixture.storage
        self.fall = self.manifest['fallDocumentId']
        self.uid = fixtures.PATIENT
        self.service = self.fixture.service
        self.assertEqual(self.fixture.request('monitoring_ready', location=fixtures.FIX)[0], 200)
        stored_run_workflow(self.storage, fixtures.RUN, clock=self.fixture.clock.now).trigger_monitoring_fall()

    def request(self, action='recent', uid=None, **fields):
        return self.service.handle(uid or self.uid, {'action': action, **fields})

    def test_sensor_risk_uses_verified_hardware_falls_across_runs_and_ages_them_out(self):
        self.assertIsNone(self.request('sensor_risk')[1]['result']['score'])
        self.assertEqual(self.request('sensor_risk', uid=fixtures.CARETAKER)[0], 403)
        self.assertEqual(self.request('sensor_risk', patientId='other-patient')[0], 400)
        fall = self.storage.get(fall_path(self.uid, self.fall)).data
        workflow = self.storage.get(workflow_projection_path(self.uid, self.fall)).data
        resolved = self.fixture.clock.now().replace(tzinfo=None).isoformat(timespec='microseconds')
        uid = self.uid
        for run, expected in (('a' * 32, 60), ('b' * 32, 80)):
            incident = reserved_incident(run)
            self.fixture.put(fall_path(uid, incident), {**fall, 'resolvedAt': resolved})
            self.fixture.put(workflow_projection_path(uid, incident),
                             {**workflow, 'fallDocumentId': incident, 'clinicalResolvedAt': resolved})
            self.fixture.put(f'patients/{uid}/hospitalIncidentRuns/{incident}',
                             {'patientId': uid, 'runId': run, 'fallDocumentId': incident})
            self.fixture.put(sensor_path(BLE_SOURCE, run), {
                'ownerUid': uid, 'runId': run, 'linkId': 'rel-test', 'state': 'released'})
            self.fixture.put(f'patientBLEInputEvidence/{run}', {
                'schemaVersion': 1, 'ownerUid': uid, 'runId': run, 'linkId': 'rel-test',
                'eventSource': BLE_SOURCE, 'fallDocumentId': incident, 'delivery': 'fake',
                'quality': {'timing_ok': True}})
            before = self.storage.commit_count
            status, response = self.request('sensor_risk')
            self.assertEqual(status, 200)
            self.assertEqual(response['result']['score'], expected)
            self.assertEqual(self.storage.commit_count, before)
        self.fixture.clock.advance(timedelta(days=8))
        self.assertIsNone(self.request('sensor_risk')[1]['result']['score'])

    def test_old_case_reopens_after_new_run_binding_and_relink_without_mutations(self):
        self.fixture.put(f'patientMonitoringBindings/{self.uid}', {'schemaVersion': 1, 'ownerUid': self.uid,
            'runId': 'a' * 32, 'linkId': 'rel-next', 'active': False})
        self.fixture.put(f'patientLinkState/{self.uid}', {'patientId': self.uid, 'phase': 'free',
            'activeLinkId': None, 'activeCaretakerId': None})
        self.service = AuthenticatedPatientMonitoring(self.storage, self.fixture.verifier, clock=self.fixture.clock.now)
        before = self.storage.snapshot()
        with patch.object(self.storage, 'commit', side_effect=AssertionError('History must never mutate')):
            status, reply = self.request()
            self.assertEqual(status, 200)
            self.assertEqual(reply['result']['items'][0]['fallDocumentId'], self.fall)
            self.assertEqual(self.request('read_history', fallDocumentId=self.fall)[1]['result']['patientId'], self.uid)
        self.assertEqual(self.storage.snapshot(), before)

    def test_saved_dispatch_is_exact_and_private_coordinates_and_contacts_are_excluded(self):
        path = f'hospitalDemoRuns/{fixtures.RUN}'
        data = self.storage.get(path).data
        stamp = '2026-11-10T12:00:03.000000Z'
        self.fixture.put('hospitalDemoRegistrations/hreg-history', {'name': 'History Hospital',
            'latitude': 33.71, 'contact': 'PRIVATE-SYNTHETIC-CONTACT'})
        self.fixture.put(path, {**data, 'assignedHospital': 'hreg-history',
            'patientLocation': {**fixtures.FIX}, 'acknowledgedAt': '2026-11-10T12:00:01.000000Z',
            'preparingAt': '2026-11-10T12:00:02.000000Z', 'dispatchedAt': stamp,
            'dispatch': {'candidates': ['hreg-history'], 'noResponse': [], 'deadline': None},
            'responseHistory': [{'hospitalId': 'hreg-history', 'status': 'ambulance_dispatched', 'recordedAt': stamp}]})
        before = self.storage.snapshot()
        status, reply = self.request('read_history', fallDocumentId=self.fall)
        self.assertEqual(status, 200)
        hospital = reply['result']['hospital']
        self.assertEqual(hospital['dispatchedAt'], stamp)
        self.assertEqual(hospital['assignedHospital']['name'], 'History Hospital')
        self.assertEqual(hospital['latestResponse']['status'], 'ambulance_dispatched')
        self.assertNotIn('latitude', str(reply))
        self.assertNotIn('PRIVATE-SYNTHETIC', str(reply))
        self.assertEqual(self.storage.snapshot(), before)

    def test_other_patient_roles_disabled_profile_and_owner_spoof_do_not_grant_access(self):
        self.fixture.put('users/other-patient', {'role': 'patient', 'status': 'active'})
        self.assertEqual(self.request(uid='other-patient')[1]['result']['items'], [])
        self.assertEqual(self.request('read_history', uid='other-patient', fallDocumentId=self.fall)[0], 403)
        self.assertEqual(self.request(uid=fixtures.CARETAKER)[0], 403)
        self.assertEqual(self.request(ownerUid='other-patient')[0], 400)
        self.fixture.put(f'users/{self.uid}', {'role': 'patient', 'status': 'disabled'})
        self.assertEqual(self.request('read_history', fallDocumentId=self.fall)[0], 403)

    def test_untriggered_monitoring_and_cross_patient_mapping_are_not_history(self):
        path = f'hospitalDemoRuns/{fixtures.RUN}'
        data = self.storage.get(path).data
        self.fixture.put(path, {**data, 'monitoring': {'status': 'waiting'}})
        self.assertEqual(self.request()[1]['result']['items'], [])
        self.assertEqual(self.request('read_history', fallDocumentId=self.fall)[0], 403)
        self.fixture.put(path, data)
        mapping = f'patients/{self.uid}/hospitalIncidentRuns/{self.fall}'
        self.fixture.put(mapping, {**self.storage.get(mapping).data, 'patientId': 'other-patient'})
        self.assertEqual(self.request()[1]['result']['items'], [])
        self.assertEqual(self.request('read_history', fallDocumentId=self.fall)[0], 403)

    def test_late_profile_or_hospital_change_discards_read(self):
        from ai.runtime.records import patient_emergency_history as module
        original = module.read_caretaker_hospital_response
        def revoked(*args, **kwargs):
            result = original(*args, **kwargs)
            self.fixture.put(f'users/{self.uid}', {'role': 'caretaker', 'status': 'active'})
            return result
        with patch.object(module, 'read_caretaker_hospital_response', revoked):
            self.assertEqual(self.request('read_history', fallDocumentId=self.fall)[0], 403)
        self.fixture.put(f'users/{self.uid}', {'role': 'patient', 'status': 'active'})
        def changed(*args, **kwargs):
            result = original(*args, **kwargs)
            path = f'hospitalDemoRuns/{fixtures.RUN}'
            self.fixture.put(path, {**self.storage.get(path).data, 'syntheticRevision': 2})
            return result
        with patch.object(module, 'read_caretaker_hospital_response', changed):
            self.assertEqual(self.request('read_history', fallDocumentId=self.fall)[0], 403)

    def test_query_is_owner_scoped_ordered_and_bounded(self):
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as request:
            self.assertEqual(adapter.patient_emergency_candidates(self.uid), [])
            self.assertTrue(request.call_args.args[1].endswith(f'/patients/{self.uid}:runQuery'))
            query = request.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['from'], [{'collectionId': 'fallResponseWorkflows'}])
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['orderBy'][0]['field']['fieldPath'], 'updatedAt')
            self.assertEqual(query['where']['fieldFilter']['value'], {'stringValue': 'completed'})
        for index in range(21):
            fall = f'{index:064x}'
            self.fixture.put(f'patients/{self.uid}/fallResponseWorkflows/{fall}', {
                'patientId': self.uid, 'fallDocumentId': fall, 'status': 'completed',
                'updatedAt': f'2026-11-10T13:{index:02}:00.000Z'})
        candidates = self.storage.patient_emergency_candidates(self.uid)
        self.assertEqual(len(candidates), 20)
        self.assertEqual(candidates[0][0], f'{20:064x}')


if __name__ == '__main__':
    unittest.main()
