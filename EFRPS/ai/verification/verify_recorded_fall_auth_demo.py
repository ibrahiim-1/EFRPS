"""Focused Auth-binding and access checks for recorded-fall replay.

Run from ``EFRPS/``:

  python -m ai.verification.verify_recorded_fall_auth_demo

Binding tests do not invoke TFLite. Access tests reuse the isolated Auth +
Firestore demo already published by ``recorded_fall_auth_demo``; they do not
republish or retrain.
"""

from __future__ import annotations

import json
import os
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.allocation import AllocationState, AllocationStore
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.runtime.sensor_recordings import CATALOG_FALL_TRAIN
from ai.runtime.sensor_replay import (
    DEFAULT_INSTALL_ID,
    DEFAULT_PATIENT_ID,
    DEFAULT_STATE_DIR,
    SensorReplayEvidenceStore,
    bindings_for_catalog,
)
from ai.verification.recorded_fall_auth_demo import (
    INSTALL_ID,
    MANIFEST_PATH,
    OTHER_ACCOUNT,
    PATIENT_ACCOUNT,
    PREFERRED_AUTH,
    PREFERRED_FIRESTORE,
    assert_local_state_matches_auth_uid,
    require_auth_uid,
    require_isolated_demo_ports,
    seed_matching_patient_profile,
    sign_in_auth_session,
    verify_authenticated_access,
)


AUTH_UID = 'AuthFallReplayUid001'


class AuthBindingChecks(unittest.TestCase):
    def test_users_document_alone_is_not_authentication(self):
        with self.assertRaises(PublicationValidationError):
            require_auth_uid('')
        with self.assertRaises(PublicationValidationError):
            require_auth_uid(DEFAULT_PATIENT_ID)
        with self.assertRaises(PublicationValidationError):
            require_auth_uid('emu_patient_sensor_replay_fall_001')
        with self.assertRaises(PublicationValidationError):
            require_auth_uid(AUTH_UID, users_document_id='someone-else')
        self.assertEqual(require_auth_uid(AUTH_UID, users_document_id=AUTH_UID), AUTH_UID)

    def test_explicit_auth_uid_is_not_replaced_by_catalog_default(self):
        _entry, patient, install, state = bindings_for_catalog(
            CATALOG_FALL_TRAIN,
            patient_id=AUTH_UID,
            install_id=INSTALL_ID,
            state_dir=_ROOT / 'ai' / 'evaluation' / 'SensorReplay' / 'auth_fall_demo' / 'replay_state',
        )
        self.assertEqual(patient, AUTH_UID)
        self.assertNotEqual(patient, DEFAULT_PATIENT_ID)
        self.assertEqual(install, INSTALL_ID)
        self.assertNotEqual(install, DEFAULT_INSTALL_ID)
        self.assertNotEqual(state, DEFAULT_STATE_DIR)

    def test_reserved_manual_stack_auth_port_is_rejected(self):
        with self.assertRaises(PublicationValidationError):
            require_isolated_demo_ports('127.0.0.1:8210', '127.0.0.1:9200')
        with self.assertRaises(PublicationValidationError):
            require_isolated_demo_ports('127.0.0.1:8080', '127.0.0.1:9210')

    def test_incompatible_state_fails_without_overwrite_or_reset(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            AllocationStore(root / 'allocation.json').save(
                AllocationState(
                    patient_id='old-auth-uid',
                    install_id=INSTALL_ID,
                    allocation_epoch='epoch_keep',
                    risk_sequence=1,
                )
            )
            (root / 'sensor_replay_evidence.json').write_text(
                json.dumps(
                    {
                        'version': 1,
                        'patient_id': 'old-auth-uid',
                        'install_id': INSTALL_ID,
                        'allocation_epoch': 'epoch_keep',
                        'source_namespace': 'x',
                        'identity': {},
                    }
                ),
                encoding='utf-8',
            )
            before = {
                path.name: path.read_text(encoding='utf-8')
                for path in root.iterdir()
                if path.is_file()
            }
            with self.assertRaises(PublicationValidationError) as ctx:
                assert_local_state_matches_auth_uid(root, AUTH_UID)
            self.assertIn('Refusing overwrite or automatic reset', str(ctx.exception))
            after = {
                path.name: path.read_text(encoding='utf-8')
                for path in root.iterdir()
                if path.is_file()
            }
            self.assertEqual(after, before)

    def test_matching_or_empty_state_is_reusable(self):
        with TemporaryDirectory() as tmp:
            self.assertEqual(assert_local_state_matches_auth_uid(tmp, AUTH_UID), 'empty')
            AllocationStore(Path(tmp) / 'allocation.json').save(
                AllocationState(
                    patient_id=AUTH_UID,
                    install_id=INSTALL_ID,
                    allocation_epoch='epoch_ok',
                    risk_sequence=0,
                )
            )
            self.assertEqual(assert_local_state_matches_auth_uid(tmp, AUTH_UID), 'reuse')

    def test_conflicting_profile_is_not_mutated(self):
        storage = InMemoryRecordStorage()
        storage.commit(
            [
                WriteOp(
                    path=f'users/{AUTH_UID}',
                    data={
                        'displayName': 'Other',
                        'email': 'x@y.z',
                        'role': 'caretaker',
                        'status': 'active',
                    },
                    require_absent=True,
                )
            ]
        )
        before = storage.snapshot()
        commits = storage.commit_count
        with self.assertRaises(PublicationValidationError):
            seed_matching_patient_profile(
                storage,
                uid=AUTH_UID,
                email=PATIENT_ACCOUNT['email'],
                display_name=PATIENT_ACCOUNT['displayName'],
            )
        self.assertEqual(storage.snapshot(), before)
        self.assertEqual(storage.commit_count, commits)


class AuthAccessIntegrationChecks(unittest.TestCase):
    def test_owner_reads_published_docs_and_other_patient_cannot(self):
        if not MANIFEST_PATH.is_file():
            self.skipTest('Auth-fall demo manifest is not present; run setup first.')
        firestore = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip() or PREFERRED_FIRESTORE
        auth = os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip() or PREFERRED_AUTH
        demo = json.loads(MANIFEST_PATH.read_text(encoding='utf-8'))
        if demo.get('firestoreEmulator') != firestore or demo.get('authEmulator') != auth:
            self.skipTest(
                'Demo manifest endpoints do not match the current emulator hosts.'
            )
        owner = sign_in_auth_session(
            auth_host=auth,
            email=PATIENT_ACCOUNT['email'],
            password=PATIENT_ACCOUNT['password'],
        )
        other = sign_in_auth_session(
            auth_host=auth,
            email=OTHER_ACCOUNT['email'],
            password=OTHER_ACCOUNT['password'],
        )
        self.assertEqual(owner['uid'], demo['accounts']['patient']['uid'])
        self.assertEqual(other['uid'], demo['accounts']['otherPatient']['uid'])
        access = verify_authenticated_access(
            firestore_host=firestore,
            owner=owner,
            other=other,
            published_paths=list(demo['published_paths']),
        )
        self.assertEqual(access['owner_reads'], demo['published_paths'])
        self.assertTrue(access['other_patient_denied'])
        self.assertTrue(access['client_clinical_writes_denied'])
        self.assertGreaterEqual(len(access['owner_reads']), 3)


if __name__ == '__main__':
    unittest.main(verbosity=2)
