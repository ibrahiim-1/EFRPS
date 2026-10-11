"""Authenticated recorded-fall replay demo (local Auth + Firestore only).

Creates/reuses a disposable Auth-emulator Patient, publishes the existing
metadata-selected SisFall training fall under that UID, and checks that the
signed-in Patient can read the publisher-written documents while another
Patient cannot. Client clinical-record writes stay denied.

This is not a second records implementation. It reuses Auth signup, profile
seeding, canonical sensor replay, EmulatorFirestoreStorage, and existing
Security Rules. Live UCI stays withheld. No responses or notifications are
invented.
"""

from __future__ import annotations

import argparse
import json
import os
import socket
import sys
from pathlib import Path
from typing import Any
from urllib.parse import quote

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.allocation import AllocationStore
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.replay import ReplayBundleStore
from ai.runtime.records.storage import RecordStorage, WriteOp
from ai.runtime.sensor_recordings import CATALOG_FALL_TRAIN
from ai.runtime.sensor_replay import (
    DEFAULT_PATIENT_ID,
    SensorReplayEvidenceStore,
    require_sensor_replay_destination,
    run_selected_sensor_replay,
)
from ai.verification.populate_emulator_records import (
    PROJECT,
    _http_json,
    ensure_auth_user,
)

PREFERRED_FIRESTORE = '127.0.0.1:8210'
PREFERRED_AUTH = '127.0.0.1:9210'
PREFERRED_WEB_PORT = 5210
RESERVED_MANUAL_STACK_PORTS = frozenset({8080, 9099, 8200, 9200})
INSTALL_ID = 'install_sensor_replay_auth_fall_1'
STATE_DIR = (
    _ROOT / 'ai' / 'evaluation' / 'SensorReplay' / 'auth_fall_demo'
)
MANIFEST_PATH = STATE_DIR / 'demo_manifest.json'
REPLAY_STATE_DIR = STATE_DIR / 'replay_state'

PATIENT_ACCOUNT = {
    'email': 'fall.replay@efrps.local',
    'password': 'LocalTest-FallReplay-2026!',
    'displayName': 'Fall Replay Patient',
    'role': 'patient',
}
OTHER_ACCOUNT = {
    'email': 'other.replay@efrps.local',
    'password': 'LocalTest-OtherReplay-2026!',
    'displayName': 'Other Replay Patient',
    'role': 'patient',
}


def port_is_free(host: str, port: int) -> bool:
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.settimeout(0.4)
        return probe.connect_ex((host, port)) != 0
    finally:
        probe.close()


def require_isolated_demo_ports(firestore_host: str, auth_host: str) -> tuple[str, str]:
    """Accept preferred isolated ports; never take reserved manual-stack ports."""
    project, fs_host, fs_port = require_sensor_replay_destination(
        project_id=PROJECT, emulator_host=firestore_host
    )
    _, auth_hostname, auth_port = require_emulator_destination(
        project_id=project, emulator_host=auth_host
    )
    if auth_port in RESERVED_MANUAL_STACK_PORTS:
        raise PublicationValidationError(
            f'Auth port {auth_port} is reserved for an existing manual-test '
            'stack. Use the isolated recorded-fall Auth emulator (preferred '
            f'{PREFERRED_AUTH}).'
        )
    return (
        format_emulator_netloc(fs_host, fs_port),
        format_emulator_netloc(auth_hostname, auth_port),
    )


def require_auth_uid(auth_uid: str, *, users_document_id: str | None = None) -> str:
    """UID must come from Auth. A users document alone is not authentication."""
    uid = str(auth_uid or '').strip()
    if not uid:
        raise PublicationValidationError(
            'Auth UID is required. A Firestore users document is not an '
            'authenticated account.'
        )
    if uid == DEFAULT_PATIENT_ID or uid.startswith('emu_patient_sensor_replay'):
        raise PublicationValidationError(
            f'{uid!r} is a harness Firestore users document id, not an Auth UID.'
        )
    if users_document_id and str(users_document_id) != uid:
        raise PublicationValidationError(
            'users document id does not match the Auth UID; refusing to treat '
            'the profile as authentication.'
        )
    return uid


def assert_local_state_matches_auth_uid(state_dir: str | Path, auth_uid: str) -> str:
    """Reuse matching state. Fail before any overwrite or automatic reset."""
    uid = require_auth_uid(auth_uid)
    root = Path(state_dir)
    allocation = AllocationStore(root / 'allocation.json').load()
    bundle = ReplayBundleStore(root / 'replay_bundle.json').load()
    evidence = SensorReplayEvidenceStore(root / 'sensor_replay_evidence.json').load()
    present = []
    if allocation is not None:
        present.append(('allocation', allocation.patient_id))
    if bundle is not None:
        present.append(('bundle', bundle.patient_id))
    if evidence is not None:
        present.append(('evidence', str(evidence.get('patient_id') or '')))
    if not present:
        return 'empty'
    for label, stored in present:
        if stored != uid:
            raise PublicationValidationError(
                f'Incompatible {label} patient {stored!r} vs Auth UID {uid!r}. '
                'Refusing overwrite or automatic reset.'
            )
    return 'reuse'


def seed_matching_patient_profile(
    storage: RecordStorage,
    *,
    uid: str,
    email: str,
    display_name: str,
) -> str:
    """Create a missing active Patient profile, or reuse an exact match."""
    path = f'users/{uid}'
    payload = {
        'displayName': display_name,
        'email': email,
        'role': 'patient',
        'status': 'active',
    }
    existing = storage.get(path)
    if existing is None:
        storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
        return 'created'
    role = existing.data.get('role')
    status = existing.data.get('status')
    stored_email = existing.data.get('email')
    if role != 'patient' or status != 'active' or stored_email != email:
        raise PublicationValidationError(
            f'Existing profile {uid!r} has role={role!r} status={status!r} '
            f'email={stored_email!r}; refusing to mutate it. Auth UID is the '
            'account identity; the users document only mirrors it.'
        )
    return 'reused'


def sign_in_auth_session(
    *,
    auth_host: str,
    email: str,
    password: str,
) -> dict[str, str]:
    _, hostname, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=auth_host
    )
    netloc = format_emulator_netloc(hostname, port)
    status, payload = _http_json(
        'POST',
        (
            f'http://{netloc}/identitytoolkit.googleapis.com/v1/'
            f'accounts:signInWithPassword?key=fake-api-key'
        ),
        {
            'email': email,
            'password': password,
            'returnSecureToken': True,
        },
    )
    if status not in (200, 201) or not payload or not payload.get('idToken'):
        raise RuntimeError(f'Auth sign-in failed for {email}: {status} {payload}')
    uid = require_auth_uid(str(payload.get('localId') or ''))
    return {
        'uid': uid,
        'idToken': str(payload['idToken']),
        'email': email,
    }


def _user_firestore_request(
    *,
    firestore_host: str,
    method: str,
    path: str,
    id_token: str,
    body: dict[str, Any] | None = None,
) -> tuple[int, dict | None]:
    project, hostname, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=firestore_host
    )
    netloc = format_emulator_netloc(hostname, port)
    url = (
        f'http://{netloc}/v1/projects/{project}/databases/(default)/documents/'
        f'{quote(path, safe="/")}'
    )
    return _http_json(
        method,
        url,
        body,
        headers={'Authorization': f'Bearer {id_token}'},
    )


def assert_permission_denied(status: int, payload, *, action: str) -> None:
    text = json.dumps(payload or {})
    if status in (401, 403) or 'PERMISSION_DENIED' in text:
        return
    raise RuntimeError(
        f'Expected permission denial for {action}, got {status}: {payload}'
    )


def verify_authenticated_access(
    *,
    firestore_host: str,
    owner: dict[str, str],
    other: dict[str, str],
    published_paths: list[str],
) -> dict[str, Any]:
    """Owner can GET publisher-written docs; other Patient and writes cannot."""
    if not published_paths:
        raise RuntimeError('No published document paths to verify.')
    owner_reads = []
    for path in published_paths:
        status, payload = _user_firestore_request(
            firestore_host=firestore_host,
            method='GET',
            path=path,
            id_token=owner['idToken'],
        )
        if status != 200 or not payload:
            raise RuntimeError(
                f'Owner could not read published {path}: {status} {payload}'
            )
        owner_reads.append(path)
        other_status, other_payload = _user_firestore_request(
            firestore_host=firestore_host,
            method='GET',
            path=path,
            id_token=other['idToken'],
        )
        assert_permission_denied(
            other_status, other_payload, action=f'other GET {path}'
        )
    owner_uid = owner['uid']
    write_status, write_payload = _user_firestore_request(
        firestore_host=firestore_host,
        method='POST',
        path=f'patients/{owner_uid}/fallEvents',
        id_token=owner['idToken'],
        body={'fields': {'status': {'stringValue': 'client-write-should-fail'}}},
    )
    assert_permission_denied(
        write_status, write_payload, action=f'owner POST patients/{owner_uid}/fallEvents'
    )
    return {
        'owner_reads': owner_reads,
        'other_patient_denied': True,
        'client_clinical_writes_denied': True,
    }


def _published_paths(patient_id: str, document_ids: dict[str, list[str]]) -> list[str]:
    mapping = {
        'activityWindows': 'activityWindows',
        'fallEvents': 'fallEvents',
        'riskSnapshots': 'riskSnapshots',
    }
    paths = []
    for key, collection in mapping.items():
        for doc_id in document_ids.get(key) or []:
            paths.append(f'patients/{patient_id}/{collection}/{doc_id}')
    return paths


def setup_recorded_fall_auth_demo(
    *,
    firestore_host: str = PREFERRED_FIRESTORE,
    auth_host: str = PREFERRED_AUTH,
    project_root: str | Path | None = None,
) -> dict[str, Any]:
    firestore_host, auth_host = require_isolated_demo_ports(firestore_host, auth_host)
    root = Path(project_root) if project_root else _ROOT
    _, fs_host, fs_port = require_emulator_destination(
        project_id=PROJECT, emulator_host=firestore_host
    )
    _, auth_hostname, auth_port = require_emulator_destination(
        project_id=PROJECT, emulator_host=auth_host
    )

    patient_uid = require_auth_uid(
        ensure_auth_user(
            auth_host=auth_hostname,
            auth_port=auth_port,
            email=PATIENT_ACCOUNT['email'],
            password=PATIENT_ACCOUNT['password'],
            display_name=PATIENT_ACCOUNT['displayName'],
        )
    )
    other_uid = require_auth_uid(
        ensure_auth_user(
            auth_host=auth_hostname,
            auth_port=auth_port,
            email=OTHER_ACCOUNT['email'],
            password=OTHER_ACCOUNT['password'],
            display_name=OTHER_ACCOUNT['displayName'],
        )
    )
    if patient_uid == other_uid:
        raise RuntimeError('Owner and other Patient Auth UIDs must be distinct.')

    storage = EmulatorFirestoreStorage(
        project_id=PROJECT, emulator_host=firestore_host
    )
    owner_profile = seed_matching_patient_profile(
        storage,
        uid=patient_uid,
        email=PATIENT_ACCOUNT['email'],
        display_name=PATIENT_ACCOUNT['displayName'],
    )
    other_profile = seed_matching_patient_profile(
        storage,
        uid=other_uid,
        email=OTHER_ACCOUNT['email'],
        display_name=OTHER_ACCOUNT['displayName'],
    )
    state_dir = REPLAY_STATE_DIR
    state_dir.mkdir(parents=True, exist_ok=True)
    state_mode = assert_local_state_matches_auth_uid(state_dir, patient_uid)

    manifest = run_selected_sensor_replay(
        catalog_id=CATALOG_FALL_TRAIN,
        patient_id=patient_uid,
        install_id=INSTALL_ID,
        project_id=PROJECT,
        emulator_host=firestore_host,
        state_dir=state_dir,
        seed_profile=False,
        project_root=root,
        storage=storage,
    )
    if manifest['patient_id'] != patient_uid:
        raise RuntimeError('Replay published under a non-Auth patient id.')
    if manifest['catalog_id'] != CATALOG_FALL_TRAIN:
        raise RuntimeError(f'Unexpected catalog {manifest["catalog_id"]!r}.')

    owner = sign_in_auth_session(
        auth_host=auth_host,
        email=PATIENT_ACCOUNT['email'],
        password=PATIENT_ACCOUNT['password'],
    )
    other = sign_in_auth_session(
        auth_host=auth_host,
        email=OTHER_ACCOUNT['email'],
        password=OTHER_ACCOUNT['password'],
    )
    if owner['uid'] != patient_uid or other['uid'] != other_uid:
        raise RuntimeError('Signed-in Auth UIDs do not match the created accounts.')

    published_paths = _published_paths(patient_uid, manifest['published_document_ids'])
    access = verify_authenticated_access(
        firestore_host=firestore_host,
        owner=owner,
        other=other,
        published_paths=published_paths,
    )
    comparison = manifest.get('dataset_label_comparison') or {}
    demo = {
        'milestone': 'authenticated_recorded_fall_replay_demo',
        'milestone_scope': 'integration_evidence_training_recording',
        'note': (
            'Positive runtime event on a fall-labeled training recording. '
            'Not temporal detection accuracy: all inferred SisFall windows '
            'were positive and onset alignment was not evaluated. Risk LOW/0 '
            'is the existing unresolved-event and unavailable-activity result. '
            'Not live monitoring, clinical validation, or hardware validation.'
        ),
        'projectId': PROJECT,
        'firestoreEmulator': firestore_host,
        'authEmulator': auth_host,
        'previewWebPort': PREFERRED_WEB_PORT,
        'accounts': {
            'patient': {**PATIENT_ACCOUNT, 'uid': patient_uid, 'localOnly': True},
            'otherPatient': {**OTHER_ACCOUNT, 'uid': other_uid, 'localOnly': True},
        },
        'profileSeed': {'owner': owner_profile, 'other': other_profile},
        'state': {
            'dir': str(state_dir),
            'mode': state_mode,
            'installId': INSTALL_ID,
        },
        'replay': {
            'catalog_id': manifest.get('catalog_id'),
            'sample_id': (manifest.get('input') or {}).get('sample_id'),
            'selection_reason': (manifest.get('input') or {}).get('selection_reason'),
            'dataset_binary_label': comparison.get('dataset_binary_label'),
            'comparison': comparison.get('comparison'),
            'processed_samples': manifest.get('processed_samples'),
            'inferred_windows': manifest.get('inferred_windows'),
            'peak_fall_probability': manifest.get('peak_fall_probability'),
            'runtime_event_statuses': comparison.get('runtime_event_statuses'),
            'risk': (manifest.get('runtime_outputs') or {}).get('risk'),
            'mobility_available': bool(
                ((manifest.get('runtime_outputs') or {}).get('mobility_inputs') or {}).get(
                    'baseline_available'
                )
            ),
            'patient_response': comparison.get('patient_response'),
            'emergency_outcome': comparison.get('emergency_outcome'),
            'notification_delivery': comparison.get('notification_delivery'),
            'allocation_epoch': manifest.get('allocation_epoch'),
            'published_document_ids': manifest.get('published_document_ids'),
            'publication': manifest.get('publication'),
            'resumed_existing_bundle': (manifest.get('publication') or {}).get(
                'resumed_existing_bundle'
            ),
        },
        'access': access,
        'published_paths': published_paths,
        'uci_audit': manifest.get('uci_audit'),
    }
    MANIFEST_PATH.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST_PATH.write_text(json.dumps(demo, indent=2) + '\n', encoding='utf-8')
    return demo


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Provision Auth-bound recorded-fall replay on isolated emulators.'
    )
    parser.add_argument('--firestore-host', default=None)
    parser.add_argument('--auth-host', default=None)
    args = parser.parse_args(argv)
    firestore_host = (
        args.firestore_host
        or os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
        or PREFERRED_FIRESTORE
    )
    auth_host = (
        args.auth_host
        or os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip()
        or PREFERRED_AUTH
    )
    try:
        demo = setup_recorded_fall_auth_demo(
            firestore_host=firestore_host, auth_host=auth_host
        )
    except PublicationValidationError as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2
    print(json.dumps(demo, indent=2))
    print('PASS: Auth-bound recorded-fall replay published and access-checked.')
    print(f'Manifest: {MANIFEST_PATH}')
    print(f"Auth UID: {demo['accounts']['patient']['uid']}")
    print(
        f"Preview: http://127.0.0.1:{PREFERRED_WEB_PORT}  "
        f"email={PATIENT_ACCOUNT['email']}"
    )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
