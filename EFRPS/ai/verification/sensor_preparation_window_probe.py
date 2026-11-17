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


def verify_preparation_windows(test):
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
        test.assertEqual(base.call('monitoring_ready', runId=run, location=FIX)[0], 200)
        for seconds in (2, 177):  # Cross preparation limit; still inside armed 3 minutes.
            advance(worker, seconds)
            test.assertEqual(base.job()['status'], 'ready', worker.last_error)
            test.assertEqual(base.call('session')[0], 200)
        test.assertEqual(pipeline.process.call_count, 2)
        output = io.StringIO()
        with redirect_stdout(output): advance(worker, 1)  # Exactly 180 s since Start.
        test.assertEqual(base.job()['status'], 'failed')
        test.assertIn('usb_monitoring_expired', output.getvalue())
        test.assertTrue(readers[-1].closed)

        # A new explicit Prepare is required; waiting also has a finite deadline.
        test.assertEqual(base.call('preparation_status')[1]['result']['runId'], run)
        new_run, worker = start()
        test.assertNotEqual(new_run, run)
        output = io.StringIO()
        with redirect_stdout(output): advance(worker, 600)
        test.assertEqual(base.job()['status'], 'failed')
        test.assertIn('usb_preparation_expired', output.getvalue())
        test.assertTrue(readers[-1].closed)
        test.assertEqual(base.call('session')[0], 409)
        # Device-time cap still refuses even if the host clock is behind it.
        bounded_run, worker = start()
        test.assertEqual(base.call('monitoring_ready', runId=bounded_run, location=FIX)[0], 200)
        readers[-1].input.parser.first_us = -780000000  # Synthetic clock-skew injection.
        output = io.StringIO()
        with redirect_stdout(output): advance(worker, 0)
        test.assertEqual(base.job()['status'], 'failed')
        test.assertIn('usb_session_duration_exceeded', output.getvalue())
        test.assertTrue(readers[-1].closed)
        test.assertEqual(pipeline.process.call_count, 2)  # Refused before another model input.
        test.assertEqual(base.storage.list_documents('hospitalDemoRuns'), [])
        test.assertEqual(base.storage.list_documents(f'patients/{fixture.P}/fallEvents'), [])
        forbidden.assert_not_called()
        test.assertEqual(base.fcm.payloads, [])
    finally:
        for worker in workers: worker.close()
        base.doCleanups()
    print('sensor_preparation_window=passed waiting_181s_and_599s '
          'armed_179s_ready_180s_expired waiting_600s_expired device_780s_refused '
          'no_event_or_send synthetic_clock')
