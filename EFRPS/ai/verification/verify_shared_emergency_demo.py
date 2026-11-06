"""One focused offline integration check for the shared presentation run."""

import unittest
from datetime import datetime, timezone
from tempfile import TemporaryDirectory
from unittest.mock import patch

from ai.runtime.records.fall_response import FixedClock
from ai.verification.shared_emergency_demo import run_dry_demo


class SharedEmergencyDemoTest(unittest.TestCase):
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


if __name__ == '__main__':
    unittest.main()
