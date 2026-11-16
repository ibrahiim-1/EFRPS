"""Synthetic watchdog probe used inside the ONE BLE policy/model rehearsal."""
import asyncio
from datetime import datetime
import hashlib
from threading import Event
import time
from unittest.mock import patch

from ai.runtime.ble_imu_reader import DATA, PACKET, STATE, STATUS
from ai.runtime.ble_model_reader import BLEModelReader
from ai.runtime.mounted_imu_stream import load_mount
from ai.verification.verify_ble_imu_stream import FakeClient, CODE
from ai.verification import verify_ble_patient_worker as fixture


class WatchdogGatt(FakeClient):
    def __init__(self, *, fast=False):
        super().__init__('fake', disconnected_callback=lambda _: None)
        self.fast, self.resume = fast, Event()
        self.last_ping = time.monotonic()
        self.pings, self.timeouts = [], 0
        self.packet_hash = hashlib.sha256()

    def client(self, _device, *, disconnected_callback, **_kwargs):
        self.callback = disconnected_callback
        return self

    async def write_gatt_char(self, uuid, data, *, response):
        await super().write_gatt_char(uuid, data, response=response)
        if data[0] in (2, 3): self.last_ping = time.monotonic()
        if data[0] == 3: self.pings.append(time.monotonic())

    async def read_gatt_char(self, uuid, **kwargs):
        if uuid == STATE and self.timeouts:
            return STATUS.pack(5, 6, self.count, self.session)
        return await super().read_gatt_char(uuid, **kwargs)

    async def produce(self):
        next_batch = time.monotonic()
        while self.state == 2:
            if self.fast and not self.resume.is_set():
                await asyncio.sleep(.001); continue
            if time.monotonic()-self.last_ping > 3:
                self.timeouts += 1; self.state = 5; return
            if not self.fast and time.monotonic() < next_batch:
                # Windows asyncio timers may fire one clock-resolution early.
                # Check real elapsed time, rather than accidentally accelerating
                # a 10ms sleep to zero while other tasks keep the loop busy.
                await asyncio.sleep(.02); continue
            # Synthetic 200-Hz acquisition clock; actual OS callback rate is not
            # a physical timing claim. Real wall time enforces this watchdog.
            for _ in range(5):
                packet = PACKET.pack(self.count, 1000000+self.count*5000, 0, 8192, 0, 0, 0, 0)
                self.packet_hash.update(packet)
                self.notify(DATA, packet); self.count += 1
            next_batch = time.monotonic() + .02
            await asyncio.sleep(0)


def verify_background_watchdog(test):
    mount = fixture.shared._RecordedFixtureMount(load_mount(fixture.shared.PROFILE))
    for fast in (False, True):
        runner = asyncio.Runner(); runner.get_loop()  # Windows wakeup pair before all-new-socket denial.
        wire = WatchdogGatt(fast=fast)
        reader = BLEModelReader(device='fake', pair_code=CODE, mount=mount, bias=(0,0,0),
            origin=datetime(2026,1,1), client_factory=wire.client,
            runner_factory=lambda:runner, buffer_size=8 if fast else 2048)
        try:
            with patch('socket.socket', fixture.NoNewSocket):
                reader.open()
                if fast:
                    wire.resume.set()
                    test.assertTrue(reader.done.wait(2))
                    with test.assertRaisesRegex(ValueError,'ble_model_host_queue_full'):reader.poll()
                    test.assertLessEqual(reader.queue_high_water,8)
                else:
                    test.assertIsNotNone(reader.poll())
                    time.sleep(3.4)  # Simulate blocked synchronous backend/model on consumer thread.
                    test.assertIsNone(reader.failure)
                    test.assertTrue(reader.thread.is_alive())
                    test.assertEqual(wire.timeouts,0)
                    test.assertGreaterEqual(len(wire.pings),2)
                    test.assertGreater(reader.queue_high_water,100)
                    reader.request_stop()
                    deadline=time.monotonic()+5
                    while not reader.completed and time.monotonic()<deadline:reader.poll()
                    test.assertTrue(reader.completed)
                    test.assertTrue(reader.quality['timing_ok'])
                    test.assertEqual(reader.input.parser.count,wire.count)
                    test.assertEqual(reader.hash.hexdigest(),wire.packet_hash.hexdigest())
                    test.assertEqual(sum(op==4 for op in wire.commands),1)
        finally:
            reader.close();runner.close()
        test.assertFalse(reader.thread.is_alive())
    print('ble_background_watchdog=passed 3.4s_consumer_stall_pings_continue '
          'exact_packets_stop bounded_overflow_refused no_radio')
