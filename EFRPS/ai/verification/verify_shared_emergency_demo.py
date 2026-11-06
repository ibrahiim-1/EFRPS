"""One focused offline integration check for the shared presentation run."""

import json
import unittest
from datetime import datetime, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.fall_response import FixedClock
from ai.runtime.records.family_email_alerts import FamilyEmailRefused
from ai.runtime.records.storage import InMemoryRecordStorage
from ai.verification.authenticated_emergency_phone_demo import DemoRefused
from ai.verification.shared_emergency_demo import (
    _CARETAKER, SharedDemoRefused, run_dry_demo, send_shared_email, send_shared_push,
)


class SharedEmergencyDemoTest(unittest.TestCase):
    def test_supplied_engine_without_a_fall_does_not_fall_back_to_synthetic(self):
        clock = FixedClock(datetime(2026, 11, 6, 12, tzinfo=timezone.utc))
        storage = InMemoryRecordStorage()
        with TemporaryDirectory() as root, self.assertRaisesRegex(
            DemoRefused, '^demo_not_ready$',
        ):
            run_dry_demo(
                clock=clock, state_root=root, run_id='e' * 32, storage=storage,
                engine_for_patient=EFRPSPatientDecisionEngine,
            )
        self.assertEqual(storage.list_documents('hospitalDemoRuns'), [])
        self.assertEqual(storage.list_documents('pushDispatches'), [])
        self.assertEqual(storage.list_documents('familyEmailAttempts'), [])

    def test_one_incident_reaches_all_three_paths_without_network(self):
        clock = FixedClock(datetime(2026, 11, 6, 12, tzinfo=timezone.utc))
        with TemporaryDirectory() as root, patch(
            'socket.socket', side_effect=AssertionError('The dry run must not use the network'),
        ):
            ids = run_dry_demo(clock=clock, state_root=root, run_id='a' * 32)

        incident = ids['incident_id']
        self.assertRegex(incident, r'^[a-f0-9]{64}$')
        for path in (
            'caretaker_push_incident_id', 'family_email_incident_id',
            'hospital_assignment_incident_id',
        ):
            self.assertEqual(ids[path], incident)

    def test_replay_and_mismatched_run_refuse_before_transport_factories(self):
        clock = FixedClock(datetime(2026, 11, 6, 12, tzinfo=timezone.utc))
        storage = InMemoryRecordStorage()
        factory = Mock(side_effect=AssertionError('No transport may be constructed'))
        with TemporaryDirectory() as root:
            run_id = 'b' * 32
            run_dry_demo(clock=clock, state_root=root, run_id=run_id, storage=storage)
            options = dict(run_id=run_id, clock=clock, state_root=root, transport_factory=factory)
            with self.assertRaisesRegex(DemoRefused, '^attempt_already_planned$'):
                send_shared_push(storage, uid=_CARETAKER, **options)
            with self.assertRaisesRegex(FamilyEmailRefused, '^attempt_already_recorded$'):
                send_shared_email(storage, **options)

            path = Path(root) / run_id / 'manifest.json'
            manifest = json.loads(path.read_text(encoding='utf-8'))
            manifest['fallDocumentId'] = 'c' * 64
            path.write_text(json.dumps(manifest), encoding='utf-8')
            with self.assertRaisesRegex(SharedDemoRefused, '^incident_id_mismatch$'):
                send_shared_push(storage, uid=_CARETAKER, **options)
            with self.assertRaisesRegex(SharedDemoRefused, '^incident_id_mismatch$'):
                send_shared_email(storage, **options)
        factory.assert_not_called()


if __name__ == '__main__':
    unittest.main()
