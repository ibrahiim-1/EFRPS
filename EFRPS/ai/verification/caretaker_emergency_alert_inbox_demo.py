"""Persistent Stage-2 caretaker emergency-alert inbox demo (Auth + Firestore).

Populates alerts **only** through FallResponseProcessor (never direct alert
document seeding). Preferred ports: Firestore 8250, Auth 9250. Leaves
8230/9230/5230 and Stage-1 :8240 untouched.

Usage (emulators already running):

  set FIRESTORE_EMULATOR_HOST=127.0.0.1:8250
  set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9250
  python -m ai.verification.caretaker_emergency_alert_inbox_demo
"""

from __future__ import annotations

import argparse
import json
import os
import socket
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.caretaker_emergency_alerts import (
    ALERT_STATUS_CREATED,
    ALERT_STATUS_SKIPPED_NON_EMERGENCY,
    emergency_alert_path,
)
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    FirestoreTimestamp,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import (
    OUTCOME_APPLIED,
    OUTCOME_TIMEOUT_APPLIED,
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    FixedClock,
    PublicationJournalStore,
)
from ai.runtime.records.fall_response_processor import (
    FallResponseProcessor,
    seed_patient_command,
)
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp
from ai.verification.populate_emulator_records import PROJECT, ensure_auth_user

PREFERRED_FIRESTORE = '127.0.0.1:8250'
PREFERRED_AUTH = '127.0.0.1:9250'
PREFERRED_WEB_PORT = 5255
# Leave Stage-1 :8240 and fall-response UI 8230/9230/5230 alone.
RESERVED_PORTS = frozenset(
    {
        8080,
        9099,
        8200,
        9200,
        8210,
        9210,
        8220,
        8230,
        9230,
        5240,
        8240,
        4430,
        5230,
    }
)

STATE_DIR = (
    _ROOT / 'ai' / 'evaluation' / 'FallResponse' / 'caretaker_alert_inbox_demo'
)
MANIFEST_PATH = STATE_DIR / 'demo_manifest.json'
PROCESSOR_STATE_DIR = STATE_DIR / 'processor_state'

INSTALL_ID = 'install_alert_inbox_1'
LINK_ID = 'rel_alert_inbox_1'
SOURCE_LINK_REQUEST_ID = 'lr_alert_inbox_1'

PATIENT_ACCOUNT = {
    'email': 'alert.inbox.patient@efrps.local',
    'password': 'LocalTest-AlertInboxPatient-2026!',
    'displayName': 'Alert Inbox Patient',
    'role': 'patient',
}
CARETAKER_ACCOUNT = {
    'email': 'alert.inbox.care@efrps.local',
    'password': 'LocalTest-AlertInboxCare-2026!',
    'displayName': 'Alert Inbox Caretaker',
    'role': 'caretaker',
}
OTHER_ACCOUNT = {
    'email': 'alert.inbox.other@efrps.local',
    'password': 'LocalTest-AlertInboxOther-2026!',
    'displayName': 'Alert Inbox Other',
    'role': 'patient',
}


def port_is_free(host: str, port: int) -> bool:
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.settimeout(0.4)
        return probe.connect_ex((host, port)) != 0
    finally:
        probe.close()


def require_isolated_ports(firestore_host: str, auth_host: str) -> tuple[str, str]:
    project, fs_host, fs_port = require_emulator_destination(
        project_id=PROJECT, emulator_host=firestore_host
    )
    _, auth_hostname, auth_port = require_emulator_destination(
        project_id=project, emulator_host=auth_host
    )
    for port, label in ((fs_port, 'Firestore'), (auth_port, 'Auth')):
        if port in RESERVED_PORTS:
            raise PublicationValidationError(
                f'{label} port {port} is reserved for another stack. '
                f'Preferred Firestore {PREFERRED_FIRESTORE}, Auth {PREFERRED_AUTH}.'
            )
    return (
        format_emulator_netloc(fs_host, fs_port),
        format_emulator_netloc(auth_hostname, auth_port),
    )


def load_manifest() -> dict[str, Any] | None:
    if not MANIFEST_PATH.is_file():
        return None
    return json.loads(MANIFEST_PATH.read_text(encoding='utf-8'))


def save_manifest(data: dict[str, Any]) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    MANIFEST_PATH.write_text(
        json.dumps(data, indent=2, sort_keys=True) + '\n', encoding='utf-8'
    )


def _seed_active_profile(
    storage: EmulatorFirestoreStorage,
    *,
    uid: str,
    email: str,
    display_name: str,
    role: str,
) -> None:
    path = f'users/{uid}'
    existing = storage.get(path)
    payload = {
        'displayName': display_name,
        'email': email,
        'role': role,
        'status': 'active',
    }
    if existing is None:
        storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
        return
    prior = existing.data
    if (
        prior.get('email') == email
        and prior.get('role') == role
        and prior.get('status') == 'active'
        and prior.get('displayName') == display_name
    ):
        return
    raise PublicationValidationError(
        f'users/{uid} exists with incompatible profile; refusing overwrite.'
    )


def _ensure_active_link(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    caretaker_id: str,
    patient_name: str,
    caretaker_name: str,
) -> str:
    rel_path = f'relationships/{LINK_ID}'
    state_path = f'patientLinkState/{patient_id}'
    existing_rel = storage.get(rel_path)
    existing_state = storage.get(state_path)
    if existing_rel is not None and existing_state is not None:
        rel = existing_rel.data
        state = existing_state.data
        if (
            rel.get('patientId') == patient_id
            and rel.get('caretakerId') == caretaker_id
            and rel.get('status') == 'active'
            and state.get('phase') in ('linked', 'pending_unlink')
            and state.get('activeLinkId') == LINK_ID
            and state.get('activeCaretakerId') == caretaker_id
        ):
            return 'reused'
        raise PublicationValidationError(
            f'Incompatible link/state for {LINK_ID}; archive demo state before reset.'
        )

    established = FirestoreTimestamp.utc_now()
    storage.commit(
        [
            WriteOp(
                path=rel_path,
                data={
                    'linkId': LINK_ID,
                    'patientId': patient_id,
                    'caretakerId': caretaker_id,
                    'sourceLinkRequestId': SOURCE_LINK_REQUEST_ID,
                    'status': 'active',
                    'patientDisplayName': patient_name,
                    'caretakerDisplayName': caretaker_name,
                    'establishedAt': established,
                    'endedAt': None,
                },
                require_absent=True,
            ),
            WriteOp(
                path=state_path,
                data={
                    'patientId': patient_id,
                    'phase': 'linked',
                    'pendingLinkRequestId': None,
                    'activeLinkId': LINK_ID,
                    'activeCaretakerId': caretaker_id,
                    'pendingUnlinkRequestId': None,
                    'updatedAt': established,
                },
                require_absent=True,
            ),
        ]
    )
    return 'created'


def _seed_fall(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    epoch: str,
    runtime_event: str,
    clinical_start: datetime,
) -> tuple[str, dict]:
    namespace = f'{INSTALL_ID}:{epoch}'
    fall_doc_id = document_id_for(namespace, runtime_event)
    existing = storage.get(f'patients/{patient_id}/fallEvents/{fall_doc_id}')
    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=runtime_event,
        started_at=clinical_start,
        peak_probability=0.9,
        positive_window_count=1,
    )
    binding = NamespaceBinding(
        patient_id=patient_id, install_id=INSTALL_ID, allocation_epoch=epoch
    )
    allocation = AllocationState(
        patient_id=patient_id,
        install_id=INSTALL_ID,
        allocation_epoch=epoch,
        risk_sequence=0,
    )
    projector = PatientRecordProjector(binding, allocation=allocation)
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == fall_doc_id
    if existing is None:
        storage.commit(
            [
                WriteOp(
                    path=f'patients/{patient_id}/fallEvents/{fall_doc_id}',
                    data=dict(fall.data),
                    require_absent=True,
                )
            ]
        )
    return fall_doc_id, engine.export_state()


def _profile_lookup(storage: EmulatorFirestoreStorage):
    def lookup(uid: str):
        doc = storage.get(f'users/{uid}')
        return doc.data if doc is not None else None

    return lookup


def _process_scenarios(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    caretaker_id: str,
) -> list[dict[str, Any]]:
    """Drive help / timeout / dismissed through the real processor."""
    clinical = datetime(2026, 3, 2, 10, 0, 0, 995000)
    t0 = datetime(2026, 10, 16, 8, 0, 0, tzinfo=timezone.utc)
    cases: list[dict[str, Any]] = []
    PROCESSOR_STATE_DIR.mkdir(parents=True, exist_ok=True)

    # HELP → alert created
    fall_help, state_help = _seed_fall(
        storage,
        patient_id=patient_id,
        epoch='epoch_inbox_help',
        runtime_event='PFE_INBOX_HELP',
        clinical_start=clinical,
    )
    alert_help = storage.get(emergency_alert_path(LINK_ID, fall_help))
    if alert_help is None:
        clock = FixedClock(t0)
        proc = FallResponseProcessor(
            storage,
            state_dir=PROCESSOR_STATE_DIR / 'help',
            profile_lookup=_profile_lookup(storage),
            clock=clock,
        )
        proc.arm(
            patient_id=patient_id,
            fall_document_id=fall_help,
            engine_state=state_help,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient_id,
            command_id='cmd_inbox_help',
            fall_document_id=fall_help,
            action='CALL_FOR_HELP',
            submitted_at=t0 + timedelta(seconds=2),
        )
        result = proc.process_command(
            patient_id=patient_id, command_id='cmd_inbox_help'
        )
        assert result.outcome == OUTCOME_APPLIED, result
        alert_help = storage.get(emergency_alert_path(LINK_ID, fall_help))
    assert alert_help is not None
    assert alert_help.data['resolutionStatus'] == 'EMERGENCY_USER_REQUESTED'
    cases.append(
        {
            'case': 'CALL_FOR_HELP',
            'fallDocumentId': fall_help,
            'alertPath': emergency_alert_path(LINK_ID, fall_help),
            'inInbox': True,
        }
    )

    # TIMEOUT → alert created
    fall_to, state_to = _seed_fall(
        storage,
        patient_id=patient_id,
        epoch='epoch_inbox_to',
        runtime_event='PFE_INBOX_TO',
        clinical_start=clinical + timedelta(minutes=5),
    )
    alert_to = storage.get(emergency_alert_path(LINK_ID, fall_to))
    if alert_to is None:
        clock = FixedClock(t0 + timedelta(minutes=10))
        proc = FallResponseProcessor(
            storage,
            state_dir=PROCESSOR_STATE_DIR / 'timeout',
            profile_lookup=_profile_lookup(storage),
            clock=clock,
        )
        proc.arm(
            patient_id=patient_id,
            fall_document_id=fall_to,
            engine_state=state_to,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        clock.advance(TEST_ONLY_DEFAULT_RESPONSE_WINDOW + timedelta(seconds=1))
        result = proc.process_timeout(
            patient_id=patient_id, fall_document_id=fall_to
        )
        assert result.outcome == OUTCOME_TIMEOUT_APPLIED, result
        alert_to = storage.get(emergency_alert_path(LINK_ID, fall_to))
    assert alert_to is not None
    assert alert_to.data['resolutionStatus'] == 'EMERGENCY_NO_RESPONSE'
    cases.append(
        {
            'case': 'TIMEOUT_NO_RESPONSE',
            'fallDocumentId': fall_to,
            'alertPath': emergency_alert_path(LINK_ID, fall_to),
            'inInbox': True,
        }
    )

    # IM_OK → skipped (must not appear in inbox)
    fall_ok, state_ok = _seed_fall(
        storage,
        patient_id=patient_id,
        epoch='epoch_inbox_ok',
        runtime_event='PFE_INBOX_OK',
        clinical_start=clinical + timedelta(minutes=10),
    )
    alert_ok = storage.get(emergency_alert_path(LINK_ID, fall_ok))
    journal_path = PROCESSOR_STATE_DIR / 'ok' / patient_id / 'journals' / f'{fall_ok}.json'
    if alert_ok is None and not journal_path.is_file():
        clock = FixedClock(t0 + timedelta(minutes=20))
        proc = FallResponseProcessor(
            storage,
            state_dir=PROCESSOR_STATE_DIR / 'ok',
            profile_lookup=_profile_lookup(storage),
            clock=clock,
        )
        proc.arm(
            patient_id=patient_id,
            fall_document_id=fall_ok,
            engine_state=state_ok,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient_id,
            command_id='cmd_inbox_ok',
            fall_document_id=fall_ok,
            action='IM_OK',
            submitted_at=t0 + timedelta(minutes=20, seconds=2),
        )
        result = proc.process_command(
            patient_id=patient_id, command_id='cmd_inbox_ok'
        )
        assert result.outcome == OUTCOME_APPLIED, result
    assert storage.get(emergency_alert_path(LINK_ID, fall_ok)) is None
    journal = PublicationJournalStore(journal_path).load()
    if journal is not None:
        assert journal.alerts_published
        assert journal.alert_publication_status == ALERT_STATUS_SKIPPED_NON_EMERGENCY
    cases.append(
        {
            'case': 'IM_OK_EXCLUDED',
            'fallDocumentId': fall_ok,
            'alertPath': None,
            'inInbox': False,
        }
    )

    # Sanity: created alerts lock to this caretaker/link.
    for created in (alert_help, alert_to):
        assert created.data['caretakerId'] == caretaker_id
        assert created.data['linkId'] == LINK_ID
        assert created.data['patientId'] == patient_id
        assert created.data.get('schemaVersion') == 1

    return cases


def setup(*, firestore_host: str, auth_host: str) -> dict[str, Any]:
    fs, auth = require_isolated_ports(firestore_host, auth_host)
    os.environ['FIRESTORE_EMULATOR_HOST'] = fs
    os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = auth
    _, auth_hostname, auth_port = require_emulator_destination(
        project_id=PROJECT, emulator_host=auth
    )

    patient_uid = ensure_auth_user(
        auth_host=auth_hostname,
        auth_port=auth_port,
        email=PATIENT_ACCOUNT['email'],
        password=PATIENT_ACCOUNT['password'],
        display_name=PATIENT_ACCOUNT['displayName'],
    )
    caretaker_uid = ensure_auth_user(
        auth_host=auth_hostname,
        auth_port=auth_port,
        email=CARETAKER_ACCOUNT['email'],
        password=CARETAKER_ACCOUNT['password'],
        display_name=CARETAKER_ACCOUNT['displayName'],
    )
    other_uid = ensure_auth_user(
        auth_host=auth_hostname,
        auth_port=auth_port,
        email=OTHER_ACCOUNT['email'],
        password=OTHER_ACCOUNT['password'],
        display_name=OTHER_ACCOUNT['displayName'],
    )

    prior = load_manifest()
    if prior is not None:
        saved = str(prior.get('patient_uid') or '')
        if saved and saved != patient_uid:
            raise PublicationValidationError(
                f'Saved patient UID {saved!r} does not match current Auth UID '
                f'{patient_uid!r}. Archive {STATE_DIR.name} explicitly before '
                're-setup; refusing silent rewrite.'
            )
        saved_care = str(prior.get('caretaker_uid') or '')
        if saved_care and saved_care != caretaker_uid:
            raise PublicationValidationError(
                f'Saved caretaker UID {saved_care!r} does not match current Auth UID '
                f'{caretaker_uid!r}. Archive {STATE_DIR.name} explicitly before '
                're-setup; refusing silent rewrite.'
            )

    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=fs)
    _seed_active_profile(
        storage,
        uid=patient_uid,
        email=PATIENT_ACCOUNT['email'],
        display_name=PATIENT_ACCOUNT['displayName'],
        role='patient',
    )
    _seed_active_profile(
        storage,
        uid=caretaker_uid,
        email=CARETAKER_ACCOUNT['email'],
        display_name=CARETAKER_ACCOUNT['displayName'],
        role='caretaker',
    )
    _seed_active_profile(
        storage,
        uid=other_uid,
        email=OTHER_ACCOUNT['email'],
        display_name=OTHER_ACCOUNT['displayName'],
        role='patient',
    )
    link_status = _ensure_active_link(
        storage,
        patient_id=patient_uid,
        caretaker_id=caretaker_uid,
        patient_name=PATIENT_ACCOUNT['displayName'],
        caretaker_name=CARETAKER_ACCOUNT['displayName'],
    )
    cases = _process_scenarios(
        storage, patient_id=patient_uid, caretaker_id=caretaker_uid
    )

    manifest = {
        'demo': 'caretaker_emergency_alert_inbox',
        'firestore': fs,
        'auth': auth,
        'web_port': PREFERRED_WEB_PORT,
        'project': PROJECT,
        'patient_uid': patient_uid,
        'caretaker_uid': caretaker_uid,
        'other_uid': other_uid,
        'link_id': LINK_ID,
        'link_status': link_status,
        'accounts': {
            'patient': PATIENT_ACCOUNT,
            'caretaker': CARETAKER_ACCOUNT,
            'other': OTHER_ACCOUNT,
        },
        'cases': cases,
        'note': (
            'Alerts created via FallResponseProcessor only. '
            'Latest-20 inbox; not complete history / delivery / ack.'
        ),
    }
    save_manifest(manifest)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Set up Stage-2 caretaker emergency-alert inbox demo.'
    )
    parser.add_argument(
        '--firestore',
        default=os.environ.get('FIRESTORE_EMULATOR_HOST', PREFERRED_FIRESTORE),
    )
    parser.add_argument(
        '--auth',
        default=os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', PREFERRED_AUTH),
    )
    args = parser.parse_args(argv)
    try:
        manifest = setup(firestore_host=args.firestore, auth_host=args.auth)
    except PublicationValidationError as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2
    print(json.dumps(manifest, indent=2, sort_keys=True))
    print(
        f'\nPASS: alert inbox demo ready on Firestore {manifest["firestore"]} / '
        f'Auth {manifest["auth"]} (Flutter web port {PREFERRED_WEB_PORT}).'
    )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
