"""Single-use BLE GATT chip-frame PREVIEW; no model/publication/reconnect."""
import asyncio
import math
import re
import struct
import time
import uuid

from .mounted_imu_stream import StreamPreview

SERVICE = 'b25b1000-079e-48b2-927f-8a0e12735c01'
INFO = 'b25b1001-079e-48b2-927f-8a0e12735c01'
CONTROL = 'b25b1002-079e-48b2-927f-8a0e12735c01'
DATA = 'b25b1003-079e-48b2-927f-8a0e12735c01'
STATE = 'b25b1004-079e-48b2-927f-8a0e12735c01'
METADATA = b'EFRPS_BLE_V1 who=0x70 chip raw_i16 acc_lsb_g=8192 gyro_lsb_dps=65.5 rate=200 range_g=4 range_dps=500 packet=20 le t_us=u32'
PACKET = struct.Struct('<II6h')
STATUS = struct.Struct('<BBI16s')


class BLEFirmwareError(ValueError):
    def __init__(self, state, code, count):
        self.details = {'reason': 'ble_firmware_refused', 'firmware_state': state,
                        'firmware_code': code, 'firmware_samples': count}
        super().__init__('ble_firmware_refused')


class BLEPreviewReader:
    def __init__(self, *, device, pair_code, mount, bias, client_factory=None, monotonic=time.monotonic):
        if not re.fullmatch(r'[0-9a-f]{32}', pair_code):
            raise ValueError('invalid_ble_pair_code')
        self.device, self.factory, self.now = device, client_factory, monotonic
        self.session = uuid.uuid4().hex
        self.token = bytes.fromhex(pair_code)
        self.preview = StreamPreview(self.session, mount, bias)
        self.queue = asyncio.Queue(maxsize=512)
        self.client = None
        self.state, self.used, self.problem = 'new', False, None
        self.last_data = self.last_ping = 0
        self.last_status = 0
        self.last_raw = None
        self.epoch = 0
        self.stop_at = None
        self.stage = 'not_open'
        self.quality = self.last_line = None
        self.last_packet = None

    def _notify(self, _characteristic, data):
        if self.state not in ('opening', 'streaming', 'stopping'):
            return
        if len(data) != PACKET.size:
            self.problem = 'ble_wrong_packet_size'
        else:
            try:
                self.queue.put_nowait(bytes(data))
            except asyncio.QueueFull:
                self.problem = 'ble_host_queue_full'

    def _disconnected(self, _client):
        if self.state not in ('completed', 'closed'):
            self.problem = 'ble_disconnected_no_automatic_reconnect'

    async def _write(self, op, value=None):
        await asyncio.wait_for(self.client.write_gatt_char(
            CONTROL, bytes([op]) + (bytes.fromhex(self.session) if value is None else value), response=True), 3)

    async def _status(self, allow_idle=False):
        raw = await asyncio.wait_for(self.client.read_gatt_char(STATE, use_cached=False), 3)
        if len(raw) != STATUS.size:
            raise ValueError('ble_bad_status_length')
        state, error, count, session = STATUS.unpack(raw)
        if allow_idle and state == 0 and not error and session == bytes(16):
            return state, count
        if session.hex() != self.session:
            raise ValueError('ble_firmware_refused_or_stale_session')
        if error or state == 5:
            raise BLEFirmwareError(state, error, count)
        return state, count

    async def open(self):
        if self.used:
            raise ValueError('ble_reader_cannot_reopen')
        self.used, self.state = True, 'opening'
        try:
            if self.factory is None:
                from bleak import BleakClient
                self.factory = BleakClient
            self.stage = 'ble_connect'
            self.client = self.factory(self.device, disconnected_callback=self._disconnected, timeout=10)
            await asyncio.wait_for(self.client.connect(), 15)
            self.stage = 'ble_metadata'
            if bytes(await asyncio.wait_for(self.client.read_gatt_char(INFO, use_cached=False), 3)) != METADATA:
                raise ValueError('ble_wrong_firmware_metadata')
            self.stage = 'ble_subscribe'
            await asyncio.wait_for(self.client.start_notify(DATA, self._notify), 3)
            self.stage = 'ble_auth_start'
            await self._write(1, self.token)
            self.token = None
            await self._write(2)
            deadline = self.now() + 5
            while True:
                state, _ = await self._status(allow_idle=True)
                if self.problem:
                    raise ValueError(self.problem)
                if state == 2:
                    break
                if state not in (0, 1) or self.now() >= deadline:
                    raise ValueError('ble_start_not_ready')
                await asyncio.sleep(0.02)
            self.state = 'streaming'
            self.last_data = self.last_ping = self.last_status = self.now()
        except BaseException:
            self.state = 'failed'
            self.token = None
            await self.close()
            raise

    def decode(self, packet):
        seq, raw_us, *raw = PACKET.unpack(packet)
        self.last_packet = bytes(packet)
        if self.last_raw is not None:
            delta = (raw_us - self.last_raw) & 0xffffffff
            if not 0 < delta <= 50000:
                raise ValueError('ble_clock_reset_duplicate_or_large_gap')
            if raw_us < self.last_raw:
                self.epoch += 1 << 32  # Actual u32 clock rollover, not synthetic sampling time.
        self.last_raw = raw_us
        values = [v / 8192 for v in raw[:3]] + [v / 65.5 * math.pi / 180 for v in raw[3:]]
        self.last_line = ','.join(map(str, (seq, self.epoch + raw_us, *values)))
        return self.preview.accept(self.last_line)

    async def poll(self):
        if self.state not in ('streaming', 'stopping'):
            raise ValueError('ble_reader_not_active')
        try:
            return await self._poll()
        except BaseException:
            await self.close()
            raise

    async def _poll(self):
        if self.problem:
            raise ValueError(self.problem)
        now = self.now()
        if self.state == 'streaming' and now - self.last_ping >= 1:
            self.stage = 'ble_heartbeat'
            await self._write(3)
            self.last_ping = now
        self.stage = 'ble_sample_read'
        try:
            packet = self.queue.get_nowait()
        except asyncio.QueueEmpty:
            try:
                packet = await asyncio.wait_for(self.queue.get(), 0.02)
            except asyncio.TimeoutError:
                packet = None
        if packet is not None:
            self.last_data = self.now()
            return self.decode(packet)
        if self.problem:
            raise ValueError(self.problem)
        if self.state == 'stopping':
            self.stage = 'ble_stop_check'
            state, count = await self._status()
            if state == 4 and self.preview.count == count:
                # Drain any already scheduled callbacks before final count check.
                await asyncio.sleep(0.05)
                if not self.queue.empty():
                    return None
                await asyncio.wait_for(self.client.stop_notify(DATA), 3)
                state, count = await self._status()
                if self.problem or state != 4 or self.preview.count != count or not self.queue.empty():
                    raise ValueError('ble_unverified_stop_or_trailing_data')
                self.last_line = f'#STOPPED session={self.session} samples={count}'
                self.quality = self.preview.finish(self.last_line)
                self.state = 'completed'
            elif self.now() - self.stop_at >= 3:
                raise ValueError('ble_stop_count_or_timeout')
        else:
            # A connected board may have refused acquisition/notify without
            # disconnecting. Query its session-bound status before calling it idle.
            if self.now() - self.last_status >= 0.5:
                self.stage = 'ble_status_check'
                state, _ = await self._status()
                self.last_status = self.now()
                if state != 2:
                    raise ValueError('ble_unexpected_firmware_state')
            if self.now() - self.last_data >= 3:
                raise ValueError('ble_idle_timeout_no_automatic_reconnect')
        return None

    async def request_stop(self):
        if self.state == 'streaming':
            self.stage = 'ble_stop_write'
            await self._write(4)
            self.state, self.stop_at = 'stopping', self.now()

    async def close(self):
        self.token = None
        completed = self.state == 'completed'
        self.state = 'closed'
        if self.client is not None:
            try:
                await asyncio.wait_for(self.client.disconnect(), 3)
            except Exception:
                pass
        self.state = 'completed' if completed else 'failed'
