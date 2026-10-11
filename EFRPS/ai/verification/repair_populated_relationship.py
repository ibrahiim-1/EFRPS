"""Repair malformed populated-emulator harness relationships (local only).

Fixes missing ``establishedAt`` / ``endedAt`` on the known harness relationship
without resetting accounts, clinical records, link phase, or unlink requests.
Does not revive ended relationships.

Usage (emulators running, cwd = EFRPS/):

  set FIRESTORE_EMULATOR_HOST=127.0.0.1:8080
  python -m ai.verification.repair_populated_relationship
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    FirestoreTimestamp,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.storage import WriteOp
from ai.verification.populate_emulator_records import (
    LINK_ID,
    PROJECT,
    SOURCE_LINK_REQUEST_ID,
    _relationship_missing_established_at,
)

DEFAULT_FIRESTORE = '127.0.0.1:8080'
MANIFEST_PATH = (
    _ROOT
    / 'ai'
    / 'evaluation'
    / 'RecordPublication'
    / 'populated_emulator_state'
    / 'expected_results_manifest.json'
)


def _reencode_timestamp_fields(data: dict) -> dict:
    """REST GET returns timestamps as RFC3339 strings; rewrite as typed stamps."""
    out = dict(data)
    for key in ('establishedAt', 'endedAt', 'updatedAt', 'createdAt', 'resolvedAt'):
        value = out.get(key)
        if isinstance(value, str) and 'T' in value:
            out[key] = FirestoreTimestamp(value)
    return out


def repair_relationship(storage: EmulatorFirestoreStorage, *, link_id: str) -> dict:
    path = f'relationships/{link_id}'
    existing = storage.get(path)
    if existing is None:
        return {'status': 'missing', 'path': path}

    data = _reencode_timestamp_fields(dict(existing.data))
    status = data.get('status')
    patient_id = data.get('patientId')
    caretaker_id = data.get('caretakerId')

    if status == 'ended':
        # Preserve ended relationships. Backfill timestamps only when absent —
        # never clear endedAt or revive to active.
        changed = False
        if _relationship_missing_established_at(data):
            data['establishedAt'] = FirestoreTimestamp.utc_now()
            changed = True
        if 'endedAt' not in data or data.get('endedAt') is None:
            data['endedAt'] = FirestoreTimestamp.utc_now()
            changed = True
        if not changed:
            return {
                'status': 'unchanged_ended',
                'linkId': link_id,
                'relationshipStatus': status,
                'patientId': patient_id,
                'caretakerId': caretaker_id,
            }
        storage.commit(
            [
                WriteOp(
                    path=path,
                    data=data,
                    expected_version=existing.version,
                )
            ]
        )
        return {
            'status': 'repaired_ended_timestamps',
            'linkId': link_id,
            'relationshipStatus': status,
            'patientId': patient_id,
            'caretakerId': caretaker_id,
        }

    if status != 'active':
        return {
            'status': 'skipped_unexpected_status',
            'linkId': link_id,
            'relationshipStatus': status,
            'patientId': patient_id,
            'caretakerId': caretaker_id,
        }

    needs_established = _relationship_missing_established_at(data)
    # Active contract: endedAt must be present and null.
    needs_ended_null = 'endedAt' not in data or data.get('endedAt') is not None
    if not needs_established and not needs_ended_null:
        return {
            'status': 'already_valid',
            'linkId': link_id,
            'relationshipStatus': status,
            'patientId': patient_id,
            'caretakerId': caretaker_id,
        }

    if needs_established:
        data['establishedAt'] = FirestoreTimestamp.utc_now()
    data['endedAt'] = None

    # Preserve every other field (ids, names, status, sourceLinkRequestId).
    # Do not touch patientLinkState or unlinkRequests.
    storage.commit(
        [
            WriteOp(
                path=path,
                data=data,
                expected_version=existing.version,
            )
        ]
    )
    return {
        'status': 'repaired_active',
        'linkId': link_id,
        'relationshipStatus': data.get('status'),
        'patientId': patient_id,
        'caretakerId': caretaker_id,
        'filledEstablishedAt': needs_established,
        'setEndedAtNull': needs_ended_null,
        'patientLinkStatePreserved': True,
        'note': (
            'patientLinkState / unlinkRequests were not modified. '
            f'sourceLinkRequestId={data.get("sourceLinkRequestId")!r} '
            f'(expected harness {SOURCE_LINK_REQUEST_ID!r}).'
        ),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('--project-id', default=PROJECT)
    parser.add_argument('--firestore-host', default=None)
    parser.add_argument('--link-id', default=LINK_ID)
    parser.add_argument(
        '--manifest',
        type=Path,
        default=MANIFEST_PATH,
        help='Optional manifest to verify patient/caretaker IDs still match',
    )
    parser.add_argument(
        '--no-manifest',
        action='store_true',
        help='Skip manifest UID checks (harness / unit tests)',
    )
    args = parser.parse_args()

    firestore_raw = (
        args.firestore_host
        or os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
        or DEFAULT_FIRESTORE
    )
    project, host, port = require_emulator_destination(
        project_id=args.project_id, emulator_host=firestore_raw
    )
    storage = EmulatorFirestoreStorage(
        project_id=project,
        emulator_host=format_emulator_netloc(host, port),
    )

    result = repair_relationship(storage, link_id=args.link_id)
    # Only enforce populated-setup manifest IDs for the canonical harness link.
    if (
        not args.no_manifest
        and args.link_id == LINK_ID
        and args.manifest.exists()
        and result.get('patientId')
    ):
        manifest = json.loads(args.manifest.read_text(encoding='utf-8'))
        expected_patient = manifest.get('accounts', {}).get('patient_a', {}).get(
            'uid'
        )
        expected_care = manifest.get('accounts', {}).get('caretaker', {}).get('uid')
        if expected_patient and result.get('patientId') != expected_patient:
            raise SystemExit(
                f'Repair refused: patientId mismatch '
                f'{result.get("patientId")!r} vs manifest {expected_patient!r}'
            )
        if expected_care and result.get('caretakerId') != expected_care:
            raise SystemExit(
                f'Repair refused: caretakerId mismatch '
                f'{result.get("caretakerId")!r} vs manifest {expected_care!r}'
            )

    print(json.dumps(result, indent=2))
    if result['status'] in {
        'repaired_active',
        'already_valid',
        'repaired_ended_timestamps',
        'unchanged_ended',
    }:
        print('PASS: populated relationship repair')
    elif result['status'] == 'missing':
        raise SystemExit(
            'Relationship document missing — run setup:populated-records first.'
        )
    else:
        raise SystemExit(f'Repair incomplete: {result}')


if __name__ == '__main__':
    main()
