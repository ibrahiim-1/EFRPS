"""Read-only inspection for the selected real-Auth demo uid on emulator 8280."""

from __future__ import annotations

import os
import sys
from typing import Any, Mapping

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.production_registration_confirmation import (
    PRODUCTION_REGISTRATION_PROJECT_ID, enrollment_challenge_path,
)
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, AuthenticatedEnrollmentRefused, parse_options,
    require_caretaker_uid, require_firestore_host, require_request_id,
)

_STATUSES = frozenset({
    'pending', 'delivery_uncertain', 'delivery_rejected', 'confirmed',
    'expired', 'exhausted',
})


def parse_inspection_args(argv: list[str]) -> tuple[str, str]:
    options = parse_options(
        argv, switches=frozenset(), values=frozenset({'--caretaker-uid', '--request'}),
    )
    uid = require_caretaker_uid(options['--caretaker-uid'])
    request = require_request_id(options['--request'])
    return uid, request


def render_inspection(
    *, uid: str, challenge: Mapping[str, Any] | None,
    registrations: list[Mapping[str, Any]],
) -> list[str]:
    uid = require_caretaker_uid(uid)
    if challenge is not None and challenge.get('ownerUid') != uid:
        raise AuthenticatedEnrollmentRefused('inspection_owner_mismatch')
    if any(item.get('ownerUid') != uid for item in registrations):
        raise AuthenticatedEnrollmentRefused('inspection_owner_mismatch')
    # Only the selected uid and known status/boolean/integer values are printed.
    # No document-supplied strings (including malformed fields) are echoed.
    lines = [f'ownerUid={uid} storage=firestore_emulator']
    if challenge is None:
        lines.append('challenge present=False')
    else:
        status = challenge.get('status')
        if not isinstance(status, str) or status not in _STATUSES:
            status = 'invalid'
        accepted = challenge.get('deliveryAccepted')
        accepted = accepted if isinstance(accepted, bool) else 'invalid'
        lines.append(f'challenge present=True status={status} deliveryAccepted={accepted}')
    lines.append(f'registration_count={len(registrations)}')
    for item in registrations:
        generation = item.get('bindingGeneration')
        if not isinstance(generation, int) or isinstance(generation, bool) or generation < 1:
            generation = 'invalid'
        active = item.get('active')
        active = active if isinstance(active, bool) else 'invalid'
        same_installation = (
            challenge is not None
            and isinstance(challenge.get('installationId'), str)
            and item.get('installationId') == challenge.get('installationId')
        )
        lines.append(
            f'registration bindingGeneration={generation} active={active} '
            f'matchesChallengeInstallation={same_installation}'
        )
    return lines


def inspect_emulator(*, host: str, uid: str, request_id: str) -> list[str]:
    checked = require_firestore_host(host)
    uid = require_caretaker_uid(uid)
    request_id = require_request_id(request_id)
    storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=checked)
    challenge = storage.get(enrollment_challenge_path(
        project_id=PRODUCTION_REGISTRATION_PROJECT_ID, owner_uid=uid,
        enrollment_request_id=request_id,
    ))
    documents = storage.list_documents(f'users/{uid}/deviceRegistrations')
    return render_inspection(
        uid=uid, challenge=None if challenge is None else challenge.data,
        registrations=[document.data for _, document in documents],
    )


def main(argv: list[str] | None = None) -> None:
    try:
        uid, request = parse_inspection_args(list(sys.argv[1:] if argv is None else argv))
        lines = inspect_emulator(
            host=os.environ.get('FIRESTORE_EMULATOR_HOST', ''), uid=uid, request_id=request,
        )
    except AuthenticatedEnrollmentRefused as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except Exception:
        print('FAIL inspection_failed', file=sys.stderr)
        raise SystemExit(2) from None
    for line in lines:
        print(line, flush=True)


if __name__ == '__main__':
    main()
