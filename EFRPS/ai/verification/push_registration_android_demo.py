"""Persistent physical-Android push registration demo seed (Auth + Firestore).

Ports: Auth 127.0.0.1:9260, Firestore 127.0.0.1:8260 (dedicated bridge stack).
Seeds active Caretaker A, Caretaker B, and a Patient with matching Auth UIDs
and Firestore profiles. Preserves prior state; refuses inconsistent bindings.

Does not send FCM, open the registration bridge, or touch other demo stacks.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.emulator_storage import (  # noqa: E402
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationValidationError  # noqa: E402
from ai.runtime.records.storage import WriteOp  # noqa: E402
from ai.verification.populate_emulator_records import (  # noqa: E402
    PROJECT,
    _http_json,
    ensure_auth_user,
)

PREFERRED_FIRESTORE = '127.0.0.1:8260'
PREFERRED_AUTH = '127.0.0.1:9260'

# Leave other demo stacks alone (inbox 8250/9250, fall UI 8230/9230, etc.).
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
        8250,
        9250,
        4430,
        5230,
    }
)

STATE_DIR = (
    _ROOT
    / 'ai'
    / 'evaluation'
    / 'FallResponse'
    / 'push_registration_android_demo'
)
MANIFEST_PATH = STATE_DIR / 'demo_manifest.json'

CARETAKER_A = {
    'email': 'a@demo.test',
    'password': '123456',
    'displayName': 'Push Reg Caretaker A',
    'role': 'caretaker',
}
CARETAKER_B = {
    'email': 'b@demo.test',
    'password': '123456',
    'displayName': 'Push Reg Caretaker B',
    'role': 'caretaker',
}
PATIENT = {
    'email': 'p@demo.test',
    'password': '123456',
    'displayName': 'Push Reg Patient',
    'role': 'patient',
}

_ACCOUNT_BINDINGS = (
    ('caretaker_a_uid', CARETAKER_A),
    ('caretaker_b_uid', CARETAKER_B),
    ('patient_uid', PATIENT),
)

# Matches frontend FixedPushInstallationStore / SyntheticDemoPushMessagingAdapter.
STABLE_INSTALLATION_ID = 'inst_push_reg_android_manual_demo'
STABLE_SYNTHETIC_TOKEN = 'synthetic-fcm-token-push-reg-android-manual-demo'


def load_manifest() -> dict[str, Any] | None:
    if not MANIFEST_PATH.is_file():
        return None
    return json.loads(MANIFEST_PATH.read_text(encoding='utf-8'))


def save_manifest(data: dict[str, Any]) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    MANIFEST_PATH.write_text(
        json.dumps(data, indent=2, sort_keys=True) + '\n', encoding='utf-8'
    )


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
                f'Use {PREFERRED_FIRESTORE} / {PREFERRED_AUTH}.'
            )
    if (fs_port, auth_port) != (8260, 9260):
        raise PublicationValidationError(
            f'Refusing non-dedicated ports Firestore={fs_host}:{fs_port} '
            f'Auth={auth_hostname}:{auth_port}. Expected 8260/9260.'
        )
    from ai.runtime.records.emulator_storage import format_emulator_netloc

    return (
        format_emulator_netloc(fs_host, fs_port),
        format_emulator_netloc(auth_hostname, auth_port),
    )


def _auth_url(auth_host: str, auth_port: int, path: str) -> str:
    netloc = format_emulator_netloc(auth_host, auth_port)
    return (
        f'http://{netloc}/identitytoolkit.googleapis.com/v1/{path}'
        '?key=fake-api-key'
    )


def _auth_admin(method_path: str, body: dict, *, auth_host: str, auth_port: int):
    status, payload = _http_json(
        'POST',
        _auth_url(auth_host, auth_port, method_path),
        body,
        headers={'Authorization': 'Bearer owner'},
    )
    if status not in (200, 201) or payload is None:
        raise PublicationValidationError(
            f'Auth emulator {method_path} failed ({status}).'
        )
    return payload


def _lookup_by_local_ids(
    local_ids: list[str], *, auth_host: str, auth_port: int
) -> dict[str, dict[str, Any]]:
    payload = _auth_admin(
        'accounts:lookup',
        {'localId': local_ids},
        auth_host=auth_host,
        auth_port=auth_port,
    )
    users = payload.get('users') or []
    return {str(user.get('localId') or ''): user for user in users}


def _lookup_by_emails(
    emails: list[str], *, auth_host: str, auth_port: int
) -> list[dict[str, Any]]:
    payload = _auth_admin(
        'accounts:lookup',
        {'email': emails},
        auth_host=auth_host,
        auth_port=auth_port,
    )
    return list(payload.get('users') or [])


def auth_account_count(*, auth_host: str, auth_port: int) -> int:
    netloc = format_emulator_netloc(auth_host, auth_port)
    status, payload = _http_json(
        'POST',
        (
            f'http://{netloc}/identitytoolkit.googleapis.com/v1/projects/'
            f'{PROJECT}/accounts:query'
        ),
        {},
        headers={'Authorization': 'Bearer owner'},
    )
    if status not in (200, 201) or not payload:
        raise PublicationValidationError(
            f'Auth emulator account query failed ({status}).'
        )
    count = payload.get('recordsCount')
    if isinstance(count, str) and count.isdigit():
        return int(count)
    if isinstance(count, int):
        return count
    return len(payload.get('userInfo') or [])


def sign_in_local_id(
    *, auth_host: str, auth_port: int, email: str, password: str
) -> str:
    """Sign in and return the UID. Does not return or log the ID token."""
    netloc = format_emulator_netloc(auth_host, auth_port)
    status, payload = _http_json(
        'POST',
        (
            f'http://{netloc}/identitytoolkit.googleapis.com/v1/'
            'accounts:signInWithPassword?key=fake-api-key'
        ),
        {
            'email': email,
            'password': password,
            'returnSecureToken': True,
        },
    )
    if status not in (200, 201) or not payload or not payload.get('localId'):
        raise PublicationValidationError(f'Auth sign-in failed for {email}.')
    return str(payload['localId'])


def _update_auth_credentials_in_place(
    *,
    auth_host: str,
    auth_port: int,
    local_id: str,
    email: str,
    password: str,
) -> None:
    _auth_admin(
        'accounts:update',
        {
            'localId': local_id,
            'email': email,
            'password': password,
            'returnSecureToken': False,
        },
        auth_host=auth_host,
        auth_port=auth_port,
    )


def _saved_uid_map(prior: dict[str, Any]) -> dict[str, str]:
    saved: dict[str, str] = {}
    for key, _account in _ACCOUNT_BINDINGS:
        uid = str(prior.get(key) or '').strip()
        if not uid:
            raise PublicationValidationError(
                f'Manifest is missing {key}. Refusing to create a replacement '
                'Auth account.'
            )
        saved[key] = uid
    if len(set(saved.values())) != len(saved):
        raise PublicationValidationError(
            'Manifest UIDs are not distinct. Refusing credential rewrite.'
        )
    return saved


def _rewrite_saved_auth_accounts(
    saved: dict[str, str], *, auth_host: str, auth_port: int
) -> None:
    """Change email/password on the saved UIDs. Never signs up a new account."""
    current = _lookup_by_local_ids(
        list(saved.values()), auth_host=auth_host, auth_port=auth_port
    )
    for key, account in _ACCOUNT_BINDINGS:
        uid = saved[key]
        user = current.get(uid)
        if user is None:
            raise PublicationValidationError(
                f'Auth account for saved {key} is missing. Refusing to '
                'create a replacement.'
            )
        if user.get('disabled') is True:
            raise PublicationValidationError(
                f'Auth account for saved {key} is disabled. Refusing rewrite.'
            )
    emails = [account['email'] for _key, account in _ACCOUNT_BINDINGS]
    email_to_uid = {
        account['email']: saved[key] for key, account in _ACCOUNT_BINDINGS
    }
    for hit in _lookup_by_emails(emails, auth_host=auth_host, auth_port=auth_port):
        email = str(hit.get('email') or '')
        owner = str(hit.get('localId') or '')
        expected = email_to_uid.get(email)
        if expected is None or owner != expected:
            raise PublicationValidationError(
                f'Email {email} is already used by a different Auth account. '
                'Refusing credential rewrite.'
            )
    for key, account in _ACCOUNT_BINDINGS:
        _update_auth_credentials_in_place(
            auth_host=auth_host,
            auth_port=auth_port,
            local_id=saved[key],
            email=account['email'],
            password=account['password'],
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
        prior.get('role') != role
        or prior.get('status') != 'active'
        or prior.get('displayName') != display_name
    ):
        raise PublicationValidationError(
            f'users/{uid} exists with incompatible profile; refusing overwrite.'
        )
    if prior.get('email') == email:
        return
    updated = dict(prior)
    updated['email'] = email
    storage.commit(
        [WriteOp(path=path, data=updated, expected_version=existing.version)]
    )


def setup(*, firestore_host: str, auth_host: str) -> dict[str, Any]:
    fs, auth = require_isolated_ports(firestore_host, auth_host)
    os.environ['FIRESTORE_EMULATOR_HOST'] = fs
    os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = auth
    _, auth_hostname, auth_port = require_emulator_destination(
        project_id=PROJECT, emulator_host=auth
    )

    # Saved UIDs are checked before any Auth create/sign-up. A credential
    # change updates those accounts in place and must not mint replacements.
    prior = load_manifest()
    if prior is not None:
        if prior.get('demo') not in (None, 'push_registration_android'):
            raise PublicationValidationError(
                f'Manifest demo={prior.get("demo")!r} is not '
                f'push_registration_android; refusing reuse.'
            )
        saved = _saved_uid_map(prior)
        _rewrite_saved_auth_accounts(
            saved, auth_host=auth_hostname, auth_port=auth_port
        )
        caretaker_a_uid = saved['caretaker_a_uid']
        caretaker_b_uid = saved['caretaker_b_uid']
        patient_uid = saved['patient_uid']
    else:
        caretaker_a_uid = ensure_auth_user(
            auth_host=auth_hostname,
            auth_port=auth_port,
            email=CARETAKER_A['email'],
            password=CARETAKER_A['password'],
            display_name=CARETAKER_A['displayName'],
        )
        caretaker_b_uid = ensure_auth_user(
            auth_host=auth_hostname,
            auth_port=auth_port,
            email=CARETAKER_B['email'],
            password=CARETAKER_B['password'],
            display_name=CARETAKER_B['displayName'],
        )
        patient_uid = ensure_auth_user(
            auth_host=auth_hostname,
            auth_port=auth_port,
            email=PATIENT['email'],
            password=PATIENT['password'],
            display_name=PATIENT['displayName'],
        )

    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=fs)
    _seed_active_profile(
        storage,
        uid=caretaker_a_uid,
        email=CARETAKER_A['email'],
        display_name=CARETAKER_A['displayName'],
        role='caretaker',
    )
    _seed_active_profile(
        storage,
        uid=caretaker_b_uid,
        email=CARETAKER_B['email'],
        display_name=CARETAKER_B['displayName'],
        role='caretaker',
    )
    _seed_active_profile(
        storage,
        uid=patient_uid,
        email=PATIENT['email'],
        display_name=PATIENT['displayName'],
        role='patient',
    )

    manifest = {
        'demo': 'push_registration_android',
        'firestore': fs,
        'auth': auth,
        'bridge': '127.0.0.1:18260',
        'project': PROJECT,
        'android_app_id': 'com.example.efrps_mobile',
        'caretaker_a_uid': caretaker_a_uid,
        'caretaker_b_uid': caretaker_b_uid,
        'patient_uid': patient_uid,
        'stable_installation_id': STABLE_INSTALLATION_ID,
        'stable_synthetic_token_present': True,
        'accounts': {
            'caretaker_a': {
                'email': CARETAKER_A['email'],
                'password': CARETAKER_A['password'],
                'displayName': CARETAKER_A['displayName'],
                'role': CARETAKER_A['role'],
            },
            'caretaker_b': {
                'email': CARETAKER_B['email'],
                'password': CARETAKER_B['password'],
                'displayName': CARETAKER_B['displayName'],
                'role': CARETAKER_B['role'],
            },
            'patient': {
                'email': PATIENT['email'],
                'password': PATIENT['password'],
                'displayName': PATIENT['displayName'],
                'role': PATIENT['role'],
            },
        },
        'note': (
            'Registration verification only. Synthetic FCM token. '
            'No notification delivery. Do not print bearer/registration tokens.'
        ),
    }
    save_manifest(manifest)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Set up physical-Android push registration demo accounts.'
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
    print('PASS: push registration Android demo accounts ready.')
    print(f'  manifest: {MANIFEST_PATH}')
    print(f'  caretaker A: {CARETAKER_A["email"]}')
    print(f'  caretaker B: {CARETAKER_B["email"]}')
    print(f'  patient:     {PATIENT["email"]}')
    print(
        f'  UIDs: A len={len(manifest["caretaker_a_uid"])} '
        f'B len={len(manifest["caretaker_b_uid"])} '
        f'patient len={len(manifest["patient_uid"])} '
        '(values not printed)'
    )
    print(f'  installationId: {STABLE_INSTALLATION_ID}')
    print('  synthetic token: present (value not printed)')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
