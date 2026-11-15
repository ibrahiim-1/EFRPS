"""ONE integrated fake-GATT rehearsal. No Bleak dependency, radio or devices."""
import asyncio
from contextlib import redirect_stdout
import io
import json
import math
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from ai.runtime.ble_imu_reader import BLEFirmwareError, BLEPreviewReader, CONTROL, DATA, INFO, STATE, METADATA, PACKET, STATUS
from ai.runtime.mounted_imu_stream import Mount
from ai.verification import stream_mpu6500_ble as cli

CODE = '1' * 32  # Synthetic fixture, never a device credential.
MOUNT = Mount('test_mount', ((0, 1), (1, -1), (2, -1)))
BIAS = (math.radians(.5), math.radians(1.5), math.radians(1))


class FakeClient:
    mode = 'clean'
    packet_fixture = None
    def __init__(self, device, *, disconnected_callback, **kwargs):
        self.callback = disconnected_callback
        self.session, self.state, self.authorized = bytes(16), 0, False
        self.notify, self.task = None, None
        self.count, self.commands = 0, []
    async def connect(self): pass
    async def disconnect(self):
        if self.task:
            self.task.cancel()
            try: await self.task
            except asyncio.CancelledError: pass
        self.callback(self)
    async def start_notify(self, uuid, callback):
        assert uuid == DATA; self.notify = callback
    async def stop_notify(self, uuid):
        assert uuid == DATA; self.notify = None
    async def read_gatt_char(self, uuid, **kwargs):
        assert kwargs.get('use_cached') is False
        if uuid == INFO: return METADATA
        assert uuid == STATE
        count = self.count + (1 if self.mode == 'count' else 0)
        session = bytes(16) if self.mode == 'stale' else self.session
        error = (5 if self.mode == 'notify_failure' else 8) if self.state == 5 else 0
        return STATUS.pack(self.state, error, count, session)
    async def write_gatt_char(self, uuid, data, *, response):
        assert uuid == CONTROL and response is True and len(data) == 17
        op, payload = data[0], bytes(data[1:]); self.commands.append(op)
        if op == 1:
            self.authorized = payload == bytes.fromhex(CODE) and self.mode != 'auth'
        elif op == 2:
            self.session = payload
            if not self.authorized: self.state = 5; return
            self.state = 2; self.task = asyncio.create_task(self.produce())
        elif op == 3: assert payload == self.session
        elif op == 4:
            assert payload == self.session
            self.state = 4
    async def produce(self):
        for i in range(1001):
            if self.state != 2: return
            while self.notify.__self__.queue.qsize() >= 32:
                await asyncio.sleep(0.001)  # Accelerated synthetic time, bounded callback bursts.
            # Cross a REAL u32 timestamp wrap; each simulated acquisition 5000 us.
            timestamp = ((1 << 32) - 1000000 + i * 5000) & 0xffffffff
            if self.mode == 'gap' and i >= 400: timestamp = (timestamp + 5000) & 0xffffffff
            seq = i + (1 if self.mode == 'sequence' and i >= 400 else 0)
            packet = PACKET.pack(seq, timestamp, -8192, 0, 8192, -33, 98, 65)
            if self.packet_fixture is not None: packet = self.packet_fixture[i * 20:(i + 1) * 20]
            if self.mode == 'packet' and i == 400: packet = packet[:-1]
            self.notify(DATA, packet); self.count += 1
            if self.mode == 'notify_failure' and i == 214:
                self.count += 1  # One additional acquisition refused by notify.
                self.state = 5; return
            if self.mode == 'disconnect' and i == 400:
                self.callback(self); return
            if i % 4 == 3: await asyncio.sleep(0.001)


def factory(mode):
    return type('ModeClient', (FakeClient,), {'mode': mode})


class BLEIntegrated(unittest.IsolatedAsyncioTestCase):
    async def test_integrated_fake_ble(self):
        await asyncio.wait_for(self.rehearse(), 40)

    async def rehearse(self):
        from ai.verification.ble_send_fixture import run_fixture
        stats, recovered_packets = run_fixture()
        print('ble_send_policy=' + str(stats))
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
            MOUNT.require_model_ready()
        for mode in ('clean', 'gap', 'auth', 'stale', 'sequence', 'packet', 'disconnect', 'count', 'notify_failure', 'resource_recovery'):
            client = factory(mode)
            if mode == 'resource_recovery': client.packet_fixture = recovered_packets
            reader = BLEPreviewReader(device='fake', pair_code=CODE, mount=MOUNT, bias=BIAS, client_factory=client)
            try:
                if mode in ('auth', 'stale'):
                    with self.assertRaises(ValueError): await reader.open()
                    self.assertEqual(reader.state, 'failed')
                    continue
                await reader.open()
                reader.last_ping -= 1.1
                if mode == 'notify_failure':
                    reader.last_status -= 1
                    with self.assertRaises(BLEFirmwareError) as refused:
                        while True: await reader.poll()
                    self.assertEqual(refused.exception.details['firmware_code'], 5)
                    self.assertEqual(refused.exception.details['firmware_samples'], 216)
                    self.assertEqual(reader.preview.count, 215)
                    self.assertEqual(reader.state, 'failed')
                    continue
                if mode in ('sequence', 'packet', 'disconnect'):
                    with self.assertRaises(ValueError):
                        while True: await reader.poll()
                    self.assertEqual(reader.state, 'failed')
                    continue
                while reader.preview.count < 1001: await reader.poll()
                self.assertEqual(reader.preview.last_us - reader.preview.first_us, 5000000 + (5000 if mode == 'gap' else 0))
                self.assertAlmostEqual(float(reader.last_line.split(',')[2]), -1)
                self.assertAlmostEqual(float(reader.last_line.split(',')[5]), -33 / 65.5 * math.pi / 180)
                await reader.request_stop()
                if mode == 'count':
                    reader.stop_at -= 3.1
                    with self.assertRaisesRegex(ValueError, 'ble_stop_count_or_timeout'): await reader.poll()
                else:
                    while reader.state != 'completed': await reader.poll()
                    self.assertEqual(reader.quality['status'], 'quality_refused' if mode == 'gap' else 'preview_completed')
                    self.assertFalse(reader.quality['model_ready'])
                    self.assertIn(3, reader.client.commands)
                    self.assertEqual(reader.quality['abnormal_intervals'], 1 if mode == 'gap' else 0)
            finally:
                await reader.close()
                with self.assertRaisesRegex(ValueError, 'cannot_reopen'): await reader.open()
        # Slow host is bounded, never silently drops queued samples.
        overflow = BLEPreviewReader(device='fake', pair_code=CODE, mount=MOUNT, bias=BIAS, client_factory=FakeClient)
        overflow.state = 'opening'
        for _ in range(513): overflow._notify(DATA, bytes(20))
        self.assertEqual(overflow.queue.qsize(), 512)
        self.assertEqual(overflow.problem, 'ble_host_queue_full')
        with self.assertRaisesRegex(ValueError, 'host_queue_full'):
            overflow.state = 'streaming'; await overflow.poll()
        secret = 'DO_NOT_PRINT_PRIVATE_FIXTURE'
        self.assertNotIn(secret, json.dumps(cli.safe_failure(ValueError(secret), 'ble_connect')))
        # Actual file capture orchestration: clean promotion vs partial on disconnect.
        with TemporaryDirectory() as tmp:
            for mode in ('clean', 'disconnect', 'notify_failure'):
                directory = Path(tmp) / mode
                args = SimpleNamespace(output_directory=directory, seconds=20)
                real = BLEPreviewReader
                def make_reader(**kwargs):
                    return real(**kwargs, client_factory=factory(mode))
                # Request STOP when the fake producer's full five-second data is consumed.
                original_poll = real.poll
                async def poll(instance):
                    if instance.preview.count == 1001: await instance.request_stop()
                    return await original_poll(instance)
                output = io.StringIO()
                with patch.object(cli, 'BLEPreviewReader', side_effect=make_reader), patch.object(real, 'poll', poll), redirect_stdout(output):
                    result = await cli.capture(args, 'fake', SimpleNamespace(values=BIAS), MOUNT, {'mount_status': 'proposed_unverified'}, CODE)
                report = json.loads(next(directory.glob('*.ble.json')).read_text())
                self.assertEqual(result, 0 if mode == 'clean' else 1)
                self.assertFalse(report['model_ready'])
                self.assertNotIn(CODE, json.dumps(report) + output.getvalue())
                self.assertEqual(bool(list(directory.glob('*.partial.csv'))), mode != 'clean')
                if mode == 'notify_failure':
                    self.assertEqual(report['reason'], 'ble_firmware_refused')
                    self.assertEqual(report['firmware_code'], 5)
                    self.assertEqual(report['firmware_samples'], 216)
                    self.assertEqual(report['error_stage'], 'ble_status_check')
        print('ble_integrated=passed synthetic_gatt_200_hz rollover_disconnect_stop_files mount_closed no_radio no_model no_providers')


if __name__ == '__main__': unittest.main()
