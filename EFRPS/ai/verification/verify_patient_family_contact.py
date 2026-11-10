"""Focused fake owner settings, conditional save and saved-recipient dispatch."""

import io
import unittest
from contextlib import redirect_stdout
from unittest.mock import Mock, patch

from ai.runtime.records.family_email_alerts import FamilyEmailRefused, family_email_contact_path
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow
from ai.runtime.records.production_auth_verifier import ProductionAuthRejected
from ai.verification import verify_authenticated_patient_monitoring as fixtures
from ai.verification import shared_emergency_demo as shared


class PatientFamilyContactTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.PatientMonitoringTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.storage, self.service = self.fixture.storage, self.fixture.service
        self.path = family_email_contact_path(fixtures.PATIENT)

    def request(self, action='family_contact', uid=fixtures.PATIENT, **fields):
        return self.service.handle(uid, {'action': action, **fields})

    def save(self, email='saved@example.invalid', enabled=True, revision=None):
        return self.request('save_family_contact', email=email, enabled=enabled, revision=revision)

    def test_saved_settings_reopen_and_stale_editor_cannot_overwrite(self):
        before = self.storage.get(f'users/{fixtures.PATIENT}').data
        self.assertEqual(self.request()[1]['result'], {'email': None, 'enabled': False, 'revision': None})
        status, reply = self.save(email=' saved@example.invalid ')
        self.assertEqual(status, 200)
        saved = reply['result']
        self.assertEqual(saved['email'], 'saved@example.invalid')
        self.assertEqual(self.storage.get(f'users/{fixtures.PATIENT}').data, before)
        # Recreate the API, independently of any link or current monitoring run.
        self.service = type(self.service)(self.storage, self.fixture.verifier, clock=self.fixture.clock.now)
        self.assertEqual(self.request()[1]['result'], saved)
        self.assertEqual(self.save(email='new@example.invalid', revision=saved['revision'])[0], 200)
        self.assertEqual(self.save(email='stale@example.invalid', revision=saved['revision'])[0], 409)
        self.assertEqual(self.storage.get(self.path).data['email'], 'new@example.invalid')

    def test_invalid_addresses_payload_roles_and_revoked_identity_never_write(self):
        before = self.storage.snapshot()
        for email in ('bad', 'a@example.invalid\r\nBcc: b@example.invalid', 'a@example.invalid,b@example.invalid'):
            self.assertEqual(self.save(email=email)[0], 400)
        self.assertEqual(self.save(enabled='true')[0], 400)
        self.assertEqual(self.request(ownerUid='other')[0], 400)
        self.assertEqual(self.request(uid=fixtures.CARETAKER)[0], 403)
        self.fixture.put('users/other-patient', {'role': 'patient', 'status': 'active'})
        other = self.request(uid='other-patient')
        self.assertEqual(other[1]['result']['email'], None)
        self.assertIsNone(self.storage.get(self.path))
        self.fixture.verifier.verify.side_effect = ProductionAuthRejected('revoked')
        self.assertEqual(self.save()[0], 401)
        self.assertEqual({k: v for k, v in self.storage.snapshot().items() if k != 'users/other-patient'}, before)

    def test_role_revocation_during_atomic_save_prevents_contact_write(self):
        def revoke(_ops):
            self.storage.fail_before_commit = None
            self.fixture.put(f'users/{fixtures.PATIENT}', {'role': 'patient', 'status': 'disabled'})
        self.storage.fail_before_commit = revoke
        self.assertEqual(self.save()[0], 403)
        self.assertIsNone(self.storage.get(self.path))

    def prepare(self):
        return shared.prepare_shared_run(
            self.storage, uid=fixtures.CARETAKER, clock=self.fixture.clock,
            state_root=self.fixture.root, run_id=fixtures.RUN,
            patient_uid=fixtures.PATIENT, locked_monitoring=True,
        )

    def release(self):
        self.assertEqual(self.fixture.request('monitoring_ready', location=fixtures.FIX)[0], 200)
        stored_run_workflow(self.storage, fixtures.RUN, clock=self.fixture.clock.now).trigger_monitoring_fall()

    def test_real_processor_dispatch_uses_latest_saved_contact_and_never_replays(self):
        saved = self.save()[1]['result']
        original = self.storage.get(self.path)
        manifest = self.prepare()  # No recipient argument or operator inbox prompt.
        self.assertEqual(self.storage.get(self.path), original)
        self.release()
        self.assertEqual(self.save(email='edited@example.invalid', revision=saved['revision'])[0], 200)
        messages = []
        options = dict(run_id=fixtures.RUN, clock=self.fixture.clock, state_root=self.fixture.root,
                       transport_factory=lambda: lambda address, incident: messages.append((address, incident)))
        self.assertEqual(shared.send_shared_email(self.storage, **options), 'accepted')
        self.assertEqual(messages, [('edited@example.invalid', manifest['fallDocumentId'])])
        with self.assertRaisesRegex(FamilyEmailRefused, 'attempt_already_recorded'):
            shared.send_shared_email(self.storage, **options)
        self.assertEqual(len(messages), 1)

    def test_opt_out_preserved_by_preparation_and_only_email_is_blocked(self):
        self.assertEqual(self.save(enabled=False)[0], 200)
        original = self.storage.get(self.path)
        self.prepare()
        self.assertEqual(self.storage.get(self.path), original)
        self.release()  # Monitoring/fall still works with family email disabled.
        sender = Mock(side_effect=AssertionError('Disabled email must never initialize transport'))
        with self.assertRaisesRegex(FamilyEmailRefused, 'recipient_unavailable'):
            shared.send_shared_email(self.storage, run_id=fixtures.RUN, clock=self.fixture.clock,
                                     state_root=self.fixture.root, transport_factory=sender)
        sender.assert_not_called()

    def test_cli_real_patient_mode_never_prompts_for_an_inbox(self):
        with patch.object(shared, 'EmulatorFirestoreStorage', return_value=self.storage), \
                patch.object(shared, 'require_firestore_host', return_value='127.0.0.1:8280'), \
                patch.object(shared, 'prepare_shared_run', return_value={'fallDocumentId': 'b' * 64}) as prepare, \
                patch('sys.stdin.isatty', return_value=True), \
                patch('builtins.input', side_effect=AssertionError('No inbox prompt')), redirect_stdout(io.StringIO()):
            shared.main(['--prepare-patient-monitoring', '--patient-uid', fixtures.PATIENT])
        self.assertIsNone(prepare.call_args.kwargs['recipient'])


if __name__ == '__main__':
    unittest.main()
