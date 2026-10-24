"""Read enrollment emulator documents without tokens, proofs, or ID tokens.

Does not start FCM delivery and does not open a service-account file.
A missing document is reported as absent. Nothing is created or deleted.
"""

from __future__ import annotations

import sys
from typing import Any, Mapping

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.production_registration_confirmation import (
    PRODUCTION_REGISTRATION_PROJECT_ID,
    enrollment_challenge_path,
)
from ai.verification.serve_enrollment_real_delivery import (
    DEMO_UID,
    FIRESTORE_HOST,
    RealDeliveryRefused,
    require_isolated_emulator_host,
)

CHALLENGE_PUBLIC = (
    'status',
    'deliveryAccepted',
    'enrollmentRequestId',
    'installationId',
    'ownerUid',
)
REGISTRATION_PUBLIC = (
    'bindingGeneration',
    'active',
    'enrollmentRequestId',
    'installationId',
    'ownerUid',
    'duplicate',
)


def summarize_fields(data: Mapping[str, Any] | None, fields: tuple[str, ...]) -> dict[str, Any]:
    if data is None:
        return {'present': False}
    summary: dict[str, Any] = {'present': True}
    for key in fields:
        if key in data:
            summary[key] = data[key]
    return summary


def parse_inspect_args(argv: list[str]) -> str:
    if argv.count('--request') != 1:
        raise RealDeliveryRefused('--request <enrollmentRequestId> is required')
    index = argv.index('--request')
    if index + 1 >= len(argv):
        raise RealDeliveryRefused('enrollment request id is missing')
    request_id = argv[index + 1]
    if request_id.startswith('-') or not request_id:
        raise RealDeliveryRefused('enrollment request id is missing')
    extras = [item for item in argv if item not in ('--request', request_id)]
    if extras:
        raise RealDeliveryRefused('unrecognized arguments')
    return request_id


def render_inspection(
    *,
    challenge: Mapping[str, Any] | None,
    registrations: list[Mapping[str, Any]],
) -> list[str]:
    challenge_summary = summarize_fields(challenge, CHALLENGE_PUBLIC)
    lines = ['challenge ' + _format_summary(challenge_summary)]
    matched = [
        item
        for item in registrations
        if item.get('ownerUid') in (None, DEMO_UID)
    ]
    lines.append(f'registration_count={len(matched)}')
    for item in matched:
        lines.append(
            'registration ' + _format_summary(summarize_fields(item, REGISTRATION_PUBLIC))
        )
    return lines


def _format_summary(summary: Mapping[str, Any]) -> str:
    return ' '.join(f'{key}={summary[key]}' for key in summary)


def inspect_emulator(*, host: str, request_id: str) -> list[str]:
    checked = require_isolated_emulator_host(host)
    storage = EmulatorFirestoreStorage(
        project_id='demo-efrps-accounts',
        emulator_host=checked,
    )
    challenge_doc = storage.get(
        enrollment_challenge_path(
            project_id=PRODUCTION_REGISTRATION_PROJECT_ID,
            owner_uid=DEMO_UID,
            enrollment_request_id=request_id,
        )
    )
    registrations = storage.list_documents(f'users/{DEMO_UID}/deviceRegistrations')
    return render_inspection(
        challenge=None if challenge_doc is None else challenge_doc.data,
        registrations=[document.data for _, document in registrations],
    )


def main(argv: list[str] | None = None) -> None:
    import os

    try:
        request_id = parse_inspect_args(list(sys.argv[1:] if argv is None else argv))
        lines = inspect_emulator(
            host=os.environ.get('FIRESTORE_EMULATOR_HOST', ''),
            request_id=request_id,
        )
    except RealDeliveryRefused as exc:
        print(f'FAIL {exc.message}', file=sys.stderr)
        raise SystemExit(2) from exc
    except Exception as exc:
        print(
            'FAIL emulator inspection did not complete. '
            'No document was created or deleted.',
            file=sys.stderr,
        )
        print(f'FAIL {type(exc).__name__}', file=sys.stderr)
        raise SystemExit(2) from exc
    for line in lines:
        print(line, flush=True)


if __name__ == '__main__':
    main()
