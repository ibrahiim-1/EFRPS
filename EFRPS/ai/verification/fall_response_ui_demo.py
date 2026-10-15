"""Authenticated fall-response UI demo fixtures (Auth + Firestore emulators).

Creates/reuses Auth accounts and publishes three controlled POSSIBLE_FALL
documents for the Patient via validated publication paths. Does **not** arm
response windows — use ``fall_response_ui_arm`` explicitly when ready.

Separate from recorded-sensor replay evidence. Preferred ports: Firestore 8230,
Auth 9230. Never stops unrelated services or rewrites mismatched UIDs.
"""

from __future__ import annotations

import argparse
import json
import os
import socket
import sys
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, AllocationStore, NamespaceBinding
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.publisher import PatientRecordPublisher
from ai.runtime.records.storage import WriteOp
from ai.verification.populate_emulator_records import PROJECT, ensure_auth_user

PREFERRED_FIRESTORE = '127.0.0.1:8230'
PREFERRED_AUTH = '127.0.0.1:9230'
PREFERRED_WEB_PORT = 5230
RESERVED_PORTS = frozenset({8080, 9099, 8200, 9200, 8210, 9210, 8220})

STATE_DIR = _ROOT / 'ai' / 'evaluation' / 'FallResponse' / 'ui_demo'
MANIFEST_PATH = STATE_DIR / 'demo_manifest.json'
ALLOCATION_PATH = STATE_DIR / 'allocation.json'
PROCESSOR_STATE_DIR = STATE_DIR / 'processor_state'

INSTALL_ID = 'install_fall_resp_ui_1'

PATIENT_ACCOUNT = {
    'email': 'fall.response@efrps.local',
    'password': 'LocalTest-FallResponse-2026!',
    'displayName': 'Fall Response Patient',
    'role': 'patient',
}
CARETAKER_ACCOUNT = {
    'email': 'fall.response.care@efrps.local',
    'password': 'LocalTest-FallRespCare-2026!',
    'displayName': 'Fall Response Caretaker',
    'role': 'caretaker',
}
OTHER_ACCOUNT = {
    'email': 'fall.response.other@efrps.local',
    'password': 'LocalTest-FallRespOther-2026!',
    'displayName': 'Fall Response Other',
    'role': 'patient',
}

# Three scenarios — armed later via explicit arm command.
SCENARIOS = (
    {
        'key': 'im_ok',
        'runtime_event': 'PFE_UI_IM_OK',
        'label': "I'm OK",
        'clinical_offset_minutes': 0,
    },
    {
        'key': 'call_for_help',
        'runtime_event': 'PFE_UI_HELP',
        'label': 'Call for help',
        'clinical_offset_minutes': 5,
    },
    {
        'key': 'timeout',
        'runtime_event': 'PFE_UI_TIMEOUT',
        'label': 'Timeout / no response',
        'clinical_offset_minutes': 10,
    },
)


def port_is_free(host: str, port: int) -> bool:
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.settimeout(0.4)
        return probe.connect_ex((host, port)) != 0
    finally:
        probe.close()


def require_isolated_ui_ports(firestore_host: str, auth_host: str) -> tuple[str, str]:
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


def _publish_possible_fall(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    install_id: str,
    allocation_epoch: str,
    runtime_event: str,
    clinical_start: datetime,
) -> tuple[str, str]:
    """Publish a POSSIBLE_FALL; mint a fresh runtime id if the prior one finalized.

    Returns ``(fall_document_id, runtime_event_used)``.
    """
    namespace = f'{install_id}:{allocation_epoch}'
    candidate = runtime_event
    for suffix in range(0, 32):
        if suffix:
            candidate = f'{runtime_event}_{suffix}'
        fall_doc_id = document_id_for(namespace, candidate)
        existing = storage.get(f'patients/{patient_id}/fallEvents/{fall_doc_id}')
        if existing is None:
            break
        if existing.data.get('status') == 'POSSIBLE_FALL':
            return fall_doc_id, candidate
    else:
        raise PublicationValidationError(
            f'Exhausted runtime ids for base event {runtime_event!r}.'
        )

    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=candidate,
        started_at=clinical_start,
        peak_probability=0.91,
        positive_window_count=2,
    )
    binding = NamespaceBinding(
        patient_id=patient_id,
        install_id=install_id,
        allocation_epoch=allocation_epoch,
    )
    allocation = AllocationState(
        patient_id=patient_id,
        install_id=install_id,
        allocation_epoch=allocation_epoch,
        risk_sequence=0,
    )
    projector = PatientRecordProjector(binding, allocation=allocation)
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == fall_doc_id

    def profile_lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    publisher = PatientRecordPublisher(
        storage,
        patient_id=patient_id,
        profile_lookup=profile_lookup,
        allow_missing_profile_lookup=False,
    )
    result = publisher.publish_document(fall)
    if not (result.written or result.noop):
        raise PublicationValidationError(f'Failed to publish fall {fall_doc_id}.')
    return fall_doc_id, candidate


def load_manifest() -> dict[str, Any] | None:
    if not MANIFEST_PATH.is_file():
        return None
    return json.loads(MANIFEST_PATH.read_text(encoding='utf-8'))


def save_manifest(data: dict[str, Any]) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    MANIFEST_PATH.write_text(
        json.dumps(data, indent=2, sort_keys=True) + '\n', encoding='utf-8'
    )


def setup(
    *,
    firestore_host: str,
    auth_host: str,
) -> dict[str, Any]:
    fs, auth = require_isolated_ui_ports(firestore_host, auth_host)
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

    alloc_store = AllocationStore(ALLOCATION_PATH)
    allocation = alloc_store.open_session(
        patient_id=patient_uid, install_id=INSTALL_ID, fresh_allocation=False
    )
    binding = allocation.binding()
    clinical_base = datetime(2026, 3, 2, 10, 0, 0, 995000)
    scenarios_out: dict[str, Any] = {}
    for spec in SCENARIOS:
        fall_id, runtime_used = _publish_possible_fall(
            storage,
            patient_id=patient_uid,
            install_id=binding.install_id,
            allocation_epoch=binding.allocation_epoch,
            runtime_event=spec['runtime_event'],
            clinical_start=clinical_base
            + timedelta(minutes=int(spec['clinical_offset_minutes'])),
        )
        scenarios_out[spec['key']] = {
            'label': spec['label'],
            'runtime_event': runtime_used,
            'fall_document_id': fall_id,
            'armed': False,
        }

    PROCESSOR_STATE_DIR.mkdir(parents=True, exist_ok=True)
    manifest = {
        'schemaVersion': 1,
        'firestore': fs,
        'auth': auth,
        'web_port': PREFERRED_WEB_PORT,
        'patient_uid': patient_uid,
        'caretaker_uid': caretaker_uid,
        'other_uid': other_uid,
        'install_id': binding.install_id,
        'allocation_epoch': binding.allocation_epoch,
        'processor_state_dir': str(PROCESSOR_STATE_DIR),
        'scenarios': scenarios_out,
        'accounts': {
            'patient': {
                'email': PATIENT_ACCOUNT['email'],
                'password': PATIENT_ACCOUNT['password'],
            },
            'caretaker': {
                'email': CARETAKER_ACCOUNT['email'],
                'password': CARETAKER_ACCOUNT['password'],
            },
            'other': {
                'email': OTHER_ACCOUNT['email'],
                'password': OTHER_ACCOUNT['password'],
            },
        },
        'note': 'Falls are published but not armed. Use arm command when ready.',
    }
    save_manifest(manifest)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description='Fall-response UI demo setup.')
    parser.add_argument(
        '--firestore-host',
        default=os.environ.get('FIRESTORE_EMULATOR_HOST', PREFERRED_FIRESTORE),
    )
    parser.add_argument(
        '--auth-host',
        default=os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', PREFERRED_AUTH),
    )
    args = parser.parse_args(argv)
    try:
        manifest = setup(
            firestore_host=args.firestore_host, auth_host=args.auth_host
        )
    except PublicationValidationError as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2
    print(json.dumps(manifest, indent=2))
    print('PASS: fall-response UI demo accounts and pending falls ready (not armed).')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
