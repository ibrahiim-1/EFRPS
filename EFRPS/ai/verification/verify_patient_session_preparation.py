"""Focused offline app preparation, worker ownership and fake dispatch checks."""

import unittest
from copy import deepcopy
from datetime import timedelta
from unittest.mock import patch

from ai.verification import verify_authenticated_patient_monitoring as fixture
from ai.verification.patient_session_worker import PatientSessionWorker
from ai.verification.shared_emergency_demo import _FakeFcm
from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.patient_session_preparation import preparation_path
from ai.runtime.records.hospital_demo_directory import HospitalDemoDirectory

P, C = fixture.PATIENT, fixture.CARETAKER


class SessionPreparationTests(unittest.TestCase):
    def setUp(self):
        self.f = fixture.PatientMonitoringTests()
        self.f.setUp()
        self.addCleanup(self.f.doCleanups)
        self.storage, self.clock, self.service = self.f.storage, self.f.clock, self.f.service
        self.link = 'rel_applink_' + 'a' * 32
        self.f.put('linkRequests/applink_' + 'a' * 32, {
            'requestId': 'applink_' + 'a' * 32, 'patientId': P, 'caretakerId': C, 'status': 'accepted'})
        self.f.put(f'relationships/{self.link}', {'linkId': self.link, 'patientId': P, 'caretakerId': C,
            'status': 'active', 'sourceLinkRequestId': 'applink_' + 'a' * 32})
        state = self.storage.get(f'patientLinkState/{P}').data
        self.f.put(f'patientLinkState/{P}', {**state, 'activeLinkId': self.link})
        self.fcm, self.messages = _FakeFcm(), []
        self.worker = self.new_worker()

    def new_worker(self):
        return PatientSessionWorker(self.storage, clock=self.clock, state_root=self.f.root, delivery='fake',
            push_factory=lambda: (self.fcm, self.fcm.post),
            email_factory=lambda: lambda email, incident: self.messages.append((email, incident)))

    def call(self, action='prepare_session', uid=P, **fields):
        return self.service.handle(uid, {'action': action, **fields})

    def job(self):
        return self.storage.get(preparation_path(P)).data

    def test_repeated_prepare_reuses_one_run_and_requires_fresh_worker_even_after_restart(self):
        raced = []
        def concurrent_tap(_ops):
            self.storage.fail_before_commit = None
            raced.append(self.call()[1]['result'])
        self.storage.fail_before_commit = concurrent_tap
        first = self.call()[1]['result']
        self.assertEqual(raced, [first])
        self.assertFalse(first['workerReady'])
        self.assertEqual(first['preparationStatus'], 'queued')
        self.assertEqual(self.call()[1]['result'], first)
        self.assertEqual(self.storage.list_documents(f'patients/{P}/fallEvents'), [])
        self.worker.tick()
        self.assertEqual(self.job()['status'], 'ready')
        self.assertTrue(self.call('preparation_status')[1]['result']['workerReady'])
        self.assertEqual(len(self.storage.list_documents(f'patients/{P}/fallEvents')), 1)

        self.assertEqual(self.call()[1]['result']['runId'], first['runId'])
        self.assertEqual(self.call('session')[0], 200)
        self.clock.advance(timedelta(seconds=16))
        self.assertFalse(self.call('preparation_status')[1]['result']['workerReady'])
        self.assertEqual(self.call('session')[0], 409)
        self.assertEqual(self.call('monitoring_ready', runId=first['runId'], location=fixture.FIX)[0], 409)
        restarted = self.new_worker()
        restarted.tick()
        self.assertTrue(self.call('preparation_status')[1]['result']['workerReady'])
        self.assertEqual(len(self.storage.list_documents(f'patients/{P}/fallEvents')), 1)

    def test_expired_session_renewal_is_explicit_and_preserves_prior_incident(self):
        run = self.call()[1]['result']['runId']
        self.worker.tick()
        self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        self.assertEqual(self.call('monitoring_ready', runId=run, location=fixture.FIX)[0], 200)
        before = self.storage.get(f'hospitalDemoRuns/{run}').data
        self.clock.advance(timedelta(minutes=4))
        self.worker.tick()
        fresh = self.call('prepare_next_session', runId=run)
        self.assertEqual(fresh[0], 200)
        new_run = fresh[1]['result']['runId']
        self.assertNotEqual(run, new_run)
        self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        self.assertEqual(self.call()[1]['result']['runId'], new_run)
        self.worker.tick()
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data, before)
        self.assertEqual(len(self.storage.list_documents(f'patients/{P}/fallEvents')), 2)
        self.assertEqual(self.call('session')[1]['result']['runId'], new_run)

    def test_exact_approval_and_owner_required_and_revocation_race_cannot_reserve(self):
        self.assertEqual(self.call(uid=C)[0], 403)
        self.assertEqual(self.call(ownerUid=P)[0], 400)
        self.assertEqual(self.call('prepare_next_session', runId=None)[0], 400)
        approved_path = 'linkRequests/applink_' + 'a' * 32
        original = self.storage.get(approved_path).data
        self.f.put(approved_path, {**original, 'status': 'pending'})
        self.assertEqual(self.call()[0], 403)
        self.assertIsNone(self.storage.get(preparation_path(P)))
        self.f.put(approved_path, original)
        def revoke(_ops):
            self.storage.fail_before_commit = None
            self.f.put(approved_path, {**original, 'status': 'rejected'})
        self.storage.fail_before_commit = revoke
        self.assertEqual(self.call()[0], 403)
        self.assertIsNone(self.storage.get(preparation_path(P)))

    def exhausted_run(self):
        directory = HospitalDemoDirectory(self.storage)
        for id, latitude in (('hreg-renew-near', 33.71), ('hreg-renew-far', 33.74)):
            directory.submit(id, {'name': id, 'email': 'hospital@example.invalid', 'contact': '00000000000',
                                 'address': 'Synthetic address', 'latitude': latitude, 'longitude': 73.05})
            directory.update(id, 'review', 'approved')
        run = self.call()[1]['result']['runId']
        self.worker.tick()
        self.assertEqual(self.call('monitoring_ready', runId=run, location=fixture.FIX)[0], 200)
        incident = fixture.stored_run_workflow(self.storage, run, clock=self.clock.now).trigger_monitoring_fall()
        self.assertEqual(self.call('monitoring_location', runId=run, location=fixture.FIX)[0], 200)
        self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        for seconds in (61, 121):
            self.clock.advance(timedelta(seconds=seconds))
            self.worker.tick()
        view = self.call('session')[1]['result']['incident']
        self.assertTrue(view['monitoringSessionExpired'])
        self.assertEqual(view['dispatchStatus'], 'no_hospital_accepted')
        self.assertIsNone(view['assignedHospital'])
        return run, incident

    def test_expired_unanswered_renewal_is_explicit_and_preserves_case_history_and_attempts(self):
        run, incident = self.exhausted_run()
        before = self.storage.snapshot()
        self.assertEqual(self.call()[1]['result']['runId'], run)  # No automatic renewal.
        status, fresh = self.call('prepare_next_session', runId=run)
        self.assertEqual(status, 200)
        new_run = fresh['result']['runId']
        self.assertNotEqual(new_run, run)
        self.assertEqual(fresh['result']['preparationStatus'], 'queued')
        for path, data in before.items():
            if path != preparation_path(P):
                self.assertEqual(self.storage.snapshot()[path], data)
        self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        self.assertEqual(self.call()[1]['result']['runId'], new_run)
        self.worker.tick()
        self.assertEqual(self.storage.get(f'hospitalDemoRuns/{run}').data, before[f'hospitalDemoRuns/{run}'])
        self.assertEqual(self.call('read_history', fallDocumentId=incident)[1]['result']['fallDocumentId'], incident)
        self.assertEqual(len(self.storage.list_documents(f'patients/{P}/fallEvents')), 2)

    def test_expired_unlocated_renewal_preserves_case_and_requires_no_active_route(self):
        run = self.call()[1]['result']['runId']
        self.worker.tick()
        self.assertEqual(self.call('monitoring_ready', runId=run, location=fixture.FIX)[0], 200)
        workflow = fixture.stored_run_workflow(self.storage, run, clock=self.clock.now)
        workflow.trigger_monitoring_fall()
        self.clock.advance(timedelta(seconds=46))
        self.worker.tick()
        ready = self.job()
        self.f.put(preparation_path(P), {**ready, 'status': 'failed', 'eventSource': 'ble_sensor',
                                         'workerCheckedAt': None})
        self.assertEqual(self.call('prepare_session')[0], 409)
        self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        self.clock.advance(timedelta(seconds=135))
        self.worker.tick()
        path = f'hospitalDemoRuns/{run}'
        original = self.storage.get(path).data
        self.assertEqual(original['patientLocation']['status'], 'unavailable')
        for change in ({'assignedHospital': 'hreg-active'}, {'acknowledgedAt': self.clock.now().isoformat()},
                       {'dispatch': {'deadline': self.clock.now().isoformat()}},
                       {'patientLocation': {'status': 'pending'}}):
            self.f.put(path, {**original, **change})
            self.assertEqual(self.call('prepare_session')[0], 409)
            self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        self.f.put(path, original)
        before = self.storage.snapshot()
        result = self.call('preparation_status')[1]['result']
        self.assertEqual(result['runId'], run)
        self.assertEqual(result['preparationStatus'], 'failed')
        self.assertEqual(self.call('prepare_session')[0], 200)
        self.assertNotEqual(self.job()['runId'], run)
        for key, data in before.items():
            if key != preparation_path(P): self.assertEqual(self.storage.snapshot()[key], data)

    def test_unanswered_renewal_refuses_active_offers_responses_unexpired_wrong_owner_link_and_races(self):
        run, _ = self.exhausted_run()
        path = f'hospitalDemoRuns/{run}'
        original = self.storage.get(path).data
        for change in (
            lambda data: data.update(assignedHospital='hreg-renew-near'),
            lambda data: data.update(acknowledgedAt='2026-11-10T12:00:30.000000Z'),
            lambda data: data.update(preparingAt='2026-11-10T12:00:30.000000Z'),
            lambda data: data['dispatch'].update(deadline='2026-11-10T12:20:00.000000Z'),
            lambda data: data['dispatch']['candidates'].append('hreg-untried'),
            lambda data: data['monitoring'].update(readyAt=self.clock.now().isoformat()),
            lambda data: data.update(patientAccountUid='other-patient'),
            lambda data: data.update(sourceLinkId='other-link'),
        ):
            altered = deepcopy(original)
            change(altered)
            self.f.put(path, altered)
            before = self.storage.snapshot()
            self.assertIn(self.call('prepare_next_session', runId=run)[0], (403, 409))
            self.assertEqual(self.storage.snapshot(), before)
        self.f.put(path, original)
        def assign_during_commit(_ops):
            self.storage.fail_before_commit = None
            self.f.put(path, {**original, 'assignedHospital': 'hreg-renew-near'})
        self.storage.fail_before_commit = assign_during_commit
        self.assertEqual(self.call('prepare_next_session', runId=run)[0], 409)
        self.assertEqual(self.job()['runId'], run)

    def test_one_fake_dispatch_after_operator_trigger_same_incident_and_no_repeated_sends(self):
        upsert_android_device_registration(self.storage, project_id='efrps-development-35b58', owner_uid=C,
            installation_id='session-fixture-install', registration_token='synthetic-session-token',
            android_app_id='com.example.efrps_mobile', now=self.clock.now())
        self.f.put(f'users/{P}/familyEmailContacts/primary',
                   {'patientId': P, 'email': 'family@example.invalid', 'enabled': True})
        run = self.call()[1]['result']['runId']
        self.worker.tick()
        self.assertEqual(self.fcm.payloads, [])
        self.assertEqual(self.messages, [])
        self.assertEqual(self.call('recent')[1]['result']['items'], [])
        self.assertEqual(self.call('monitoring_ready', runId=run, location=fixture.FIX)[0], 200)
        workflow = fixture.stored_run_workflow(self.storage, run, clock=self.clock.now)
        incident = workflow.trigger_monitoring_fall()
        self.assertEqual(self.call('monitoring_location', runId=run, location=fixture.FIX)[0], 200)
        self.worker.tick()
        self.worker.tick()
        self.assertEqual([row['fallDocumentId'] for row in self.fcm.payloads], [incident])
        self.assertEqual(self.messages, [('family@example.invalid', incident)])
        self.assertEqual(self.call()[1]['result']['runId'], run)
        self.assertEqual(self.call('read_history', fallDocumentId=incident)[1]['result']['fallDocumentId'], incident)

    def test_uncertain_preparation_is_not_retried_or_duplicate_and_existing_records_remain(self):
        self.f.put(f'patients/{P}/preserved/example', {'synthetic': 'preserve'})
        self.call()
        with patch('ai.verification.patient_session_worker.prepare_shared_run', side_effect=RuntimeError('uncertain')) as prepare:
            self.worker.tick()
            self.worker.tick()
            self.new_worker().tick()
            self.assertEqual(prepare.call_count, 1)
        self.assertEqual(self.job()['status'], 'failed')
        self.assertFalse(self.call()[1]['result']['workerReady'])
        self.assertEqual(self.storage.get(f'patients/{P}/preserved/example').data, {'synthetic': 'preserve'})

    def test_queue_query_is_bounded_and_rejects_foreign_documents(self):
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as request:
            self.assertEqual(adapter.patient_session_preparations(), [])
            query = request.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['from'], [{'collectionId': 'patientSessionPreparations'}])
        with patch.object(adapter, '_request', return_value=(200, [{'document': {'name': 'foreign/resource', 'updateTime': 'v'}}])):
            with self.assertRaises(ValueError):
                adapter.patient_session_preparations()


if __name__ == '__main__':
    unittest.main()
