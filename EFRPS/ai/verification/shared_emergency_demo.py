"""One processor incident across push, email, and hospital assignment."""

import json
import os
import sys
import uuid
from tempfile import TemporaryDirectory
from threading import Event, Thread

from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.caretaker_emergency_alerts import format_alert_created_at
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.family_email_alerts import (
    FamilyEmailRefused, family_email_contact_path, preflight_family_email,
    require_email_address, send_family_email_once,
)
from ai.runtime.records.fcm_http_v1 import FCM_PROJECT_ID, FcmHttpResponse
from ai.runtime.records.hospital_demo_workflow import HospitalDemoRefused, HospitalDemoWorkflow, stored_run_workflow
from ai.runtime.records.authenticated_patient_monitoring import patient_link
from ai.runtime.records.patient_family_contact import saved_family_contact
from ai.runtime.records.authenticated_hospital_access import _GuardedStorage
from ai.runtime.records.storage import InMemoryRecordStorage, PreconditionFailed, WriteOp
from ai.verification import authenticated_emergency_phone_demo as phone
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, AuthenticatedEnrollmentRefused, parse_options, require_firestore_host,
)
from ai.verification.family_email_demo import _gmail_send, build_test_message, prompt_gmail_credentials
from ai.verification.hospital_emulator_demo import HospitalDemoServer, print_monitoring_snapshot

_CARETAKER = 'synthetic-shared-caretaker'
_FAMILY_INBOX = 'family@example.invalid'
_EMAIL_SENDER = 'efrps@example.invalid'
STATE_ROOT = phone.STATE_ROOT.with_name('shared_emergency_demo')
_OPTIONS = {
    '--prepare': {'--caretaker-uid'},
    '--prepare-monitoring': {'--caretaker-uid'},
    '--prepare-patient-monitoring': {'--patient-uid'},
    '--trigger-monitoring': {'--run'},
    '--inspect-monitoring': {'--run'},
    '--send-push': {'--run', '--caretaker-uid', '--fcm-credentials'},
    '--send-email': {'--run'},
    '--serve-hospital': {'--run'},
    '--serve-auto-fake': {'--run'},
    '--serve-auto': {'--run', '--caretaker-uid', '--fcm-credentials'},
    '--inspect-auto': {'--run'},
}


class SharedDemoRefused(RuntimeError):
    pass


def prepare_shared_run(
    storage, *, uid, recipient=None, clock, state_root, run_id,
    engine_for_patient=None, locked_monitoring=False, patient_uid=None,
    expected_binding='operator', app_prepared=False, expected_link=None, confirmation=None,
):
    saved_contact_only = patient_uid is not None and recipient is None
    if patient_uid is not None:
        caretaker, link, guards = patient_link(storage, patient_uid)
        if caretaker != uid or not locked_monitoring or expected_link is not None and link != expected_link:
            raise SharedDemoRefused('patient_link_mismatch')
        contact = saved_family_contact(storage, patient_uid)
        if not saved_contact_only and contact is not None and contact.data != {
                'patientId': patient_uid, 'email': recipient, 'enabled': True}:
            raise SharedDemoRefused('existing_family_contact_conflict')
        storage = _GuardedStorage(storage, guards)
    if not saved_contact_only:
        recipient = require_email_address(recipient)
    manifest = phone.prepare_fixture(
        storage, uid=uid, clock=clock, state_root=state_root, run_id=run_id,
        engine_for_patient=engine_for_patient, patient_uid=patient_uid, confirmation=confirmation,
    )
    patient = manifest['patientId']
    if not saved_contact_only:
        contact_path = family_email_contact_path(patient)
        existing_contact = storage.get(contact_path)
        contact = {'patientId': patient, 'email': recipient, 'enabled': True}
        if existing_contact is None:
            storage.commit([WriteOp(contact_path, contact, require_absent=True)])
        elif existing_contact.data != contact:
            raise SharedDemoRefused('existing_family_contact_conflict')
    hospital = HospitalDemoWorkflow(storage, run_id, clock=clock.now, shared_emergency=True, patient_id=patient_uid)
    hospital.create(
        manifest['fallDocumentId'],
        patient_location=not locked_monitoring,
        locked_monitoring=locked_monitoring,
        registered_hospitals=locked_monitoring,
    )
    if patient_uid is not None:
        current = storage.get(hospital.path)
        binding_path = f'patientMonitoringBindings/{patient}'
        old_binding = storage.get(binding_path)
        if expected_binding != 'operator' and (
                None if old_binding is None else old_binding.data) != expected_binding:
            raise SharedDemoRefused('monitoring_binding_changed')
        if old_binding is not None and (old_binding.data.get('ownerUid') != patient
                                       or old_binding.data.get('schemaVersion') != 1):
            raise SharedDemoRefused('existing_monitoring_binding_conflict')
        mapping = f'patients/{patient}/hospitalIncidentRuns/{manifest["fallDocumentId"]}'
        storage.commit([
            WriteOp(hospital.path, {**current.data, 'sourceLinkId': link,
                    **({'appPrepared': True} if app_prepared else {})}, expected_version=current.version),
            WriteOp(binding_path, {'schemaVersion': 1, 'ownerUid': patient, 'runId': run_id,
                                  'linkId': link, 'active': True}, require_absent=old_binding is None,
                    expected_version=None if old_binding is None else old_binding.version),
            WriteOp(mapping, {'patientId': patient, 'fallDocumentId': manifest['fallDocumentId'], 'runId': run_id},
                    require_absent=True),
        ])
    if not locked_monitoring:
        hospital.execute(actor='patient', action='location', run_id=run_id, location={
            'status': 'captured', 'latitude': 33.70, 'longitude': 73.05, 'accuracyM': 15,
        })
    return manifest


def _ready_run(storage, *, run_id, clock, state_root, require_release=False):
    manifest = phone.read_fixture_manifest(state_root, run_id)
    hospital = stored_run_workflow(storage, run_id, clock=clock.now)
    snapshot = hospital.execute(actor='admin', action='view')
    if (
        manifest.get('patientId') != hospital.patient_id
        or (manifest.get('linkId') != f'rel_emergency_{run_id}' if 'patientAccountUid' not in manifest
            else manifest.get('patientAccountUid') != hospital.patient_id
            or storage.get(hospital.path).data.get('sourceLinkId') != manifest.get('linkId'))
        or manifest.get('fallDocumentId') != snapshot['incidentId']
    ):
        raise SharedDemoRefused('incident_id_mismatch')
    if require_release and snapshot.get('monitoringStatus') in ('waiting', 'ready'):
        raise SharedDemoRefused('monitoring_fall_not_triggered')
    return manifest, hospital, snapshot


def send_shared_push(storage, *, uid, run_id, clock, transport_factory, state_root):
    _ready_run(storage, run_id=run_id, clock=clock, state_root=state_root, require_release=True)
    return phone.send_fixture(
        storage, uid=uid, run_id=run_id, clock=clock,
        transport_factory=transport_factory, state_root=state_root,
    )


def send_shared_email(storage, *, run_id, clock, transport_factory, state_root, test_recipient=None):
    manifest, _, _ = _ready_run(
        storage, run_id=run_id, clock=clock, state_root=state_root, require_release=True,
    )
    patient, incident = manifest['patientId'], manifest['fallDocumentId']
    recipient = preflight_family_email(
        storage, patient_id=patient, fall_document_id=incident, now=clock.now(),
    )
    if test_recipient is not None and recipient != test_recipient:
        raise FamilyEmailRefused('test_recipient_mismatch')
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


def auto_attempts(storage, run_id):
    attempts = {}
    for channel in ('push', 'email'):
        stored = storage.get(f'sharedDemoAutomaticDispatch/{run_id}/attempts/{channel}')
        attempts[channel] = stored.data if stored is not None else None
    return attempts


class AutomaticSharedDispatch:
    """One durable automatic attempt per channel for a released demo run."""

    def __init__(
        self, storage, *, run_id, clock, state_root, delivery,
        push_factory, email_factory, uid=None, test_email_live=False, test_recipient=None,
    ):
        if delivery not in ('fake', 'live'):
            raise SharedDemoRefused('invalid_delivery_mode')
        if test_email_live and (delivery != 'fake' or (email_factory is not None and test_recipient is None)):
            raise SharedDemoRefused('invalid_test_email_mode')
        manifest, _, snapshot = _ready_run(
            storage, run_id=run_id, clock=clock, state_root=state_root,
        )
        if 'monitoringStatus' not in snapshot:
            raise SharedDemoRefused('monitoring_run_required')
        if uid is not None and uid != manifest['caretakerUid']:
            raise SharedDemoRefused('caretaker_uid_mismatch')
        self.storage, self.run_id, self.clock = storage, run_id, clock
        self.state_root, self.delivery = state_root, delivery
        self.uid = manifest['caretakerUid']
        self.incident_id = manifest['fallDocumentId']
        self.push_factory, self.email_factory = push_factory, email_factory
        self.email_delivery = 'live' if test_email_live else delivery
        self.test_recipient = require_email_address(test_recipient) if test_recipient is not None else None
        configuration = {
            'runId': run_id, 'incidentId': self.incident_id, 'delivery': delivery,
            **({'emailDelivery': self.email_delivery} if test_email_live else {}),
        }
        path = f'sharedDemoAutomaticDispatch/{run_id}'
        try:
            storage.commit([WriteOp(path, configuration, require_absent=True)])
        except PreconditionFailed:
            stored = storage.get(path)
            if stored is None or stored.data != configuration:
                raise SharedDemoRefused('delivery_mode_changed_use_fresh_run') from None

    def _send(self, channel):
        options = dict(run_id=self.run_id, clock=self.clock, state_root=self.state_root)
        if channel == 'push':
            result = send_shared_push(
                self.storage, uid=self.uid, transport_factory=self.push_factory, **options,
            )
            return 'accepted' if result.targets_accepted == 1 and not result.errors else 'uncertain'
        if self.email_factory is None:
            raise FamilyEmailRefused('test_email_authorization_unavailable')
        result = send_shared_email(self.storage, transport_factory=self.email_factory,
                                   test_recipient=self.test_recipient, **options)
        return {
            'accepted': 'accepted', 'send_uncertain': 'uncertain',
            'cancelled_before_send': 'refused',
        }[result]

    def tick(self):
        _, _, snapshot = _ready_run(
            self.storage, run_id=self.run_id, clock=self.clock, state_root=self.state_root,
        )
        if snapshot['monitoringStatus'] != 'triggered':
            return
        for channel in ('push', 'email'):
            path = f'sharedDemoAutomaticDispatch/{self.run_id}/attempts/{channel}'
            if self.storage.get(path) is not None:
                continue
            claim = {
                'runId': self.run_id, 'incidentId': self.incident_id,
                'channel': channel, 'delivery': self.email_delivery if channel == 'email' else self.delivery,
                'status': 'claimed',
                'startedAt': format_alert_created_at(self.clock.now()),
            }
            try:
                self.storage.commit([WriteOp(path, claim, require_absent=True)])
                stored = self.storage.get(path)
                if stored is None or stored.data != claim:
                    continue
            except Exception:
                # A competing worker or a lost commit response must not cause a send.
                continue
            try:
                status = self._send(channel)
            except (phone.DemoRefused, FamilyEmailRefused, SharedDemoRefused):
                status = 'refused'
            except Exception:
                status = 'uncertain'
            self.storage.commit([WriteOp(
                path, {**claim, 'status': status,
                       'finishedAt': format_alert_created_at(self.clock.now())},
                expected_version=stored.version,
            )])


class AutomaticSharedServer(HospitalDemoServer):
    def __init__(self, workflow, worker, **kwargs):
        self.worker = worker
        self._stopping = Event()
        self._worker_thread = None
        super().__init__(workflow, **kwargs)
        self.automatic_dispatch = True

    def __enter__(self):
        self._worker_thread = Thread(target=self._work, daemon=True)
        self._worker_thread.start()
        return self

    def _work(self):
        while not self._stopping.is_set():
            try:
                self.worker.tick()
            except Exception:
                print('automatic_dispatch_check_failed inspect_before_restarting', file=sys.stderr)
            self._stopping.wait(1)

    def server_close(self):
        self._stopping.set()
        if self._worker_thread is not None:
            self._worker_thread.join(timeout=30)
        super().server_close()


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


def run_dry_demo(
    *, clock, state_root, run_id, storage=None, engine_for_patient=None, locked_monitoring=False,
):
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
        locked_monitoring=locked_monitoring,
    )
    incident_id = manifest['fallDocumentId']
    _, hospital, _ = _ready_run(storage, run_id=run_id, clock=clock, state_root=state_root)
    assigned_actor, other_actor = 'city', 'riverside'
    if locked_monitoring:
        assigned_actor, other_actor = 'hreg-shared-near', 'hreg-shared-far'
        for hospital_id, latitude in ((assigned_actor, 33.71), (other_actor, 33.74)):
            hospital.directory.submit(hospital_id, {
                'name': hospital_id, 'email': _FAMILY_INBOX, 'contact': '0211234567',
                'address': 'Synthetic demo address', 'latitude': latitude, 'longitude': 73.05,
            })
            hospital.directory.update(hospital_id, 'review', 'approved')
        hospital.execute(actor='patient', action='monitoring_ready', run_id=run_id, location={
            'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
        })
        if hospital.trigger_monitoring_fall() != incident_id:
            raise SharedDemoRefused('incident_id_mismatch')
        hospital.execute(actor='patient', action='monitoring_location', run_id=run_id, location={
            'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
        })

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

    try:
        hospital.execute(actor=other_actor, action='view')
    except HospitalDemoRefused as exc:
        if exc.status != 403:
            raise
    else:
        raise SharedDemoRefused('unexpected_hospital_access')
    assigned = hospital.execute(actor=assigned_actor, action='view')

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


def _dry_run(clock, *, locked_monitoring=False):
    with TemporaryDirectory(prefix='efrps-shared-demo-') as state_root:
        ids = run_dry_demo(
            clock=clock, state_root=state_root, run_id=uuid.uuid4().hex, locked_monitoring=locked_monitoring,
        )
    print('fixture=synthetic_fall processor=real storage=in_memory push=fake email=fake')
    if locked_monitoring:
        print('hospital=registered location=injected locked_phone_outcome=simulated')
    for label, value in ids.items():
        print(f'{label}={value}')
    print('shared_incident_ids=match other_hospital=denied')


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    clock = SystemUtcClock()
    try:
        if args in ([], ['--dry-run'], ['--dry-run-monitoring']):
            _dry_run(clock, locked_monitoring=args == ['--dry-run-monitoring'])
            return
        mode = args[0]
        if mode not in _OPTIONS:
            raise AuthenticatedEnrollmentRefused('invalid_arguments')
        options = parse_options(args, switches={mode}, values=_OPTIONS[mode])
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        if mode in ('--prepare', '--prepare-monitoring', '--prepare-patient-monitoring'):
            if not sys.stdin.isatty():
                raise SharedDemoRefused('interactive_usage_required')
            run_id = uuid.uuid4().hex
            patient_uid = options.get('--patient-uid')
            recipient = None if patient_uid is not None else input('Test inbox you control (email): ').strip()
            caretaker_uid = options.get('--caretaker-uid')
            if patient_uid is not None:
                caretaker_uid, _, _ = patient_link(storage, patient_uid)
            result = prepare_shared_run(
                storage, uid=caretaker_uid, recipient=recipient,
                clock=clock, state_root=STATE_ROOT, run_id=run_id,
                locked_monitoring=mode != '--prepare', patient_uid=patient_uid,
            )
            print('fixture=shared_synthetic_fall storage=local_emulator no_send')
            if mode != '--prepare':
                print('monitoring=waiting_for_phone release=operator_trigger')
            if patient_uid is not None:
                source = ('authenticated_app_emulator_approval' if result.get('linkId', '').startswith('rel_applink_')
                          else 'operator_emulator_fixture')
                print(f'patient_identity=existing_uid link_source={source} not_production_link_verification')
                print('family_recipient=saved_patient_contact no_inbox_prompt')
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
            manifest, hospital, snapshot = _ready_run(storage, run_id=run_id, clock=clock, state_root=STATE_ROOT)
            if mode == '--trigger-monitoring':
                print(f'monitoring=triggered incident_id={hospital.trigger_monitoring_fall()}')
                return
            if mode == '--inspect-monitoring':
                print_monitoring_snapshot(snapshot)
                return
            if mode == '--inspect-auto':
                print(f"incident_id={manifest['fallDocumentId']}")
                for channel, attempt in auto_attempts(storage, run_id).items():
                    status = attempt['status'] if attempt else 'not_started'
                    delivery = attempt['delivery'] if attempt else 'none'
                    print(f'{channel} status={status} delivery={delivery}')
                print('acceptance_is_not_receipt no_automatic_retry')
                return
            server_type = HospitalDemoServer
            server_options = {}
            if mode in ('--serve-auto', '--serve-auto-fake'):
                fake = mode == '--serve-auto-fake'
                worker = AutomaticSharedDispatch(
                    storage, run_id=run_id, clock=clock, state_root=STATE_ROOT,
                    delivery='fake' if fake else 'live',
                    uid=None if fake else options['--caretaker-uid'],
                    push_factory=(
                        lambda: (fcm, fcm.post)
                        if fake else phone._real_transport(options['--fcm-credentials'])
                    ),
                    email_factory=lambda: email,
                )
                if fake:
                    fcm = _FakeFcm()
                    email = lambda recipient, incident: build_test_message(
                        _EMAIL_SENDER, recipient, incident_id=incident,
                    )
                else:
                    if not sys.stdin.isatty():
                        raise SharedDemoRefused('interactive_usage_required')
                    email = _gmail_transport()
                server_type, server_options = AutomaticSharedServer, {'worker': worker}
            with server_type(hospital, **server_options) as server:
                server.automatic_dispatch = 'monitoringStatus' in snapshot
                print(f'hospital_demo_ready host=127.0.0.1 port={server.server_port} run_id={run_id}', flush=True)
                print(f"incident_id={manifest['fallDocumentId']}", flush=True)
                if mode in ('--serve-auto', '--serve-auto-fake'):
                    print(f'automatic_dispatch delivery={worker.delivery} no_automatic_retry', flush=True)
                server.serve_forever()
    except (AuthenticatedEnrollmentRefused, phone.DemoRefused) as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except (FamilyEmailRefused, HospitalDemoRefused, SharedDemoRefused) as exc:
        print(f'FAIL {exc}', file=sys.stderr)
        raise SystemExit(2) from None
    except KeyboardInterrupt:
        if args[:1] not in (['--serve-hospital'], ['--serve-auto'], ['--serve-auto-fake']):
            raise SystemExit(130) from None
    except Exception:
        print('FAIL shared_demo_unavailable', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
