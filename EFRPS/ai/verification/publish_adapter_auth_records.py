"""Publish a small adapter-written record set for JS rules-unit-testing.

Harness consumers must seed users/relationships only. This process writes
clinical records exclusively through PatientRecordPublisher +
EmulatorFirestoreStorage, then emits a JSON manifest of document ids.

Usage (cwd = EFRPS/, FIRESTORE_EMULATOR_HOST set):

  python -m ai.verification.publish_adapter_auth_records --manifest PATH
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.activity_history import ActivitySegment
from ai.runtime.fall_events import ConfirmableFallEvent
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.publisher import PatientRecordPublisher
from ai.runtime.records.storage import WriteOp


PROJECT = 'demo-efrps-accounts'
PATIENT = 'emu_patient_adapter_auth_001'
CARETAKER = 'emu_caretaker_adapter_auth_001'
OTHER = 'emu_other_adapter_auth_001'
LINK_ID = 'rel_adapter_auth_1'


def _host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip()
    if not env:
        raise SystemExit('FIRESTORE_EMULATOR_HOST is required')
    _, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=env
    )
    return format_emulator_netloc(host, port)


def _seed_accounts(storage: EmulatorFirestoreStorage) -> None:
    for uid, role, email, name in [
        (PATIENT, 'patient', 'adapter.auth.patient@example.com', 'Adapter Auth Patient'),
        (CARETAKER, 'caretaker', 'adapter.auth.care@example.com', 'Adapter Auth Care'),
        (OTHER, 'patient', 'adapter.auth.other@example.com', 'Adapter Auth Other'),
    ]:
        path = f'users/{uid}'
        existing = storage.get(path)
        payload = {
            'displayName': name,
            'email': email,
            'role': role,
            'status': 'active',
        }
        if existing is None:
            storage.commit([WriteOp(path=path, data=payload, require_absent=True)])
        else:
            storage.commit(
                [
                    WriteOp(
                        path=path,
                        data=payload,
                        expected_version=existing.version,
                    )
                ]
            )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('--manifest', required=True, type=Path)
    args = parser.parse_args()

    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=_host())
    # Users may already be seeded by the JS harness; refresh profiles only.
    _seed_accounts(storage)

    binding = NamespaceBinding(
        patient_id=PATIENT,
        install_id='install_adapter_auth',
        allocation_epoch='epoch_adapter_auth_1',
    )
    allocation = AllocationState(
        patient_id=PATIENT,
        install_id=binding.install_id,
        allocation_epoch=binding.allocation_epoch,
    )
    projector = PatientRecordProjector(binding, allocation=allocation)
    publisher = PatientRecordPublisher(
        storage,
        patient_id=PATIENT,
        profile_lookup=lambda uid: (
            storage.get(f'users/{uid}').data
            if storage.get(f'users/{uid}') is not None
            else None
        ),
    )

    window = projector.project_activity_window(
        interval_start=datetime(2026, 3, 16, 9, 0, 0),
        interval_end=datetime(2026, 3, 16, 9, 2, 0),
        segments=[
            ActivitySegment(
                activity='WALKING',
                start_time=datetime(2026, 3, 16, 9, 0, 0),
                end_time=datetime(2026, 3, 16, 9, 1, 0),
            ),
            ActivitySegment(
                activity='SITTING',
                start_time=datetime(2026, 3, 16, 9, 1, 0),
                end_time=datetime(2026, 3, 16, 9, 2, 0),
            ),
        ],
    )
    assert publisher.publish_window(window).written

    risk = projector.project_risk_snapshot(
        {
            'patient_id': PATIENT,
            'calculated_at': '2026-03-16T09:03:00',
            'risk': {
                'raw_score': 0,
                'final_score': 0,
                'risk_level': 'LOW',
                'components': {
                    'recent_serious_fall_event': {'points': 0, 'maximum': 40},
                    'persistent_shuffling': {
                        'points': 0,
                        'maximum': 25,
                        'available': False,
                        'ratio': None,
                    },
                    'possible_fall_frequency': {'points': 0, 'maximum': 15},
                    'mobility_decline': {
                        'points': 0,
                        'maximum': 20,
                        'available': False,
                        'decline_ratio': None,
                    },
                },
                'safety_overrides': [],
                'reasons': ['adapter auth fixture'],
            },
        }
    )
    assert publisher.publish_document(risk).written

    fall = projector.project_fall_event(
        ConfirmableFallEvent(
            event_id='PFE_ADAPTER_AUTH',
            started_at=datetime(2026, 3, 16, 9, 5, 0),
            peak_fall_probability=0.77,
            positive_window_count=1,
            status='EMERGENCY_USER_REQUESTED',
            resolved_at=datetime(2026, 3, 16, 9, 5, 30),
            confirmation_result='CALL_FOR_HELP',
        )
    )
    assert publisher.publish_document(fall).written

    manifest = {
        'meta': {
            'patientId': PATIENT,
            'caretakerId': CARETAKER,
            'otherId': OTHER,
            'linkId': LINK_ID,
            'source': 'PatientRecordPublisher+EmulatorFirestoreStorage',
        },
        'activityWindow': {
            'documentId': window.window.document_id,
            'segmentCount': window.segment_count,
        },
        'activitySegments': [
            {'documentId': s.document_id, 'windowId': window.window.document_id}
            for s in window.segments
        ],
        'riskSnapshot': {'documentId': risk.document_id},
        'fallEvent': {'documentId': fall.document_id, 'status': fall.data['status']},
    }
    args.manifest.parent.mkdir(parents=True, exist_ok=True)
    args.manifest.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print(f'PASS: wrote adapter auth manifest to {args.manifest}')


if __name__ == '__main__':
    main()
