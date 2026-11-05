"""Synthetic processor -> journal -> scripted FCM; no live operations."""

import io
import os
import unittest
from contextlib import redirect_stdout
from datetime import datetime, timedelta, timezone
from tempfile import TemporaryDirectory
from unittest import mock

from ai.runtime.records.authorized_emergency_incident import AuthorizedEmergencyIncidentService, READ_ACTION
from ai.runtime.records.caretaker_emergency_alert_push import (
    push_dispatch_document_id, upsert_android_device_registration,
)
from ai.runtime.records.fall_response import FixedClock
from ai.runtime.records.fcm_http_v1 import FCM_PROJECT_ID
from ai.runtime.records.storage import InMemoryRecordStorage
from ai.verification import authenticated_emergency_phone_demo as demo
from ai.verification.verify_caretaker_emergency_alert_push import CARETAKER, _seed_profiles
from ai.verification.verify_fcm_emergency_alert_transport import _Provider, _Poster


class PhoneFixtureTests(unittest.TestCase):
    def setUp(self):
        self.root = self.enterContext(TemporaryDirectory())
        self.storage = InMemoryRecordStorage()
        self.clock = FixedClock(datetime(2026, 11, 5, 12, tzinfo=timezone.utc))
        _seed_profiles(self.storage)
        upsert_android_device_registration(
            self.storage, project_id=FCM_PROJECT_ID, owner_uid=CARETAKER,
            installation_id='synthetic-single-phone', registration_token='synthetic-phone-token',
            android_app_id='com.example.efrps_mobile', now=self.clock.now(),
        )
        self.provider, self.poster = _Provider(), _Poster()
        self.factory = mock.Mock(return_value=(self.provider, self.poster))
        self.run_id = 'a' * 32

    def prepare(self):
        return demo.prepare_fixture(self.storage, uid=CARETAKER, clock=self.clock,
                                    state_root=self.root, run_id=self.run_id)

    def send(self, uid=CARETAKER):
        return demo.send_fixture(self.storage, uid=uid, run_id=self.run_id, clock=self.clock,
                                 transport_factory=self.factory, state_root=self.root)

    def test_real_processor_fixture_is_readable_and_scripted_send_accepts_once(self):
        manifest = self.prepare()
        enrollment = mock.Mock(project_id=FCM_PROJECT_ID)
        enrollment._verified_uid.return_value = CARETAKER
        payload = {
            'linkId': manifest['linkId'], 'fallDocumentId': manifest['fallDocumentId'],
            'pushDispatchId': push_dispatch_document_id(project_id=FCM_PROJECT_ID,
                link_id=manifest['linkId'], fall_document_id=manifest['fallDocumentId']),
        }
        status, response = AuthorizedEmergencyIncidentService(enrollment, self.storage).handle(
            READ_ACTION, id_token='synthetic-id-token', body=payload,
        )
        self.assertEqual(status, 200)
        self.assertEqual(response['fall']['status'], 'EMERGENCY_USER_REQUESTED')
        result = self.send()
        self.assertEqual(result.errors, [])
        self.assertEqual(result.targets_accepted, 1)
        self.assertEqual(len(self.poster.calls), 1)
        with self.assertRaises(demo.DemoRefused) as caught:
            self.send()
        self.assertEqual(caught.exception.code, 'attempt_already_planned')
        self.assertEqual(self.factory.call_count, 1)

    def test_prepare_cannot_overwrite_existing_run(self):
        self.prepare()
        count = self.storage.commit_count
        with self.assertRaises(FileExistsError):
            self.prepare()
        self.assertEqual(self.storage.commit_count, count)

    def test_expired_fixture_is_rejected_before_credential_factory(self):
        self.prepare()
        self.clock.advance(timedelta(seconds=301))
        with self.assertRaises(demo.DemoRefused) as caught:
            self.send()
        self.assertEqual(caught.exception.code, 'expired_fixture')
        self.factory.assert_not_called()

    def test_wrong_uid_is_rejected_before_credentials(self):
        self.prepare()
        with self.assertRaises(demo.DemoRefused) as caught:
            self.send(uid='other-caretaker')
        self.assertEqual(caught.exception.code, 'uid_mismatch')
        self.factory.assert_not_called()

    def test_multiple_registrations_refuse_single_phone_preparation(self):
        upsert_android_device_registration(
            self.storage, project_id=FCM_PROJECT_ID, owner_uid=CARETAKER,
            installation_id='synthetic-other-phone', registration_token='synthetic-other-token',
            android_app_id='com.example.efrps_mobile', now=self.clock.now(),
        )
        with self.assertRaises(demo.DemoRefused) as caught:
            self.prepare()
        self.assertEqual(caught.exception.code, 'no_single_active_registration')

    def test_invalid_run_cannot_traverse_outside_state_root(self):
        for run in ('../secrets', '', 'A' * 32, 'a' * 33):
            with self.assertRaises(demo.DemoRefused):
                demo._run_path(self.root, run)

    def test_default_mode_has_no_credentials_or_network(self):
        output = io.StringIO()
        with mock.patch.object(demo, 'EmulatorFirestoreStorage', side_effect=AssertionError('network')), \
             mock.patch.object(demo, '_real_transport', side_effect=AssertionError('credentials')), \
             redirect_stdout(output):
            demo.main([])
        self.assertIn('no_credentials_no_network', output.getvalue())

    def test_wrong_emulator_port_is_rejected_before_storage_or_credentials(self):
        with mock.patch.dict(os.environ, {'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8270'}), \
             mock.patch.object(demo, 'EmulatorFirestoreStorage') as storage, \
             mock.patch.object(demo, '_real_transport') as credentials:
            with self.assertRaises(SystemExit):
                demo.main(['--prepare', '--caretaker-uid', CARETAKER])
        storage.assert_not_called()
        credentials.assert_not_called()


if __name__ == '__main__':
    unittest.main()
