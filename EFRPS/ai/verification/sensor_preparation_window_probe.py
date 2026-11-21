"""Synthetic deadline scenarios inside the ONE BLE/model/shared-flow rehearsal.

This reader/clock exercises worker lifecycle boundaries, not physical timing.
The enclosing rehearsal separately checks strict GATT parsing and the real model.
"""
from contextlib import redirect_stdout
from datetime import timedelta
import io
from types import SimpleNamespace
from unittest.mock import Mock

from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.mounted_imu_stream import load_mount
from ai.verification.ble_patient_session_worker import BLEPatientSessionWorker
from ai.verification import verify_usb_patient_worker as fixture
from ai.verification.verify_authenticated_patient_monitoring import FIX
from ai.verification.verify_patient_session_preparation import SessionPreparationTests


class DeadlineReader:
    transport = None
    queue_high_water = 0
    completed = False

    def __init__(self, clock):
        self.clock, self.started = clock, clock.now()
        self.input = SimpleNamespace(parser=SimpleNamespace(first_us=0, last_us=0))
        self.closed, self.empty_next = False, False

    def open(self): pass

    def poll(self):
        if self.empty_next:
            self.empty_next = False
            return None
        self.empty_next = True
        self.input.parser.last_us = int((self.clock.now() - self.started).total_seconds() * 1000000)
        return self.clock.now().replace(tzinfo=None), (0, -1, 0, 0, 0, 0)

    def close(self): self.closed = True


def verify_continuous_monitoring(test):
    base = SessionPreparationTests()
    base.setUp()
    workers, readers = [], []
    try:
        mount = fixture._RecordedFixtureMount(load_mount(fixture.PROFILE))
        pipeline = SimpleNamespace(process=Mock(), disconnect=Mock())
        forbidden = Mock(side_effect=AssertionError('No provider/model event during deadline probe'))

        def start():
            run = base.call()[1]['result']['runId']
            reader = DeadlineReader(base.clock); readers.append(reader)
            worker = BLEPatientSessionWorker(base.storage, uid=fixture.P, mount=mount,
                clock=base.clock, state_root=base.f.root, reader_factory=lambda _: reader,
                pipeline_factory=lambda _: (EFRPSPatientDecisionEngine(fixture.P), pipeline),
                push_factory=forbidden, email_factory=forbidden)
            workers.append(worker)
            worker.tick()
            test.assertEqual(base.job()['status'], 'ready', worker.last_error)
            return run, worker

        def advance(worker, seconds):
            base.clock.advance(timedelta(seconds=seconds))
            # At most one synthetic frame, then empty, per worker cycle.
            worker.active['reader'].empty_next = False
            worker.tick()

        run, worker = start()
        for seconds in (181, 418):  # Waiting at 181 s and 599 s must remain ready.
            advance(worker, seconds)
            test.assertEqual(base.job()['status'], 'ready', worker.last_error)
            test.assertEqual(base.call('session')[0], 200)
        pipeline.process.assert_not_called()
        test.assertEqual(base.call('monitoring_ready', runId=run, location=FIX, continuousBle=True)[0], 200)
        for seconds in (2, 177, 1, 1, 720):  # Cross 3 min armed, 13 min device, then 15 min armed.
            advance(worker, seconds)
            test.assertEqual(base.job()['status'], 'ready', worker.last_error)
            incident = base.call('session')[1]['result']['incident']
            test.assertTrue(incident['continuousBleAvailable'])
            test.assertFalse(incident['monitoringSessionExpired'])
            test.assertEqual(incident['monitoringStatus'], 'ready')
        test.assertEqual(pipeline.process.call_count, 5)
        test.assertEqual(base.call('monitoring_stop', runId='a' * 32)[0], 409)
        test.assertEqual(base.call('prepare_next_session', runId=run)[0], 409)
        # Simulate a heartbeat winning the first stop commit's version race.
        def concurrent_heartbeat(_ops):
            base.storage.fail_before_commit = None
            worker._heartbeat(base.storage.get(f'patientSessionPreparations/{fixture.P}'))
        base.storage.fail_before_commit = concurrent_heartbeat
        stopped = base.call('monitoring_stop', runId=run)
        test.assertEqual(stopped[0], 200, stopped)
        test.assertEqual(stopped[1]['result']['monitoringStatus'], 'stopped')
        test.assertEqual(base.call('monitoring_stop', runId=run), stopped)
        test.assertEqual(base.call('monitoring_ready', runId=run, location=FIX, continuousBle=True)[0], 409)
        test.assertEqual(base.job()['status'], 'stopped')
        worker.tick(); worker.tick(); worker.shutdown()
        test.assertTrue(readers[-1].closed)
        test.assertIsNone(worker.active)
        test.assertEqual(pipeline.process.call_count, 5)

        # A new explicit Prepare is required; waiting also has a finite deadline.
        test.assertEqual(base.call('preparation_status')[1]['result']['runId'], run)
        new_run, worker = start()
        test.assertNotEqual(new_run, run)
        test.assertEqual(base.call('monitoring_stop', runId=run)[0], 409)
        output = io.StringIO()
        with redirect_stdout(output): advance(worker, 600)
        test.assertEqual(base.job()['status'], 'failed')
        test.assertIn('usb_preparation_expired', output.getvalue())
        test.assertTrue(readers[-1].closed)
        test.assertEqual(base.call('session')[0], 409)

        legacy_run, worker = start()
        test.assertEqual(base.call('monitoring_ready', runId=legacy_run, location=FIX)[0], 200)
        with redirect_stdout(output): advance(worker, 180)
        test.assertIn('usb_monitoring_expired', output.getvalue())
        test.assertTrue(readers[-1].closed)
        test.assertEqual(base.job()['status'], 'failed')
        test.assertEqual(base.storage.list_documents('hospitalDemoRuns'), [])
        test.assertEqual(base.storage.list_documents(f'patients/{fixture.P}/fallEvents'), [])
        forbidden.assert_not_called()
        test.assertEqual(base.fcm.payloads, [])
    finally:
        for worker in workers: worker.close()
        base.doCleanups()
    print('ble_continuous_monitoring=passed waiting_600s_expired legacy_180s_expired armed_over_15_minutes '
          'stop_idempotent_stale_run_refused reader_closed inference_stopped no_event_or_send synthetic_clock')
