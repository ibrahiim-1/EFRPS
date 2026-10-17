"""Sanitized server-side inspection for the push registration Android demo.

Reads Auth/Firestore emulator state for demo accounts. Never prints bearer
tokens, registration tokens, or full ID tokens.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path
from typing import Any

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.emulator_storage import (  # noqa: E402
    EmulatorFirestoreStorage,
    require_emulator_destination,
)
from ai.verification.populate_emulator_records import PROJECT  # noqa: E402
from ai.verification.push_registration_android_demo import (  # noqa: E402
    MANIFEST_PATH,
    PREFERRED_AUTH,
    PREFERRED_FIRESTORE,
    STABLE_INSTALLATION_ID,
    load_manifest,
)

_TOKEN_KEYS = frozenset(
    {
        'registrationToken',
        'registration_token',
        'token',
        'idToken',
        'id_token',
        'refreshToken',
        'refresh_token',
        'bearer',
        'authorization',
    }
)


def _redact(value: Any) -> Any:
    if isinstance(value, dict):
        out: dict[str, Any] = {}
        for key, item in value.items():
            if key in _TOKEN_KEYS or 'token' in key.lower():
                out[key] = '<redacted>'
            else:
                out[key] = _redact(item)
        return out
    if isinstance(value, list):
        return [_redact(item) for item in value]
    return value


def _uid_label(uid: str) -> str:
    if len(uid) <= 8:
        return f'uid(len={len(uid)})'
    return f'uid(len={len(uid)}, prefix={uid[:4]}…)'


def inspect(*, firestore_host: str) -> int:
    prior = load_manifest()
    if prior is None:
        print(f'ERROR: missing manifest at {MANIFEST_PATH}', file=sys.stderr)
        return 2

    fs_endpoint = firestore_host
    require_emulator_destination(project_id=PROJECT, emulator_host=fs_endpoint)
    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=fs_endpoint)

    accounts = [
        ('caretaker_a', str(prior.get('caretaker_a_uid') or '')),
        ('caretaker_b', str(prior.get('caretaker_b_uid') or '')),
        ('patient', str(prior.get('patient_uid') or '')),
    ]

    print('Push registration Android demo — sanitized inspection')
    print(f'  project: {PROJECT}')
    print(f'  firestore: {fs_endpoint}')
    print(f'  expected installationId: {STABLE_INSTALLATION_ID}')
    print(f'  auth (from manifest): {prior.get("auth")}')
    print(f'  bridge (from manifest): {prior.get("bridge")}')
    print()

    for label, uid in accounts:
        if not uid:
            print(f'[{label}] missing uid in manifest')
            continue
        profile = storage.get(f'users/{uid}')
        print(f'[{label}] {_uid_label(uid)}')
        if profile is None:
            print('  profile: MISSING')
        else:
            data = profile.data
            print(
                f'  profile: role={data.get("role")} status={data.get("status")} '
                f'email={data.get("email")}'
            )
        # List registration docs under the user (emulator list API via scan).
        # EmulatorFirestoreStorage may not support collection list; probe known
        # registration doc by hashing is bridge-side — instead walk via REST
        # is heavy. Use storage.list if available.
        regs = _list_registrations(storage, uid)
        if not regs:
            print('  deviceRegistrations: (none)')
        else:
            print(f'  deviceRegistrations: {len(regs)}')
            for path, data in regs:
                safe = _redact(data)
                print(
                    f'    - doc={path} '
                    f'active={safe.get("active")} '
                    f'generation={safe.get("bindingGeneration")} '
                    f'installationId={safe.get("installationId")} '
                    f'androidAppId={safe.get("androidAppId")} '
                    f'token=<redacted present={bool(data.get("registrationToken"))}>'
                )
        print()

    print(
        'Ownership docs are not dumped in full. Confirm via registration '
        'active/generation above after register / deactivate / ownership_conflict.'
    )
    return 0


def _list_registrations(
    storage: EmulatorFirestoreStorage, uid: str
) -> list[tuple[str, dict[str, Any]]]:
    prefix = f'users/{uid}/deviceRegistrations'
    results: list[tuple[str, dict[str, Any]]] = []
    try:
        for path, doc in storage.list_documents(prefix):
            data = getattr(doc, 'data', None)
            if isinstance(data, dict):
                results.append((str(path), data))
    except Exception as exc:  # noqa: BLE001 — inspection best-effort
        print(f'  (registration list skipped: {type(exc).__name__})')
    return results


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Sanitized inspection of push registration Android demo state.'
    )
    parser.add_argument(
        '--firestore',
        default=os.environ.get('FIRESTORE_EMULATOR_HOST', PREFERRED_FIRESTORE),
    )
    parser.add_argument(
        '--auth',
        default=os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', PREFERRED_AUTH),
        help='Accepted for symmetry; Auth tokens are never printed.',
    )
    args = parser.parse_args(argv)
    _ = args.auth  # documented; unused (no token dump)
    try:
        return inspect(firestore_host=args.firestore)
    except Exception as exc:  # noqa: BLE001
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
