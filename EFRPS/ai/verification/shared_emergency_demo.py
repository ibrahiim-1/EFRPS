"""One processor incident across push, email, and hospital assignment."""

import json
import os
import sys
import uuid
from tempfile import TemporaryDirectory

from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.family_email_alerts import (
    FamilyEmailRefused, family_email_contact_path, preflight_family_email,
    require_email_address, send_family_email_once,
)
from ai.runtime.records.fcm_http_v1 import FCM_PROJECT_ID, FcmHttpResponse
from ai.runtime.records.hospital_demo_workflow import HospitalDemoRefused, HospitalDemoWorkflow
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification import authenticated_emergency_phone_demo as phone
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, AuthenticatedEnrollmentRefused, parse_options, require_firestore_host,
)
from ai.verification.family_email_demo import _gmail_send, build_test_message, prompt_gmail_credentials
from ai.verification.hospital_emulator_demo import HospitalDemoServer

_CARETAKER = 'synthetic-shared-caretaker'
_FAMILY_INBOX = 'family@example.invalid'
_EMAIL_SENDER = 'efrps@example.invalid'
STATE_ROOT = phone.STATE_ROOT.with_name('shared_emergency_demo')
_OPTIONS = {
    '--prepare': {'--caretaker-uid'},
    '--send-push': {'--run', '--caretaker-uid', '--fcm-credentials'},
    '--send-email': {'--run'},
    '--serve-hospital': {'--run'},
}


class SharedDemoRefused(RuntimeError):
    pass


def prepare_shared_run(storage, *, uid, recipient, clock, state_root, run_id, engine_for_patient=None):
    recipient = require_email_address(recipient)
    manifest = phone.prepare_fixture(
        storage, uid=uid, clock=clock, state_root=state_root, run_id=run_id,
        engine_for_patient=engine_for_patient,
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


def _ready_run(storage, *, run_id, clock, state_root):
    manifest = phone.read_fixture_manifest(state_root, run_id)
    hospital = HospitalDemoWorkflow(storage, run_id, clock=clock.now, shared_emergency=True)
    snapshot = hospital.execute(actor='admin', action='view')
    if (
        manifest.get('patientId') != hospital.patient_id
        or manifest.get('linkId') != f'rel_emergency_{run_id}'
        or manifest.get('fallDocumentId') != snapshot['incidentId']
    ):
        raise SharedDemoRefused('incident_id_mismatch')
    return manifest, hospital


def send_shared_push(storage, *, uid, run_id, clock, transport_factory, state_root):
    _ready_run(storage, run_id=run_id, clock=clock, state_root=state_root)
    return phone.send_fixture(
        storage, uid=uid, run_id=run_id, clock=clock,
        transport_factory=transport_factory, state_root=state_root,
    )


def send_shared_email(storage, *, run_id, clock, transport_factory, state_root):
    manifest, _ = _ready_run(storage, run_id=run_id, clock=clock, state_root=state_root)
    patient, incident = manifest['patientId'], manifest['fallDocumentId']
    recipient = preflight_family_email(
        storage, patient_id=patient, fall_document_id=incident, now=clock.now(),
    )
    send = transport_factory()
    return send_family_email_once(
        storage, patient_id=patient, fall_document_id=incident, clock=clock.now,
        expected_recipient=recipient, send=lambda address: send(address, incident),
    )


def _gmail_transport():
    sender, password = prompt_gmail_credentials()
    return lambda recipient, incident: _gmail_send(
        sender, password, recipient, incident_id=incident,
    )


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


def run_dry_demo(*, clock, state_root, run_id, storage=None, engine_for_patient=None):
    storage = InMemoryRecordStorage() if storage is None else storage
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
        state_root=state_root, run_id=run_id, engine_for_patient=engine_for_patient,
    )
    incident_id = manifest['fallDocumentId']

    push = _FakeFcm()
    summary = send_shared_push(
        storage, uid=_CARETAKER, run_id=run_id, clock=clock,
        transport_factory=lambda: (push, push.post), state_root=state_root,
    )
    if summary.targets_accepted != 1 or summary.errors or len(push.payloads) != 1:
        raise SharedDemoRefused('fake_push_failed')

    messages = []

    def fake_mail(recipient, incident):
        messages.append(build_test_message(_EMAIL_SENDER, recipient, incident_id=incident))

    mail_result = send_shared_email(
        storage, run_id=run_id, clock=clock, state_root=state_root,
        transport_factory=lambda: fake_mail,
    )
    if mail_result != 'accepted' or len(messages) != 1 or messages[0]['To'] != _FAMILY_INBOX:
        raise SharedDemoRefused('fake_email_failed')
    email_ids = [
        line.removeprefix('Incident ID: ') for line in messages[0].get_content().splitlines()
        if line.startswith('Incident ID: ')
    ]

    _, hospital = _ready_run(storage, run_id=run_id, clock=clock, state_root=state_root)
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


def _dry_run(clock):
    with TemporaryDirectory(prefix='efrps-shared-demo-') as state_root:
        ids = run_dry_demo(clock=clock, state_root=state_root, run_id=uuid.uuid4().hex)
    print('fixture=synthetic_fall processor=real storage=in_memory push=fake email=fake')
    for label, value in ids.items():
        print(f'{label}={value}')
    print('shared_incident_ids=match other_hospital=denied')


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    clock = SystemUtcClock()
    try:
        if args in ([], ['--dry-run']):
            _dry_run(clock)
            return
        mode = args[0]
        if mode not in _OPTIONS:
            raise AuthenticatedEnrollmentRefused('invalid_arguments')
        options = parse_options(args, switches={mode}, values=_OPTIONS[mode])
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        if mode == '--prepare':
            if not sys.stdin.isatty():
                raise SharedDemoRefused('interactive_usage_required')
            recipient = input('Test inbox you control (email): ').strip()
            run_id = uuid.uuid4().hex
            result = prepare_shared_run(
                storage, uid=options['--caretaker-uid'], recipient=recipient,
                clock=clock, state_root=STATE_ROOT, run_id=run_id,
            )
            print('fixture=shared_synthetic_fall storage=local_emulator no_send')
            print(f'run_id={run_id}')
            print(f"incident_id={result['fallDocumentId']}")
            return

        run_id = options['--run']
        if mode == '--send-push':
            result = send_shared_push(
                storage, uid=options['--caretaker-uid'], run_id=run_id, clock=clock,
                state_root=STATE_ROOT, transport_factory=lambda: phone._real_transport(
                    options['--fcm-credentials'],
                ),
            )
            print(f'worker_attempts={result.targets_attempted} fcm_accepted={result.targets_accepted} errors={len(result.errors)}')
            print('acceptance_is_not_phone_receipt no_automatic_retry')
            if result.targets_accepted != 1 or result.errors:
                raise SystemExit(2)
        elif mode == '--send-email':
            result = send_shared_email(
                storage, run_id=run_id, clock=clock, state_root=STATE_ROOT,
                transport_factory=_gmail_transport,
            )
            print(f'family_email={result} no_automatic_retry')
            if result != 'accepted':
                raise SystemExit(2)
            print('smtp_acceptance_is_not_inbox_receipt')
        else:
            manifest, hospital = _ready_run(storage, run_id=run_id, clock=clock, state_root=STATE_ROOT)
            with HospitalDemoServer(hospital) as server:
                print(f'hospital_demo_ready host=127.0.0.1 port={server.server_port} run_id={run_id}', flush=True)
                print(f"incident_id={manifest['fallDocumentId']}", flush=True)
                server.serve_forever()
    except (AuthenticatedEnrollmentRefused, phone.DemoRefused) as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except (FamilyEmailRefused, HospitalDemoRefused, SharedDemoRefused) as exc:
        print(f'FAIL {exc}', file=sys.stderr)
        raise SystemExit(2) from None
    except KeyboardInterrupt:
        if args[:1] != ['--serve-hospital']:
            raise SystemExit(130) from None
    except Exception:
        print('FAIL shared_demo_unavailable', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
