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
            initial = workflow.execute(actor='admin', action='view')
            server.automatic_dispatch = 'dispatchStatus' in initial or 'locationStatus' in initial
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

    def test_automatic_access_and_response_survive_server_restart(self):
        with self.server() as port:
            _, initial = self.request(port, 'admin')
            self.assertEqual(initial['incidentId'], self.incident)
            self.assertEqual(initial['assignedHospital'], 'city')
            self.assertEqual(self.request(port, 'city', 'assign', hospital='city')[0], 403)
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city', runId='b'*32)[0], 403)
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 403)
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

    def test_unfinished_processor_projection_cannot_be_automatically_assigned(self):
        self.incident = self.prepare_location_run()
        self.workflow = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now)
        path = workflow_projection_path(self.workflow.patient_id, self.incident)
        old = self.storage.get(path)
        self.storage.commit([WriteOp(path, {**old.data, 'status': 'processing'}, expected_version=old.version)])
        with self.assertRaises(PublicationValidationError):
            self.workflow.execute(actor='patient', action='location', run_id=self.run, location={
                'status': 'captured', 'latitude': 33.70, 'longitude': 73.05, 'accuracyM': 15,
            })
        self.assertIsNone(self.storage.get(self.workflow.path).data['assignedHospital'])

    def test_unable_after_ack_hands_off_and_dispatch_survives_restart(self):
        self.clock = FixedClock(self.clock.now())
        with self.server() as port:
            first = self.request(port, 'city')[1]
            for actor in ('admin', 'patient', 'riverside'):
                for action in ('unable_to_respond', 'ambulance_dispatched'):
                    self.assertEqual(self.request(port, actor, action)[0], 403)
            self.assertEqual(self.request(port, 'city', 'ambulance_dispatched')[0], 409)
            self.assertEqual(self.request(port, 'city', 'acknowledge')[0], 200)
            prepared = self.request(port, 'city', 'prepare')[1]
            legacy = self.storage.get(self.workflow.path)
            self.storage.commit([WriteOp(
                self.workflow.path, {key: value for key, value in legacy.data.items() if key != 'responseHistory'},
                expected_version=legacy.version,
            )])
            status, handed_off = self.request(port, 'city', 'unable_to_respond')
            self.assertEqual((status, handed_off['incidentId'], handed_off['assignedHospital']),
                             (200, self.incident, 'riverside'))
            self.assertEqual(handed_off['recordedResponse']['status'], 'unable_to_respond')
            self.assertNotIn('patientLocation', handed_off)
            self.assertIsNone(handed_off['acknowledgedAt'])
            self.assertIsNone(handed_off['preparingAt'])
            self.assertEqual(handed_off['dispatchStatus'], 'awaiting_response')
            self.assertEqual(handed_off['responseHistory'][:2], prepared['responseHistory'])
            for action in ('view', 'acknowledge', 'prepare', 'unable_to_respond', 'ambulance_dispatched'):
                self.assertEqual(self.request(port, 'city', action)[0], 403)
            next_offer = self.request(port, 'riverside')[1]
            self.assertEqual(next_offer['patientLocation'], first['patientLocation'])
            self.assertEqual(self.request(port, 'riverside', 'ambulance_dispatched')[0], 409)
            self.assertEqual(self.request(port, 'riverside', 'acknowledge')[0], 200)
            status, dispatched = self.request(port, 'riverside', 'ambulance_dispatched')
            self.assertEqual((status, dispatched['dispatchStatus']), (200, 'ambulance_dispatched'))
            self.assertTrue(dispatched['dispatchedAt'])
            self.assertIsNone(dispatched['preparingAt'])  # Preparing is an optional operational update.
            self.assertEqual([entry['status'] for entry in dispatched['responseHistory']], [
                'acknowledged', 'preparing_response', 'unable_to_respond', 'acknowledged', 'ambulance_dispatched',
            ])
            self.assertEqual(self.request(port, 'riverside', 'unable_to_respond')[0], 409)
            self.assertEqual(self.request(port, 'riverside', 'prepare')[0], 409)
            self.assertEqual(self.request(port, 'riverside', 'ambulance_dispatched'), (200, dispatched))
        self.clock.advance(timedelta(seconds=61))
        with self.server() as port:
            self.assertEqual(self.request(port, 'riverside'), (200, dispatched))
            self.assertEqual(self.request(port, 'patient')[1]['dispatchedAt'], dispatched['dispatchedAt'])
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 403)

    def test_explicit_declines_exhaust_candidates_without_becoming_timeouts(self):
        with self.server() as port:
            self.assertEqual(self.request(port, 'city', 'unable_to_respond')[1]['assignedHospital'], 'riverside')
            status, exhausted = self.request(port, 'riverside', 'unable_to_respond')
            self.assertEqual((status, exhausted['incidentId'], exhausted['assignedHospital']), (200, self.incident, None))
            self.assertEqual(exhausted['dispatchStatus'], 'no_hospital_accepted')
            admin = self.request(port, 'admin')[1]
            self.assertEqual(admin['noResponseHospitals'], [])
            self.assertEqual([entry['hospitalId'] for entry in admin['responseHistory']], ['city', 'riverside'])
            self.assertTrue(all(entry['status'] == 'unable_to_respond' for entry in admin['responseHistory']))
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 403)
            self.assertEqual(self.request(port, 'riverside', 'unable_to_respond')[0], 403)

    def test_dispatch_and_decline_race_commits_only_one_outcome(self):
        self.clock = FixedClock(self.clock.now())
        for winner in ('unable_to_respond', 'ambulance_dispatched'):
            with self.subTest(winner=winner):
                run = uuid.uuid4().hex
                prepare_run(self.storage, run_id=run, clock=self.clock)
                workflow = HospitalDemoWorkflow(self.storage, run, clock=self.clock.now)
                workflow.execute(actor='city', action='acknowledge', run_id=run)

                def race(_ops):
                    self.storage.fail_before_commit = None
                    workflow.execute(actor='city', action=winner, run_id=run)

                self.storage.fail_before_commit = race
                loser = 'ambulance_dispatched' if winner == 'unable_to_respond' else 'unable_to_respond'
                with self.assertRaises(HospitalDemoRefused):
                    workflow.execute(actor='city', action=loser, run_id=run)
                saved = workflow.execute(actor='admin', action='view')
                self.assertEqual(saved['assignedHospital'], 'riverside' if winner == 'unable_to_respond' else 'city')
                self.assertEqual([entry['status'] for entry in saved['responseHistory']], ['acknowledged', winner])
                self.assertEqual(saved['dispatchedAt'] is not None, winner == 'ambulance_dispatched')

    def test_concurrent_location_results_keep_the_automatic_winner(self):
        self.prepare_location_run()
        self.workflow = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now)
        location = {'status': 'captured', 'latitude': 33.74, 'longitude': 73.08, 'accuracyM': 15}

        def race(_ops):
            self.storage.fail_before_commit = None
            self.workflow.execute(actor='patient', action='location', run_id=self.run, location=location)

        self.storage.fail_before_commit = race
        with self.assertRaisesRegex(HospitalDemoRefused, '^location_already_resolved$'):
            self.workflow.execute(
                actor='patient', action='location', run_id=self.run,
                location={**location, 'latitude': 33.70},
            )
        self.assertEqual(self.storage.get(self.workflow.path).data['assignedHospital'], 'riverside')

    def test_deadline_survives_restart_and_exhaustion_cannot_be_manually_overridden(self):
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
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 403)
            self.assertIsNone(self.request(port, 'admin')[1]['assignedHospital'])

    def prepare_location_run(self, *, registered_hospitals=False, locked_monitoring=False):
        if host := os.environ.get('EFRPS_HOSPITAL_LIVE_TEST_HOST'):
            self.storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        self.run = uuid.uuid4().hex
        return prepare_run(
            self.storage, run_id=self.run, clock=self.clock, patient_location=True,
            registered_hospitals=registered_hospitals,
            locked_monitoring=locked_monitoring,
        )

    def test_device_coordinates_rank_hospitals_for_the_same_incident(self):
        incident = self.prepare_location_run()
        location = {'status': 'captured', 'latitude': 33.740, 'longitude': 73.080, 'accuracyM': 15}
        with self.server() as port:
            self.assertEqual(self.request(port, 'patient')[1]['locationStatus'], 'pending')
            self.assertEqual(self.request(port, 'admin', 'location', location=location)[0], 403)
            self.assertEqual(self.request(port, 'patient', 'location', location={**location, 'latitude': 91})[0], 400)
            status, assigned = self.request(port, 'patient', 'location', location=location)
            self.assertEqual((status, assigned['assignedHospital']), (200, 'riverside'))
            self.assertEqual((assigned['incidentId'], assigned['locationStatus']), (incident, 'captured'))
            self.assertEqual(self.request(port, 'city')[0], 403)
            hospital_view = self.request(port, 'riverside')[1]
            self.assertEqual(hospital_view['patientLocation'], location)
            self.assertTrue(hospital_view['locationReceivedAt'])
            self.assertNotIn('patientLocation', self.request(port, 'admin')[1])
        stored = self.storage.get(f'hospitalDemoRuns/{self.run}').data
        self.assertEqual(stored['patientLocation'], location)

    def test_permission_denial_pauses_routing_until_current_location_recovers(self):
        incident = self.prepare_location_run()
        with self.server() as port:
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 403)
            status, denied = self.request(port, 'patient', 'location', location={'status': 'permission_denied'})
            self.assertEqual((status, denied['locationStatus'], denied['assignedHospital']), (200, 'permission_denied', None))
            self.assertEqual(denied['dispatchStatus'], 'waiting_for_location')
            self.assertEqual(self.request(port, 'city')[0], 403)
        with self.server() as port:
            self.assertEqual(self.request(port, 'admin', 'assign', hospital='city')[0], 403)
            status, assigned = self.request(port, 'patient', 'location', location={
                'status': 'captured', 'latitude': 33.70, 'longitude': 73.05, 'accuracyM': 15,
            })
            self.assertEqual((status, assigned['incidentId'], assigned['assignedHospital']), (200, incident, 'city'))
            self.assertTrue(assigned.get('responseDeadline'))
            self.assertEqual(self.request(port, 'riverside')[0], 403)
            self.assertEqual(self.request(port, 'city', 'acknowledge')[1]['incidentId'], incident)
        stored = self.storage.get(f'hospitalDemoRuns/{self.run}').data
        self.assertEqual(stored['patientLocation']['status'], 'captured')

    def test_registered_coordinates_drive_assignment_and_handoff(self):
        if host := os.environ.get('EFRPS_HOSPITAL_LIVE_TEST_HOST'):
            self.storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        self.clock = FixedClock(self.clock.now())
        self.run = uuid.uuid4().hex
        incident = prepare_run(
            self.storage, run_id=self.run, clock=self.clock,
            patient_location=True, registered_hospitals=True,
        )
        prefix = f'hreg-{self.run[:8]}'
        ids = {name: f'{prefix}-{name}' for name in ('near', 'next', 'pending', 'rejected', 'inactive')}
        with self.server() as port:
            details = {'name': 'Demo hospital', 'email': 'demo@example.invalid', 'contact': '0211234567',
                       'address': 'Demo street', 'latitude': 33.7, 'longitude': 73.05}
            self.assertEqual(self.request(
                port, 'registration', 'register', hospital=ids['near'],
                details={**details, 'latitude': 91},
            )[0], 400)
            for name, latitude in zip(ids, (33.71, 33.73, 33.701, 33.702, 33.703)):
                registration = {**details, 'name': name, 'latitude': latitude}
                args = {'hospital': ids[name], 'details': registration}
                self.assertEqual(self.request(port, 'registration', 'register', **args)[0], 200)
                if name != 'pending':
                    decision = 'rejected' if name == 'rejected' else 'approved'
                    self.assertEqual(self.request(
                        port, 'admin', 'review', hospital=ids[name], value=decision,
                    )[0], 200)
            self.assertEqual(self.request(
                port, 'patient', 'review', hospital=ids['pending'], value='approved',
            )[0], 403)
            self.assertEqual(self.request(
                port, 'admin', 'availability', hospital=ids['inactive'], value='inactive',
            )[0], 200)
        with self.server() as port:
            registrations = self.request(port, 'admin', 'registrations')[1]['registrations']
            near = next(item for item in registrations if item['id'] == ids['near'])
            self.assertEqual((near['latitude'], near['longitude']), (33.71, 73.05))
            location = {'status': 'captured', 'latitude': 33.7, 'longitude': 73.05, 'accuracyM': 15}
            status, first = self.request(port, 'patient', 'location', location=location)
            self.assertEqual((status, first['assignedHospital'], first['incidentId']), (200, ids['near'], incident))
            self.clock.advance(timedelta(seconds=60))
            status, second = self.request(port, ids['next'])
            self.assertEqual((status, second['incidentId']), (200, incident))
            self.assertEqual(self.request(port, 'admin')[1]['noResponseHospitals'], [ids['near']])
            self.assertEqual(self.request(port, ids['near'], 'acknowledge')[0], 403)
            self.assertEqual(self.request(port, ids['next'], 'acknowledge')[0], 200)

    def test_registered_permission_denial_recovery_uses_only_eligible_hospitals(self):
        incident = self.prepare_location_run(registered_hospitals=True)
        hospital = f'hreg-{self.run[:8]}-manual'
        details = {
            'name': 'Manual demo hospital', 'email': 'demo@example.invalid', 'contact': '0211234567',
            'address': 'Demo street', 'latitude': 33.71, 'longitude': 73.05,
        }
        with self.server() as port:
            self.assertEqual(self.request(
                port, 'registration', 'register', hospital=hospital, details=details,
            )[0], 200)
            status, pending = self.request(port, 'patient')
            self.assertEqual((status, pending['locationStatus']), (200, 'pending'))
            status, denied = self.request(port, 'patient', 'location', location={'status': 'permission_denied'})
            self.assertEqual(
                (status, denied['incidentId'], denied['locationStatus'], denied['assignedHospital']),
                (200, incident, 'permission_denied', None),
            )
            self.assertEqual(self.request(port, 'admin', 'assign', hospital=hospital)[0], 403)
            self.assertEqual(self.request(port, 'admin', 'review', hospital=hospital, value='approved')[0], 200)
            self.assertEqual(self.request(port, 'admin', 'assign', hospital=hospital)[0], 403)
            status, assigned = self.request(port, 'patient', 'location', location={
                'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15,
            })
            self.assertEqual((status, assigned['incidentId'], assigned['assignedHospital']), (200, incident, hospital))
            status, acknowledged = self.request(port, hospital, 'acknowledge')
            self.assertEqual((status, acknowledged['incidentId']), (200, incident))
            self.assertTrue(acknowledged['acknowledgedAt'])

    def test_monitoring_readiness_health_loss_and_location_recovery(self):
        self.clock = FixedClock(self.clock.now())
        hospital = f'hreg-{uuid.uuid4().hex}-locked'
        details = {
            'name': 'Locked demo hospital', 'email': 'demo@example.invalid', 'contact': '0211234567',
            'address': 'Demo street', 'latitude': 33.71, 'longitude': 73.05,
        }
        captured = {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15}
        for outcome in ('captured', 'unavailable', 'timeout'):
            with self.subTest(outcome=outcome):
                incident = self.prepare_location_run(registered_hospitals=True, locked_monitoring=True)
                workflow = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now)
                with self.server() as port:
                    if outcome == 'captured':
                        self.assertEqual(self.request(
                            port, 'registration', 'register', hospital=hospital, details=details,
                        )[0], 200)
                        self.assertEqual(self.request(
                            port, 'admin', 'review', hospital=hospital, value='approved',
                        )[0], 200)
                    with self.assertRaisesRegex(HospitalDemoRefused, 'monitoring_not_ready'):
                        workflow.trigger_monitoring_fall()
                    self.assertEqual(self.request(
                        port, 'patient', 'monitoring_ready', location={'status': 'unavailable'},
                    )[0], 409)
                    self.assertEqual(self.request(
                        port, 'patient', 'monitoring_ready', location=captured,
                    )[1]['monitoringStatus'], 'ready')
                    health = self.request(
                        port, 'patient', 'monitoring_health', location={'status': 'unavailable'},
                    )[1]
                    self.assertEqual(health['monitoringLocationStatus'], 'unavailable')
                    self.assertEqual(health['monitoringStatus'], 'ready')
                    self.assertEqual(self.request(port, 'patient', 'location', location=captured)[0], 409)
                    self.assertEqual(self.request(port, 'patient', 'monitoring_location', location=captured)[0], 409)
                    self.assertEqual(workflow.trigger_monitoring_fall(), incident)
                    self.assertEqual(workflow.trigger_monitoring_fall(), incident)
                    if outcome == 'timeout':
                        self.clock.advance(timedelta(seconds=45))
                        status, saved = self.request(port, 'admin')
                    else:
                        status, saved = self.request(
                            port, 'patient', 'monitoring_location',
                            location=captured if outcome == 'captured' else {'status': 'unavailable'},
                        )
                    self.assertEqual((status, saved['incidentId']), (200, incident))
                    self.assertEqual(saved['monitoringLocationSource'], 'timeout' if outcome == 'timeout' else 'locked_phone')
                    if outcome == 'captured':
                        self.assertEqual(saved['assignedHospital'], hospital)
                    else:
                        self.assertEqual(saved['locationStatus'], 'unavailable')
                        self.assertIsNone(saved['assignedHospital'])
                        self.assertEqual(saved['dispatchStatus'], 'waiting_for_location')
                        self.assertEqual(self.request(port, 'admin', 'assign', hospital=hospital)[0], 403)
                        self.assertEqual(self.request(port, hospital, 'acknowledge')[0], 403)
                        status, recovered = self.request(port, 'patient', 'monitoring_location', location=captured)
                        self.assertEqual((status, recovered['incidentId'], recovered['assignedHospital']), (200, incident, hospital))
                    status, acknowledged = self.request(port, hospital, 'acknowledge')
                    self.assertEqual((status, acknowledged['incidentId']), (200, incident))

    def test_expired_monitoring_session_cannot_route_a_late_location(self):
        self.clock = FixedClock(self.clock.now())
        self.prepare_location_run(locked_monitoring=True)
        with self.server() as port:
            captured = {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15}
            self.assertEqual(self.request(port, 'patient', 'monitoring_ready', location=captured)[0], 200)
            workflow = HospitalDemoWorkflow(self.storage, self.run, clock=self.clock.now)
            workflow.trigger_monitoring_fall()
            self.clock.advance(timedelta(minutes=3))
            self.assertEqual(self.request(port, 'patient', 'monitoring_location', location=captured)[0], 409)
            snapshot = self.request(port, 'patient')[1]
            self.assertTrue(snapshot['monitoringSessionExpired'])
            self.assertEqual(snapshot['monitoringLocationStatus'], 'unavailable')
            self.assertIsNone(snapshot['assignedHospital'])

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
