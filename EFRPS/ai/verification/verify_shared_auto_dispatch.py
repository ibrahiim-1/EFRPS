"""Focused automatic shared-demo delivery checks with fake providers."""

import os
import time
import unittest
import uuid
from datetime import datetime, timezone
from tempfile import TemporaryDirectory
from threading import Thread
from unittest.mock import Mock, patch

from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration, push_dispatch_document_id
from ai.runtime.records.authorized_emergency_incident import AuthorizedEmergencyIncidentService, READ_ACTION
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import FixedClock
from ai.runtime.records.fcm_http_v1 import FCM_PROJECT_ID
from ai.runtime.records.hospital_demo_workflow import HospitalDemoWorkflow
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.shared_emergency_demo import (
    AutomaticSharedDispatch, AutomaticSharedServer, SharedDemoRefused, _FakeFcm,
    auto_attempts, prepare_shared_run,
)
from ai.verification import shared_emergency_demo as shared


class AutomaticSharedDispatchTest(unittest.TestCase):
    def setUp(self):
        self.root = TemporaryDirectory(prefix='efrps-auto-test-')
        self.addCleanup(self.root.cleanup)
        host = os.environ.get('EFRPS_SHARED_AUTO_TEST_HOST')
        self.storage = (
            EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host=host)
            if host else InMemoryRecordStorage()
        )
        self.run = uuid.uuid4().hex
        self.uid = f'auto-{self.run}'
        self.clock = FixedClock(datetime(2026, 11, 7, 12, tzinfo=timezone.utc))
        self.storage.commit([WriteOp(
            f'users/{self.uid}', {'role': 'caretaker', 'status': 'active'}, require_absent=True,
        )])
        upsert_android_device_registration(
            self.storage, project_id=FCM_PROJECT_ID, owner_uid=self.uid,
            installation_id='auto-install', registration_token='synthetic-auto-token',
            android_app_id='com.example.efrps_mobile', now=self.clock.now(),
        )
        self.manifest = prepare_shared_run(
            self.storage, uid=self.uid, recipient='family@example.invalid', clock=self.clock,
            state_root=self.root.name, run_id=self.run, locked_monitoring=True,
        )
        self.hospital = HospitalDemoWorkflow(
            self.storage, self.run, clock=self.clock.now, shared_emergency=True,
        )
        self.fcm, self.emails = _FakeFcm(), []

    def worker(self, *, push=None, email=None, delivery='fake', **email_options):
        return AutomaticSharedDispatch(
            self.storage, run_id=self.run, clock=self.clock, state_root=self.root.name,
            delivery=delivery, push_factory=push or (lambda: (self.fcm, self.fcm.post)),
            email_factory=email or (lambda: lambda recipient, incident: self.emails.append((recipient, incident))),
            **email_options,
        )

    def trigger(self):
        self.hospital.execute(actor='patient', action='monitoring_ready', run_id=self.run, location={
            'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
        })
        self.hospital.trigger_monitoring_fall()

    def test_server_dispatches_once_after_release_and_matches_hospital_incident(self):
        worker = self.worker()
        worker.tick()
        self.assertEqual(auto_attempts(self.storage, self.run), {'push': None, 'email': None})
        with AutomaticSharedServer(self.hospital, worker, port=0) as server:
            thread = Thread(target=server.serve_forever, kwargs={'poll_interval': .01})
            thread.start()
            try:
                self.hospital.directory.submit('hreg-auto-hospital', {
                    'name': 'Auto demo hospital', 'email': 'demo@example.invalid', 'contact': '0211234567',
                    'address': 'Demo street', 'latitude': 33.71, 'longitude': 73.05,
                })
                self.hospital.directory.update('hreg-auto-hospital', 'review', 'approved')
                self.trigger()
                self.hospital.execute(actor='patient', action='monitoring_location', run_id=self.run, location={
                    'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
                })
                deadline = time.monotonic() + 5
                while time.monotonic() < deadline:
                    if all(
                        attempt and attempt['status'] == 'accepted'
                        for attempt in auto_attempts(self.storage, self.run).values()
                    ):
                        break
                    time.sleep(.05)
                self.assertTrue(all(
                    attempt and attempt['status'] == 'accepted'
                    for attempt in auto_attempts(self.storage, self.run).values()
                ))
            finally:
                server.shutdown()
                thread.join()
        incident = self.manifest['fallDocumentId']
        self.assertEqual(self.fcm.payloads[0]['fallDocumentId'], incident)
        self.assertEqual(self.emails, [('family@example.invalid', incident)])
        self.assertEqual(self.hospital.execute(actor='hreg-auto-hospital', action='view')['incidentId'], incident)
        self.worker().tick()
        self.assertEqual(len(self.fcm.payloads), 1)
        self.assertEqual(len(self.emails), 1)
        with self.assertRaisesRegex(SharedDemoRefused, 'delivery_mode_changed'):
            self.worker(delivery='live')

    def test_uncertain_channels_are_not_retried_after_restart(self):
        def uncertain_push(*args, **kwargs):
            self.fcm.post(*args, **kwargs)
            raise TimeoutError('simulated lost response')

        def uncertain_email(recipient, incident):
            self.emails.append((recipient, incident))
            raise TimeoutError('simulated lost response')

        self.trigger()
        self.worker(
            push=lambda: (self.fcm, uncertain_push), email=lambda: uncertain_email,
        ).tick()
        self.assertEqual(
            {channel: attempt['status'] for channel, attempt in auto_attempts(self.storage, self.run).items()},
            {'push': 'uncertain', 'email': 'uncertain'},
        )
        self.worker().tick()
        self.assertEqual(len(self.fcm.payloads), 1)
        self.assertEqual(len(self.emails), 1)

    def test_test_family_email_refuses_mismatched_inbox_and_keeps_push_fake(self):
        self.trigger()
        transport = Mock(side_effect=AssertionError('Wrong inbox must fail before SMTP'))
        self.worker(email=transport, test_email_live=True, test_recipient='different@example.invalid').tick()
        transport.assert_not_called()
        attempts = auto_attempts(self.storage, self.run)
        self.assertEqual((attempts['email']['status'], attempts['email']['delivery']), ('refused', 'live'))
        self.assertEqual((attempts['push']['status'], attempts['push']['delivery']), ('accepted', 'fake'))
        self.assertEqual(self.storage.list_documents('familyEmailAttempts'), [])

    def test_test_email_without_worker_authorization_never_falls_back_to_fake(self):
        transport = Mock(side_effect=AssertionError('Original worker must not send here'))
        self.worker(email=transport, test_email_live=True, test_recipient='family@example.invalid')
        self.trigger()
        restarted = AutomaticSharedDispatch(self.storage, run_id=self.run, clock=self.clock,
            state_root=self.root.name, delivery='fake', push_factory=lambda: (self.fcm, self.fcm.post),
            email_factory=None, test_email_live=True)
        restarted.tick()
        attempts = auto_attempts(self.storage, self.run)
        self.assertEqual((attempts['email']['status'], attempts['email']['delivery']), ('refused', 'live'))
        self.assertEqual((attempts['push']['status'], attempts['push']['delivery']), ('accepted', 'fake'))
        transport.assert_not_called()
        self.assertEqual(self.storage.list_documents('familyEmailAttempts'), [])

    def test_missing_location_keeps_alerts_and_recovers_without_duplicate_sends(self):
        hospital_id = 'hreg-location-recovery'
        self.hospital.directory.submit(hospital_id, {
            'name': 'Recovery demo hospital', 'email': 'demo@example.invalid', 'contact': '0211234567',
            'address': 'Demo street', 'latitude': 33.71, 'longitude': 73.05,
        })
        self.hospital.directory.update(hospital_id, 'review', 'approved')
        self.trigger()
        self.hospital.execute(actor='patient', action='monitoring_location', run_id=self.run,
                              location={'status': 'unavailable'})
        self.worker().tick()
        snapshot = self.hospital.execute(actor='patient', action='view')
        self.assertEqual(snapshot['dispatchStatus'], 'waiting_for_location')
        self.assertIsNone(snapshot['assignedHospital'])
        self.assertEqual(self.fcm.payloads[0]['fallDocumentId'], self.manifest['fallDocumentId'])
        self.assertEqual(self.emails, [('family@example.invalid', self.manifest['fallDocumentId'])])
        recovered = self.hospital.execute(actor='patient', action='monitoring_location', run_id=self.run, location={
            'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
        })
        self.assertEqual(recovered['assignedHospital'], hospital_id)
        self.assertEqual(self.hospital.execute(actor=hospital_id, action='acknowledge', run_id=self.run)['incidentId'],
                         self.manifest['fallDocumentId'])
        self.worker().tick()
        self.assertEqual(len(self.fcm.payloads), 1)
        self.assertEqual(len(self.emails), 1)

    def test_live_cli_wiring_uses_injected_providers_for_the_released_run(self):
        def serve_once(server):
            self.trigger()
            server.worker.tick()

        with patch.dict(os.environ, FIRESTORE_EMULATOR_HOST='127.0.0.1:8280'), patch.object(
            shared, 'STATE_ROOT', self.root.name,
        ), patch.object(
            shared, 'EmulatorFirestoreStorage', return_value=self.storage,
        ), patch.object(
            shared, 'SystemUtcClock', return_value=self.clock,
        ), patch.object(
            shared, 'AutomaticSharedServer',
            side_effect=lambda workflow, worker: AutomaticSharedServer(workflow, worker, port=0),
        ), patch.object(
            AutomaticSharedServer, 'serve_forever', autospec=True, side_effect=serve_once,
        ), patch.object(
            shared.sys.stdin, 'isatty', return_value=True,
        ), patch.object(
            shared, '_gmail_transport', return_value=lambda recipient, incident: self.emails.append((recipient, incident)),
        ) as gmail, patch.object(
            shared.phone, '_real_transport', return_value=(self.fcm, self.fcm.post),
        ) as fcm:
            shared.main([
                '--serve-auto', '--run', self.run, '--caretaker-uid', self.uid,
                '--fcm-credentials', 'synthetic-path-not-read.json',
            ])
        gmail.assert_called_once()
        fcm.assert_called_once_with('synthetic-path-not-read.json')
        self.assertEqual(len(self.fcm.payloads), 1)
        self.assertEqual(len(self.emails), 1)

    def test_hospital_decline_and_dispatch_keep_shared_identity_without_resending(self):
        for hospital, latitude in (('hreg-response-near', 33.71), ('hreg-response-next', 33.74)):
            self.hospital.directory.submit(hospital, {
                'name': hospital, 'email': 'demo@example.invalid', 'contact': '0211234567',
                'address': 'Demo street', 'latitude': latitude, 'longitude': 73.05,
            })
            self.hospital.directory.update(hospital, 'review', 'approved')
        self.trigger()
        self.hospital.execute(actor='patient', action='monitoring_location', run_id=self.run, location={
            'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
        })
        self.worker().tick()
        enrollment = Mock(project_id=FCM_PROJECT_ID)
        enrollment._verified_uid.return_value = self.uid
        reader = AuthorizedEmergencyIncidentService(enrollment, self.storage)

        def caretaker_read():
            before = self.storage.commit_count
            status, result = reader.handle(READ_ACTION, id_token='synthetic-auth', body={
                'linkId': self.manifest['linkId'], 'fallDocumentId': self.manifest['fallDocumentId'],
                'pushDispatchId': push_dispatch_document_id(project_id=FCM_PROJECT_ID,
                    link_id=self.manifest['linkId'], fall_document_id=self.manifest['fallDocumentId']),
                'viewVersion': 2,
            })
            self.assertEqual(status, 200)
            self.assertEqual(self.storage.commit_count, before)
            return result['hospital']

        self.assertEqual(caretaker_read()['assignedHospital']['id'], 'hreg-response-near')
        self.hospital.execute(actor='hreg-response-near', action='acknowledge', run_id=self.run)
        self.hospital.execute(actor='hreg-response-near', action='unable_to_respond', run_id=self.run)
        handoff = caretaker_read()
        self.assertEqual(handoff['assignedHospital']['id'], 'hreg-response-next')
        self.assertEqual(handoff['latestResponse']['status'], 'unable_to_respond')
        self.assertEqual(handoff['latestResponse']['hospitalId'], 'hreg-response-near')
        self.hospital.execute(actor='hreg-response-next', action='acknowledge', run_id=self.run)
        self.hospital.execute(actor='hreg-response-next', action='ambulance_dispatched', run_id=self.run)
        reopened = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now, shared_emergency=True)
        saved = reopened.execute(actor='patient', action='view')
        self.assertEqual(saved['incidentId'], self.manifest['fallDocumentId'])
        self.assertEqual(saved['assignedHospital'], 'hreg-response-next')
        self.assertTrue(saved['dispatchedAt'])
        self.assertEqual(caretaker_read()['dispatchedAt'], saved['dispatchedAt'])
        self.worker().tick()
        self.assertEqual([payload['fallDocumentId'] for payload in self.fcm.payloads], [saved['incidentId']])
        self.assertEqual(self.emails, [('family@example.invalid', saved['incidentId'])])

    @unittest.skipIf(os.environ.get('EFRPS_SHARED_AUTO_TEST_HOST'), 'in-memory fault injection')
    def test_competing_workers_keep_one_attempt_per_channel(self):
        first, second = self.worker(), self.worker()
        self.trigger()
        def race(_ops):
            self.storage.fail_before_commit = None
            second.tick()
        self.storage.fail_before_commit = race
        first.tick()
        self.assertEqual(len(self.fcm.payloads), 1)
        self.assertEqual(len(self.emails), 1)

    @unittest.skipIf(os.environ.get('EFRPS_SHARED_AUTO_TEST_HOST'), 'in-memory fault injection')
    def test_lost_claim_response_stays_claimed_without_calling_sender(self):
        worker = self.worker()
        self.trigger()
        self.storage.lose_commit_response = True
        worker.tick()
        self.worker().tick()
        attempts = auto_attempts(self.storage, self.run)
        self.assertEqual(attempts['push']['status'], 'claimed')
        self.assertEqual(attempts['email']['status'], 'accepted')
        self.assertEqual(self.fcm.payloads, [])
        self.assertEqual(len(self.emails), 1)


if __name__ == '__main__':
    unittest.main()
