"""Focused processor, HTTP and storage checks for Hospital/Admin."""

import json
import os
import time
import unittest
import uuid
from contextlib import contextmanager
from datetime import timedelta
from http.client import HTTPConnection
from threading import Thread

from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import FixedClock, SystemUtcClock, workflow_projection_path
from ai.runtime.records.hospital_demo_workflow import HospitalDemoRefused, HospitalDemoWorkflow
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT
from ai.verification.hospital_emulator_demo import PATH, HospitalDemoServer, prepare_run


class HospitalEmulatorDemoTest(unittest.TestCase):
    def setUp(self):
        self.run = 'a' * 32
        self.clock = SystemUtcClock()
        self.storage = InMemoryRecordStorage()
        self.incident = prepare_run(self.storage, run_id=self.run, clock=self.clock)
        self.workflow = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now)

    @contextmanager
    def server(self):
        workflow = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now)
        with HospitalDemoServer(workflow, port=0) as server:
            server.automatic_dispatch = 'dispatchStatus' in workflow.execute(actor='admin', action='view')
            thread = Thread(target=server.serve_forever, kwargs={'poll_interval': 0.01})
            thread.start()
            try:
                yield server.server_port
            finally:
                server.shutdown()
                thread.join()

    def request(self, port, actor, action='view', **fields):
        body = {'actor': actor, 'action': action}
        if action != 'view':
            body['runId'] = self.run
        body.update(fields)
        connection = HTTPConnection('127.0.0.1', port, timeout=5)
        try:
            connection.request('POST', PATH, json.dumps(body), {'Content-Type': 'application/json'})
            response = connection.getresponse()
            return response.status, json.loads(response.read())
        finally:
            connection.close()

    def test_http_assignment_access_and_response_survive_server_restart(self):
        with self.server() as port:
            _, initial = self.request(port, 'admin')
            self.assertEqual(initial['incidentId'], self.incident)
            self.assertIsNone(initial['assignedHospital'])
            self.assertEqual(self.request(port, 'city'), (403, {'error': 'access_denied'}))
            self.assertEqual(self.request(port, 'city', 'assign', hospital='city')[0], 403)
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city', runId='b'*32)[0], 409)
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 200)
            self.assertEqual(self.request(port, 'admin', 'acknowledge')[0], 403)
            for action in ('view', 'acknowledge', 'prepare'):
                self.assertEqual(self.request(port, 'riverside', action), (403, {'error': 'access_denied'}))
            self.assertEqual(self.request(port, 'city', 'prepare')[0], 409)
            self.assertEqual(self.request(port, 'city', 'acknowledge')[0], 200)
            status, saved = self.request(port, 'city', 'prepare')
            self.assertEqual(status, 200)
            self.assertTrue(saved['acknowledgedAt'])
            self.assertTrue(saved['preparingAt'])
            self.assertEqual(self.request(port, 'city', 'prepare'), (200, saved))
        with self.server() as port:
            self.assertEqual(self.request(port, 'city'), (200, saved))

    def test_unfinished_processor_projection_cannot_be_assigned(self):
        path = workflow_projection_path(self.workflow.patient_id, self.incident)
        old = self.storage.get(path)
        self.storage.commit([WriteOp(path, {**old.data, 'status': 'processing'}, expected_version=old.version)])
        with self.assertRaises(PublicationValidationError):
            self.workflow.execute(actor='admin', action='assign', run_id=self.run, hospital='city')
        self.assertIsNone(self.storage.get(self.workflow.path).data['assignedHospital'])

    def test_concurrent_assignment_keeps_winner(self):
        def race(_ops):
            self.storage.fail_before_commit = None
            self.workflow.execute(actor='admin', action='assign', run_id=self.run, hospital='riverside')

        self.storage.fail_before_commit = race
        with self.assertRaisesRegex(HospitalDemoRefused, '^already_assigned$'):
            self.workflow.execute(actor='admin', action='assign', run_id=self.run, hospital='city')
        self.assertEqual(self.storage.get(self.workflow.path).data['assignedHospital'], 'riverside')

    def test_deadline_survives_restart_and_exhaustion_allows_manual_assignment(self):
        self.clock = FixedClock(self.clock.now())
        self.run = 'b' * 32
        incident = prepare_run(self.storage, run_id=self.run, clock=self.clock, automatic=True)
        with self.server() as port:
            status, city = self.request(port, 'city')
            self.assertEqual((status, city['incidentId']), (200, incident))
            self.clock.advance(timedelta(seconds=59))
            self.assertEqual(self.request(port, 'city'), (200, city))
        with self.server() as port:
            self.clock.advance(timedelta(seconds=1))
            self.assertEqual(self.request(port, 'city', 'acknowledge')[0], 403)
            status, riverside = self.request(port, 'riverside')
            self.assertEqual((status, riverside['incidentId']), (200, incident))
            self.assertEqual(self.request(port, 'admin')[1]['noResponseHospitals'], ['city'])
            self.clock.advance(timedelta(seconds=60))
            _, exhausted = self.request(port, 'admin')
            self.assertEqual(exhausted['dispatchStatus'], 'no_hospital_accepted')
            self.assertEqual(exhausted['noResponseHospitals'], ['city', 'riverside'])
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 200)

    @unittest.skipUnless(os.environ.get('EFRPS_HOSPITAL_LIVE_TEST_HOST'), 'isolated emulator required')
    def test_real_emulator_handoff_without_dashboard_requests(self):
        self.storage = EmulatorFirestoreStorage(
            project_id=EMULATOR_PROJECT,
            emulator_host=os.environ['EFRPS_HOSPITAL_LIVE_TEST_HOST'],
        )
        self.run = uuid.uuid4().hex
        incident = prepare_run(self.storage, run_id=self.run, clock=self.clock, automatic=True)
        path = f'hospitalDemoRuns/{self.run}'
        with self.server() as port:
            status, city = self.request(port, 'city')
            self.assertEqual((status, city['incidentId']), (200, incident))
            self.assertEqual(self.request(port, 'riverside')[0], 403)
            print(f'live_emulator incident_id={incident} first=city deadline={city["responseDeadline"]}', flush=True)
            time.sleep(58)
            self.assertEqual(self.storage.get(path).data['assignedHospital'], 'city')
            time.sleep(4)
            current = self.storage.get(path).data
            self.assertEqual(current['assignedHospital'], 'riverside')
            self.assertEqual(current['dispatch']['noResponse'], ['city'])
            self.assertEqual(self.request(port, 'city', 'acknowledge')[0], 403)
            status, riverside = self.request(port, 'riverside')
            self.assertEqual((status, riverside['incidentId']), (200, incident))
            status, saved = self.request(port, 'riverside', 'acknowledge')
            self.assertEqual((status, saved['dispatchStatus'], saved['responseDeadline']), (200, 'acknowledged', None))


if __name__ == '__main__':
    unittest.main()
