"""Explicitly create one missing local caretaker fixture. Never real Auth."""

from __future__ import annotations

import os
import sys

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, AuthenticatedEnrollmentRefused, create_missing_emulator_profile,
    parse_options, require_caretaker_uid, require_firestore_host,
)


def parse_setup_args(argv: list[str]) -> str:
    options = parse_options(
        argv, switches=frozenset({'--create-missing-emulator-caretaker'}),
        values=frozenset({'--caretaker-uid'}),
    )
    return require_caretaker_uid(options['--caretaker-uid'])


def main(argv: list[str] | None = None) -> None:
    try:
        uid = parse_setup_args(list(sys.argv[1:] if argv is None else argv))
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        outcome = create_missing_emulator_profile(storage, uid)
    except AuthenticatedEnrollmentRefused as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except Exception:
        print('FAIL profile_setup_failed', file=sys.stderr)
        raise SystemExit(2) from None
    print(
        f'profile_setup={outcome} ownerUid={uid} storage=firestore_emulator '
        f'host={host} role_source=operator_emulator_fixture not_production_role_verification',
        flush=True,
    )


if __name__ == '__main__':
    main()
