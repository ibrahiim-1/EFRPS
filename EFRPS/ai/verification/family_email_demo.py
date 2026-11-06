"""Prepare a local synthetic fall and explicitly send one test email."""

from __future__ import annotations

import getpass
import os
import re
import smtplib
import ssl
import sys
import uuid
from email.message import EmailMessage

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import SystemUtcClock, workflows_collection_path
from ai.runtime.records.family_email_alerts import (
    FamilyEmailRefused, family_email_contact_path, require_email_address, send_family_email_once,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host
from ai.verification.synthetic_emergency_fixture import prepare_synthetic_emergency

TEST_SUBJECT = 'EFRPS test: family emergency alert'
TEST_BODY = (
    'This is an EFRPS demonstration email for a simulated fall. '
    'No action is required.'
)


def _patient_id(run_id: str) -> str:
    if re.fullmatch(r'[0-9a-f]{32}', run_id) is None:
        raise FamilyEmailRefused('invalid_run')
    return f'emu_family_{run_id}'


def prepare_fixture(storage, *, recipient: str, clock, run_id: str) -> str:
    recipient = require_email_address(recipient)
    patient_id = _patient_id(run_id)
    contact = WriteOp(family_email_contact_path(patient_id), {
        'patientId': patient_id, 'email': recipient, 'enabled': True,
    }, require_absent=True)
    try:
        return prepare_synthetic_emergency(
            storage, patient_id=patient_id, run_id=run_id, install_id='family_demo',
            clock=clock, additional_writes=(contact,),
        )
    except PublicationValidationError:
        raise FamilyEmailRefused('fixture_not_ready') from None


def _send_fixture(storage, *, run_id: str, clock, send) -> str:
    patient_id = _patient_id(run_id)
    workflows = storage.list_documents(workflows_collection_path(patient_id))
    if len(workflows) != 1:
        raise FamilyEmailRefused('fixture_not_ready')
    return send_family_email_once(
        storage, patient_id=patient_id, fall_document_id=workflows[0][0],
        clock=clock.now, send=send,
    )


def build_test_message(
    sender: str, recipient: str, *, incident_id: str | None = None,
) -> EmailMessage:
    if incident_id is not None and re.fullmatch(r'[0-9a-f]{64}', incident_id) is None:
        raise FamilyEmailRefused('invalid_incident_id')
    message = EmailMessage()
    message['From'] = sender
    message['To'] = recipient
    message['Subject'] = TEST_SUBJECT
    body = TEST_BODY if incident_id is None else f'{TEST_BODY}\n\nIncident ID: {incident_id}'
    message.set_content(body)
    return message


def _gmail_send(
    sender: str, password: str, recipient: str, *, incident_id: str | None = None,
) -> None:
    message = build_test_message(sender, recipient, incident_id=incident_id)
    smtp = smtplib.SMTP_SSL('smtp.gmail.com', 465, timeout=12, context=ssl.create_default_context())
    try:
        smtp.login(sender, password)
        if smtp.send_message(message, from_addr=sender, to_addrs=[recipient]):
            raise FamilyEmailRefused('smtp_refused')
    finally:
        smtp.close()


def prompt_gmail_credentials() -> tuple[str, str]:
    if not sys.stdin.isatty():
        raise FamilyEmailRefused('interactive_usage_required')
    sender = require_email_address(input('Test Gmail sender address: ').strip())
    if not sender.lower().endswith(('@gmail.com', '@googlemail.com')):
        raise FamilyEmailRefused('gmail_sender_required')
    password = getpass.getpass('Google App Password (hidden): ').replace(' ', '')
    if re.fullmatch(r'[A-Za-z0-9]{16}', password) is None:
        raise FamilyEmailRefused('invalid_app_password')
    return sender, password


def main() -> None:
    args = sys.argv[1:]
    clock = SystemUtcClock()
    try:
        if args in ([], ['--dry-run']):
            storage = InMemoryRecordStorage()
            run_id = uuid.uuid4().hex
            prepare_fixture(storage, recipient='family@example.invalid', clock=clock, run_id=run_id)
            messages: list[str] = []
            status = _send_fixture(storage, run_id=run_id, clock=clock, send=messages.append)
            if status != 'accepted' or messages != ['family@example.invalid']:
                raise FamilyEmailRefused('dry_run_failed')
            print('fixture=synthetic_fall transport=fake messages=1 no_network')
            return

        preparing = args == ['--prepare']
        sending = len(args) == 3 and args[:2] == ['--send-one', '--run']
        if not (preparing or sending) or not sys.stdin.isatty():
            raise FamilyEmailRefused('interactive_usage_required')
        if sending:
            _patient_id(args[2])
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        if preparing:
            recipient = input('Test inbox you control (email): ').strip()
            run_id = uuid.uuid4().hex
            prepare_fixture(storage, recipient=recipient, clock=clock, run_id=run_id)
            print('fixture=synthetic_fall storage=local_emulator no_send')
            print(f'run_id={run_id}')
            return

        sender, password = prompt_gmail_credentials()
        status = _send_fixture(
            storage, run_id=args[2], clock=clock,
            send=lambda recipient: _gmail_send(sender, password, recipient),
        )
        print(f'family_email={status} no_automatic_retry')
        if status != 'accepted':
            raise SystemExit(2)
        print('smtp_acceptance_is_not_inbox_receipt')
    except FamilyEmailRefused as exc:
        print(f'FAIL {exc}', file=sys.stderr)
        raise SystemExit(2) from None
    except (Exception, KeyboardInterrupt):
        print('FAIL family_email_demo_stopped', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
