"""One processor incident across fake push, fake email, and hospital assignment."""

import json
import sys
import uuid
from tempfile import TemporaryDirectory

from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.family_email_alerts import (
    family_email_contact_path, require_email_address, send_family_email_once,
)
from ai.runtime.records.fcm_http_v1 import FCM_PROJECT_ID, FcmHttpResponse
from ai.runtime.records.hospital_demo_workflow import HospitalDemoRefused, HospitalDemoWorkflow
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification import authenticated_emergency_phone_demo as phone
from ai.verification.family_email_demo import build_test_message

_CARETAKER = 'synthetic-shared-caretaker'
_FAMILY_INBOX = 'family@example.invalid'
_EMAIL_SENDER = 'efrps@example.invalid'


class SharedDemoRefused(RuntimeError):
    pass


def prepare_shared_run(storage, *, uid, recipient, clock, state_root, run_id):
    recipient = require_email_address(recipient)
    manifest = phone.prepare_fixture(
        storage, uid=uid, clock=clock, state_root=state_root, run_id=run_id,
    )
    patient = manifest['patientId']
    storage.commit([WriteOp(
        family_email_contact_path(patient),
        {'patientId': patient, 'email': recipient, 'enabled': True},
        require_absent=True,
    )])
    HospitalDemoWorkflow(storage, run_id, clock=clock.now, shared_emergency=True).create(
        manifest['fallDocumentId'],
    )
    return manifest


class _FakeFcm:
    def __init__(self):
        self.payloads = []

    def fetch_access_token(self, *, timeout_seconds):
        return 'synthetic-shared-access'

    def post(self, url, body, headers, timeout):
        self.payloads.append(json.loads(body)['message']['data'])
        return FcmHttpResponse(
            200, json.dumps({'name': f'projects/{FCM_PROJECT_ID}/messages/shared-demo'}).encode(),
        )


def run_dry_demo(*, clock, state_root, run_id):
    storage = InMemoryRecordStorage()
    storage.commit([WriteOp(
        f'users/{_CARETAKER}', {'role': 'caretaker', 'status': 'active'}, require_absent=True,
    )])
    upsert_android_device_registration(
        storage, project_id=FCM_PROJECT_ID, owner_uid=_CARETAKER,
        installation_id='synthetic-shared-install', registration_token='synthetic-shared-device',
        android_app_id='com.example.efrps_mobile', now=clock.now(),
    )
    manifest = prepare_shared_run(
        storage, uid=_CARETAKER, recipient=_FAMILY_INBOX, clock=clock,
        state_root=state_root, run_id=run_id,
    )
    incident_id = manifest['fallDocumentId']

    push = _FakeFcm()
    summary = phone.send_fixture(
        storage, uid=_CARETAKER, run_id=run_id, clock=clock,
        transport_factory=lambda: (push, push.post), state_root=state_root,
    )
    if summary.targets_accepted != 1 or summary.errors or len(push.payloads) != 1:
        raise SharedDemoRefused('fake_push_failed')

    messages = []

    def fake_mail(recipient):
        messages.append(build_test_message(_EMAIL_SENDER, recipient, incident_id=incident_id))

    mail_result = send_family_email_once(
        storage, patient_id=manifest['patientId'], fall_document_id=incident_id,
        clock=clock.now, send=fake_mail,
    )
    if mail_result != 'accepted' or len(messages) != 1 or messages[0]['To'] != _FAMILY_INBOX:
        raise SharedDemoRefused('fake_email_failed')
    email_ids = [
        line.removeprefix('Incident ID: ') for line in messages[0].get_content().splitlines()
        if line.startswith('Incident ID: ')
    ]

    hospital = HospitalDemoWorkflow(storage, run_id, clock=clock.now, shared_emergency=True)
    hospital.execute(actor='admin', action='assign', run_id=run_id, hospital='city')
    try:
        hospital.execute(actor='riverside', action='view')
    except HospitalDemoRefused as exc:
        if exc.status != 403:
            raise
    else:
        raise SharedDemoRefused('unexpected_hospital_access')
    assigned = hospital.execute(actor='city', action='view')

    ids = {
        'incident_id': incident_id,
        'caretaker_push_incident_id': push.payloads[0].get('fallDocumentId'),
        'family_email_incident_id': email_ids[0] if len(email_ids) == 1 else None,
        'hospital_assignment_incident_id': assigned['incidentId'],
    }
    if any(value != incident_id for value in ids.values()):
        raise SharedDemoRefused('incident_id_mismatch')
    if len(storage.list_documents(f"patients/{manifest['patientId']}/fallEvents")) != 1:
        raise SharedDemoRefused('unexpected_fall_count')
    return ids


def main():
    if sys.argv[1:] not in ([], ['--dry-run']):
        print('usage: python -m ai.verification.shared_emergency_demo --dry-run', file=sys.stderr)
        raise SystemExit(2)
    try:
        with TemporaryDirectory(prefix='efrps-shared-demo-') as state_root:
            ids = run_dry_demo(clock=SystemUtcClock(), state_root=state_root, run_id=uuid.uuid4().hex)
    except SharedDemoRefused as exc:
        print(f'FAIL {exc}', file=sys.stderr)
        raise SystemExit(2) from None
    print('fixture=synthetic_fall processor=real storage=in_memory push=fake email=fake')
    for label, value in ids.items():
        print(f'{label}={value}')
    print('shared_incident_ids=match other_hospital=denied')


if __name__ == '__main__':
    main()
