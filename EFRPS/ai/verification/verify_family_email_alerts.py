"""Focused offline checks for the family email delivery slice."""

import unittest
from datetime import timedelta
from unittest.mock import patch

from ai.runtime.records.fall_response import (
    SystemUtcClock, fall_path, workflow_projection_path,
)
from ai.runtime.records.family_email_alerts import (
    FamilyEmailRefused, family_email_attempt_path, family_email_contact_path,
    send_family_email_once,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.family_email_demo import TEST_SUBJECT, _gmail_send, _send_fixture, prepare_fixture


class FamilyEmailAlertsTest(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.clock = SystemUtcClock()
        self.run = 'a' * 32
        self.patient = f'emu_family_{self.run}'
        self.recipient = 'family@example.invalid'
        self.fall = prepare_fixture(
            self.storage, recipient=self.recipient, clock=self.clock, run_id=self.run,
        )
        self.attempt = family_email_attempt_path(self.patient, self.fall)
        self.sent = []

    def test_completed_processor_fall_sends_to_one_recipient_and_blocks_replay(self):
        status = _send_fixture(
            self.storage, run_id=self.run, clock=self.clock, send=self.sent.append,
        )
        self.assertEqual(status, 'accepted')
        with self.assertRaisesRegex(FamilyEmailRefused, '^attempt_already_recorded$'):
            self._send()
        self.assertEqual(self.sent, [self.recipient])
        self.assertNotIn(self.recipient, str(self.storage.get(self.attempt).data))

    def test_ineligible_contact_or_fall_and_expiry_stop_before_claim(self):
        contact_path = family_email_contact_path(self.patient)
        workflow_path = workflow_projection_path(self.patient, self.fall)
        cases = [
            (contact_path, {'enabled': False}, 'recipient_unavailable'),
            (contact_path, {'patientId': 'someone_else'}, 'recipient_unavailable'),
            (contact_path, {'email': 'family@example.invalid\r\nBcc: other@example.invalid'}, 'invalid_email'),
            (workflow_path, {'action': 'IM_OK'}, 'emergency_not_ready'),
            (fall_path(self.patient, self.fall), {'status': 'POSSIBLE_FALL'}, 'emergency_not_ready'),
        ]
        for path, changes, reason in cases:
            with self.subTest(reason=reason):
                current = self.storage.get(path)
                self._replace(path, {**current.data, **changes})
                with self.assertRaisesRegex(FamilyEmailRefused, f'^{reason}$'):
                    self._send()
                self._replace(path, current.data)
        with self.assertRaisesRegex(FamilyEmailRefused, '^emergency_expired$'):
            self._send(clock=lambda: self.clock.now() + timedelta(minutes=6))
        self.assertEqual(self.sent, [])
        self.assertIsNone(self.storage.get(self.attempt))

    def test_contact_disabled_at_claim_cancels_before_transport(self):
        path = family_email_contact_path(self.patient)
        contact = self.storage.get(path)

        def disable_contact(ops):
            if ops[0].path == self.attempt:
                self.storage.fail_before_commit = None
                self._replace(path, {**contact.data, 'enabled': False})

        self.storage.fail_before_commit = disable_contact
        self.assertEqual(self._send(), 'cancelled_before_send')
        self.assertEqual(self.sent, [])

    def test_lost_transport_response_blocks_replay(self):
        def lose_response(recipient):
            self.sent.append(recipient)
            raise TimeoutError('synthetic uncertainty')

        self.assertEqual(self._send(send=lose_response), 'send_uncertain')
        with self.assertRaisesRegex(FamilyEmailRefused, '^attempt_already_recorded$'):
            self._send()
        self.assertEqual(self.sent, [self.recipient])

    @patch('ai.verification.family_email_demo.smtplib.SMTP_SSL')
    def test_gmail_adapter_uses_tls_and_only_the_explicit_recipient(self, smtp_class):
        smtp = smtp_class.return_value
        smtp.send_message.return_value = {}
        sender = 'sender@gmail.com'
        _gmail_send(sender, 'synthetic-password', self.recipient)
        self.assertEqual(smtp_class.call_args.args, ('smtp.gmail.com', 465))
        self.assertTrue(smtp_class.call_args.kwargs['context'].check_hostname)
        smtp.login.assert_called_once_with(sender, 'synthetic-password')
        message = smtp.send_message.call_args.args[0]
        self.assertEqual(message['Subject'], TEST_SUBJECT)
        self.assertEqual(message['To'], self.recipient)
        self.assertEqual(smtp.send_message.call_args.kwargs['to_addrs'], [self.recipient])
        smtp.close.assert_called_once()

    def _replace(self, path, data):
        self.storage.commit([WriteOp(path, data, expected_version=self.storage.get(path).version)])

    def _send(self, *, clock=None, send=None):
        return send_family_email_once(
            self.storage, patient_id=self.patient, fall_document_id=self.fall,
            clock=clock or self.clock.now, send=send or self.sent.append,
        )


if __name__ == '__main__':
    unittest.main()
