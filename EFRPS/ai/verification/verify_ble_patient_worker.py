"""ONE integrated fake BLE -> real frozen model -> session/fake senders/hospital test."""
import asyncio
from contextlib import redirect_stdout
from datetime import timedelta
from datetime import datetime
import hashlib
from io import StringIO
import math
import socket
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from ai.runtime.ble_imu_reader import CONTROL, DATA, INFO, STATE, METADATA, PACKET, STATUS
from ai.runtime.ble_model_reader import BLEModelInput, BLEModelReader
from ai.runtime.mounted_imu_stream import load_mount
from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.patient_sensor_risk import read_patient_sensor_risk
from ai.runtime.records.usb_monitoring_session import BLE_SOURCE, sensor_path, usb_path
from ai.verification.ble_patient_session_worker import BLEPatientSessionWorker, main
from ai.verification import verify_usb_patient_worker as shared

CODE = '1' * 32  # Synthetic fixture, not the physical board's code.
REAL_SOCKET = socket.socket


class SocketType(type):
    def __instancecheck__(self, value):
        return isinstance(value, REAL_SOCKET)


class NoNewSocket(metaclass=SocketType):
    def __new__(cls, *_args, **_kwargs):
        raise AssertionError('No network socket creation in fake BLE worker')


class RecordedGatt:
    """Synthetic chip register notifications inverse-mapped from existing SisFall."""
    def __init__(self, source, mount, clock):
        self.source, self.mount, self.clock = source, mount, clock
        self.closed = self.unplugged = False
        self.commands, self.state, self.seq = [], 0, 0
        self.session, self.authorized, self.task = bytes(16), False, None
        self.packet_hash = hashlib.sha256()
    def client(self, _device, *, disconnected_callback, **_kwargs):
        self.callback = disconnected_callback
        return self
    async def connect(self): pass
    async def disconnect(self):
        if self.task:
            self.task.cancel()
            try: await self.task
            except asyncio.CancelledError: pass
        self.closed = True; self.callback(self)
    async def start_notify(self, uuid, callback):
        assert uuid == DATA; self.notify = callback
    async def stop_notify(self, uuid):
        assert uuid == DATA; self.notify = None
    async def read_gatt_char(self, uuid, **_kwargs):
        if uuid == INFO: return METADATA
        assert uuid == STATE
        return STATUS.pack(self.state, 0, self.seq, self.session)
    async def write_gatt_char(self, uuid, packet, *, response):
        assert uuid == CONTROL and response and len(packet) == 17
        op, value = packet[0], packet[1:]
        if op == 1: self.authorized = value == bytes.fromhex(CODE)
        elif op == 2:
            assert self.authorized
            self.session, self.seq, self.state = value, 0, 2
            self.commands.append('START ' + value.hex())
            self.task = asyncio.create_task(self.produce())
        elif op in (3, 4):
            assert value == self.session
            self.commands.append(('PING ' if op == 3 else 'STOP ') + value.hex())
            if op == 4: self.state = 4
        else: raise AssertionError('Unexpected fake BLE command')
    async def produce(self):
        while self.state == 2:
            if self.unplugged:
                self.callback(self); return
            if (self.seq > len(self.source.samples) or self.notify.__self__.queue.qsize() >= 16
                    or hasattr(self, 'consumer_count') and self.seq > self.consumer_count() + 16):
                await asyncio.sleep(.001); continue  # Keep accelerated fixture time tied to consumption.
            body = (0, -1, 0, 0, 0, 0) if self.seq == 0 else self.source.samples[self.seq - 1]
            chip = [0.] * 6
            for i, (axis, sign) in enumerate(self.mount.axes):
                chip[axis] = sign * body[i]
                chip[axis + 3] = sign * body[i + 3] + shared.BIAS[axis]
            raw = [round(v * 8192) for v in chip[:3]] + [round(v * 180 / math.pi * 65.5) for v in chip[3:]]
            # No clipping or fitting; struct refuses values outside declared i16 range.
            packet = PACKET.pack(self.seq, 1000000 + self.seq * 5000, *raw)
            self.packet_hash.update(packet)
            self.notify(DATA, packet)
            self.seq += 1; self.clock.advance(timedelta(microseconds=5000))
            await asyncio.sleep(0)


class BLEWorkerRehearsal(shared.USBWorkerRehearsal):
    worker_class = BLEPatientSessionWorker
    source_kind = BLE_SOURCE
    run_path = staticmethod(lambda run: sensor_path(BLE_SOURCE, run))
    evidence_collection = 'patientBLEInputEvidence'
    transport_kind = 'simulated_ble_recorded_sisfall'
    configuration_source = BLE_SOURCE
    wire_label = 'fake_gatt_i16_recorded_sisfall_not_physical_fall'

    def configure_fixture(self, base):
        # Keep the all-new-sockets denial, but preserve isinstance(socket, type)
        # for Windows Proactor's ALREADY initialized internal wakeup sockets.
        base.f.no_network.stop()
        guard = patch.object(socket, 'socket', NoNewSocket)
        guard.start(); self.addCleanup(guard.stop)

    def make_reader(self, source, mount, clock):
        wire = RecordedGatt(source, mount, clock)
        reader = BLEModelReader(device='fake_device', pair_code=self.reader_pair_code(), mount=mount, bias=shared.BIAS,
            origin=lambda: clock.now().replace(tzinfo=None), client_factory=wire.client,
            monotonic=lambda: clock.now().timestamp(),
            configuration={'fixture': 'synthetic_fixed_bias_recorded_chip_i16'},
            runner_factory=lambda: self.runners.pop(0))
        reader.transport_kind = self.transport_kind
        wire.consumer_count = lambda: 0 if reader.input is None else reader.input.parser.count
        return reader, wire

    def reader_pair_code(self):
        return CODE

    def test_one_integrated_worker_rehearsal(self):
        mount = load_mount(shared.PROFILE)
        denied = Mock(side_effect=AssertionError('Gate must precede SDK/model/provider/backend'))
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
            BLEModelReader(device='fake', pair_code=CODE, mount=mount, bias=shared.BIAS,
                           origin=None, client_factory=denied, device_factory=denied)
        with patch('ai.verification.ble_patient_session_worker.preflight', return_value=(None, mount, {})), patch(
                'ai.verification.ble_patient_session_worker.select_pair_code', denied):
            with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
                main(['--fake-delivery', '--patient-uid', shared.P, '--address', '00:11:22:33:44:55',
                      '--calibration', 'synthetic.json', '--check-setup'])
        denied.assert_not_called()
        # Reject a timing gap BEFORE preprocessing, and refuse reuse after it.
        fixture_mount = shared._RecordedFixtureMount(mount)
        strict = BLEModelInput(session='a' * 32, mount=fixture_mount, bias=(0, 0, 0), origin=datetime(2026, 1, 1))
        strict.feed('0,1000000,0,0,1,0,0,0')
        with self.assertRaisesRegex(ValueError, 'ble_model_timing_gap') as failure:
            strict.feed('1,1010000,0,0,1,0,0,0')
        self.assertEqual(failure.exception.details['sample_interval_ms'], 10)
        self.assertFalse(failure.exception.details['acceleration_near_range'])
        with self.assertRaisesRegex(ValueError, 'cannot_resume'):
            strict.feed('2,1015000,0,0,1,0,0,0')
        with self.assertRaisesRegex(ValueError, 'ble_model_sensor_near_range') as failure:
            strict_near = BLEModelInput(session='a' * 32, mount=fixture_mount,
                                       bias=(0, 0, 0), origin=datetime(2026, 1, 1))
            strict_near.feed('0,1000000,3.95,0,0,0,0,0')
        self.assertTrue(failure.exception.details['acceleration_near_range'])
        bad_stop = BLEModelInput(session='a' * 32, mount=fixture_mount, bias=(0, 0, 0), origin=datetime(2026, 1, 1))
        with self.assertRaises(ValueError): bad_stop.finish('#STOPPED wrong')
        self.assertEqual(bad_stop.state, 'refused')
        self.assertEqual(shared.USBPatientSessionWorker.source, 'usb_sensor')
        self.assertEqual(shared.USBPatientSessionWorker.run_path('a' * 32), usb_path('a' * 32))
        # Preinitialize Windows asyncio wakeup pairs before the inherited fixture
        # denies ALL socket creation. Actual reader/GATT/model/backend work stays
        # under that denial; no relaxing the fake harness's network guard.
        self.runners = [asyncio.Runner() for _ in range(3)]
        self.loop_errors = []
        for runner in self.runners:
            runner.get_loop()
            runner.get_loop().set_exception_handler(lambda _loop, context: self.loop_errors.append(context))
            self.addCleanup(runner.close)
        super().test_one_integrated_worker_rehearsal()
        self.assertEqual(self.loop_errors, [])
        self.assertEqual(self.captured_proof['eventSource'], BLE_SOURCE)
        self.assertEqual(self.captured_proof['packetsSha256'], self.completed_wire.packet_hash.hexdigest())
        self.assertEqual(self.captured_proof['configuration']['hashEncoding'], 'ble_v1_little_endian_20_byte_packets')


class BLEBenchImpactRehearsal(unittest.TestCase):
    def test_quarantine_through_confirmation_and_fake_delivery(self):
        runner = asyncio.Runner()
        runner.get_loop()  # Initialize Windows' internal wakeup sockets before network denial.
        self.addCleanup(runner.close)
        base = shared.fixture.SessionPreparationTests()
        base.setUp()
        self.addCleanup(base.doCleanups)
        base.f.no_network.stop()
        with patch.object(socket, 'socket', NoNewSocket):
            self.exercise_impact(base, runner)

    def exercise_impact(self, base, runner):
        storage, clock = base.storage, base.clock
        mount = shared._RecordedFixtureMount(load_mount(shared.PROFILE))
        source = SimpleNamespace(samples=[])
        wire = RecordedGatt(source, mount, clock)
        reader = BLEModelReader(device='fake_device', pair_code=CODE, mount=mount, bias=shared.BIAS,
            origin=lambda: clock.now().replace(tzinfo=None), client_factory=wire.client,
            monotonic=lambda: clock.now().timestamp(), runner_factory=lambda: runner,
            quarantine_near_range=True)
        wire.consumer_count = lambda: 0 if reader.input is None else reader.input.parser.count

        engine = shared.EFRPSPatientDecisionEngine(shared.P)
        pipeline = shared.StreamingPatientPipeline(shared.PreparedWindowPipeline(shared.ModelOutputBridge(engine)))
        pipeline.process = Mock()  # The bench rule must work with zero positive model windows.
        resets = Mock(wraps=pipeline.disconnect)
        pipeline.disconnect = resets
        messages = []
        worker = BLEPatientSessionWorker(storage, uid=shared.P, mount=mount, clock=clock,
            state_root=base.f.root, reader_factory=lambda _run: reader,
            pipeline_factory=lambda _uid: (engine, pipeline),
            push_factory=lambda: (base.fcm, base.fcm.post),
            email_factory=lambda: lambda address, incident: messages.append((address, incident)))
        self.addCleanup(worker.close)
        with self.subTest(stage='fresh and armed'):
            run = base.call()[1]['result']['runId']
            for _ in range(60):
                worker.tick()
                if base.job()['status'] != 'preparing':
                    break
            self.assertEqual(base.job()['status'], 'ready')
            self.assertEqual(base.call('monitoring_ready', runId=run, continuousBle=True,
                                       location=shared.fixture.fixture.FIX)[0], 200)
        path = sensor_path(BLE_SOURCE, run)
        still = (0, -1, 0, 0, 0, 0)
        side = (0, 0, 1, 0, 0, 0)
        impact = (3.95, 0, 0, 0, 0, 0)
        spin = (0, -1, 0, math.radians(495), 0, 0)

        def pump_until(predicate):
            for _ in range(100):
                worker.tick()
                self.assertEqual(base.job()['status'], 'ready', worker.last_error)
                if predicate():
                    return
            self.fail('worker did not reach expected state')

        def feed(samples):
            source.samples.extend(samples)
            pump_until(lambda: reader.input.parser.count == len(source.samples) + 1)

        def prompt():
            return storage.get(path).data.get('fallConfirmation')

        log = StringIO()
        with redirect_stdout(log):
            feed([still] * 45 + [spin] + [side] * 250)
            self.assertIsNone(prompt())  # Gyroscope saturation alone.
            feed([still] * 45 + [impact] + [still] * 250)
            self.assertIsNone(prompt())  # Acceleration pulse without a changed pose.
            feed([impact] * 2 + [side] * 45)
            self.assertIsNotNone(prompt())
            first_id = prompt()['id']
            visible = base.call('view', runId=run)[1]['result']['fallConfirmation']
            self.assertGreater(visible['remainingMs'], 0)
            self.assertLessEqual(visible['remainingMs'], 20000)
            self.assertIsNone(storage.get(f'hospitalDemoRuns/{run}'))
            self.assertEqual(base.call('respond_to_fall', runId=run, confirmationId=first_id,
                                       decision='IM_OK')[0], 200)
            worker.tick()
            self.assertIsNone(prompt())
            self.assertIsNone(storage.get(f'hospitalDemoRuns/{run}'))
            feed([side] * 45 + [impact] + [still] * 45)
            self.assertIsNotNone(prompt())
        self.assertTrue(pipeline.process.called)
        for call in pipeline.process.call_args_list:
            self.assertAlmostEqual(math.hypot(*call.args[1][:3]), 1)
            self.assertLess(math.hypot(*call.args[1][3:]), 0.001)
        self.assertEqual(resets.call_count, 5)  # Four dirty episodes and one dismissal.
        self.assertEqual(log.getvalue().count('"reason": "ble_model_sensor_near_range"'), 4)
        self.assertEqual(log.getvalue().count('bench_impact_corroborated'), 2)
        self.assertNotEqual(first_id, prompt()['id'])
        self.assertEqual(messages, [])
        self.assertEqual(base.fcm.payloads, [])

        upsert_android_device_registration(storage, project_id='efrps-development-35b58', owner_uid=shared.C,
            installation_id='impact-test-install', registration_token='synthetic-impact-test-token',
            android_app_id='com.example.efrps_mobile', now=clock.now())
        base.f.put(f'users/{shared.P}/familyEmailContacts/primary',
                   {'patientId': shared.P, 'email': 'family@example.invalid', 'enabled': True})
        self.assertEqual(base.call('respond_to_fall', runId=run, confirmationId=prompt()['id'],
                                   decision='CALL_FOR_HELP')[0], 200)
        pump_until(lambda: storage.get(path).data['state'] == 'released')
        self.assertTrue(wire.closed)
        proof = storage.get(f'patientBLEInputEvidence/{run}').data
        self.assertEqual(proof['detectionMethod'], 'bench_impact_rule')
        self.assertIsNone(proof['model'])
        self.assertEqual(proof['quality']['status'], 'completed_with_quarantined_samples')
        self.assertEqual(proof['quality']['near_range_samples'], 5)
        self.assertEqual(proof['packetsSha256'], wire.packet_hash.hexdigest())
        incident = proof['fallDocumentId']
        fall = storage.get(f'patients/{shared.P}/fallEvents/{incident}').data
        self.assertIsNone(fall['peakFallProbability'])
        self.assertIsNone(fall['positiveWindowCount'])
        self.assertEqual(read_patient_sensor_risk(storage, shared.P, now=clock.now())['verifiedFalls'], 0)
        self.assertEqual(base.call('monitoring_location_foreground', runId=run,
                                   location=shared.fixture.fixture.FIX)[0], 200)
        worker.tick()
        worker.tick()
        self.assertEqual(messages, [('family@example.invalid', incident)])
        self.assertEqual([item['fallDocumentId'] for item in base.fcm.payloads], [incident])


if __name__ == '__main__': unittest.main()
