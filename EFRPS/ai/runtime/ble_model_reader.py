"""Mount-gated BLE -> canonical model frames; preview values are never forwarded."""
import asyncio
from datetime import datetime, timedelta
import hashlib

from .ble_imu_reader import BLEPreviewReader
from .mounted_imu_stream import StreamPreview


class BLEModelInput:
    def __init__(self, *, session, mount, bias, origin):
        mount.require_model_ready()
        if hasattr(mount, 'require_ble_input'): mount.require_ble_input(bias)
        if not isinstance(origin, datetime) or origin.tzinfo is not None:
            raise ValueError('explicit_naive_acquisition_origin_required')
        self.parser, self.origin = StreamPreview(session, mount, bias), origin
        self.state = 'active'

    def feed(self, raw_chip_line):
        if self.state != 'active': raise ValueError('ble_model_session_cannot_resume')
        try:
            sample = self.parser.accept(raw_chip_line)
            if self.parser.abnormal or self.parser.near_range:
                raise ValueError('ble_model_timing_or_range_refused')
            return self.origin + timedelta(microseconds=sample.t_us - self.parser.first_us), sample.values
        except (ValueError, OverflowError):
            self.state = 'refused'; raise

    def finish(self, marker):
        if self.state != 'active': raise ValueError('ble_model_session_cannot_resume')
        try:
            result = self.parser.finish(marker)
            if result['status'] != 'preview_completed':
                raise ValueError('ble_model_completion_quality_refused')
        except ValueError:
            self.state = 'refused'; raise
        self.state = 'complete'
        return result

    def disconnect(self):
        self.state = 'disconnected'


class BLEModelReader:
    """Synchronous worker facade over one persistent asyncio loop/GATT session.

    Polling drives BLE events. Pipeline is warmed before open; the worker must
    continue short ticks. Queue/timing/heartbeat guards refuse stalls, never resume.
    """
    transport_kind = 'ble_gatt'

    def __init__(self, *, device, pair_code, mount, bias, origin, client_factory=None,
                 configuration=None, monotonic=None, device_factory=None, runner_factory=asyncio.Runner):
        mount.require_model_ready()  # Before loop creation, SDK import or device I/O.
        if hasattr(mount, 'require_ble_input'): mount.require_ble_input(bias)
        self.mount, self.bias, self.origin = mount, bias, origin
        self.device_factory = device_factory
        self.runner_factory = runner_factory
        options = {} if monotonic is None else {'monotonic': monotonic}
        self.transport = BLEPreviewReader(device=device, pair_code=pair_code, mount=mount, bias=bias,
                                          client_factory=client_factory, **options)
        self.session = self.transport.session
        self.configuration = {**dict(configuration or {}), 'source': 'ble_sensor',
                              'hashEncoding': 'ble_v1_little_endian_20_byte_packets',
                              'clock': 'device_acquisition_u32_unwrapped'}
        self.loop = self.input = None
        self.used = self.completed = self.closed = False
        self.quality = None
        self.hash = hashlib.sha256()

    def open(self):
        self.mount.require_model_ready()
        if self.used: raise ValueError('ble_model_reader_cannot_reopen')
        self.used = True
        self.loop = self.runner_factory()
        try:
            if self.device_factory is not None:
                self.transport.device = self.loop.run(self.device_factory())
            self.loop.run(self.transport.open())
            self.input = BLEModelInput(session=self.session, mount=self.mount, bias=self.bias,
                                      origin=self.origin() if callable(self.origin) else self.origin)
        except BaseException:
            self.close(); raise

    def poll(self):
        if self.completed: return None
        if self.closed or self.input is None: raise ValueError('ble_model_reader_not_open')
        try:
            notification = self.loop.run(self.transport.poll())
            if self.transport.state == 'completed':
                self.quality = self.input.finish(self.transport.last_line)
                self.completed = True
            elif notification is not None:
                frame = self.input.feed(self.transport.last_line)  # Strict RAW chip parser, not notification.values.
                self.hash.update(self.transport.last_packet)
                return frame
            return None
        except BaseException:
            self.close(); raise

    def request_stop(self):
        if self.closed or self.loop is None: raise ValueError('ble_model_reader_not_open')
        try:
            self.loop.run(self.transport.request_stop())
        except BaseException:
            self.close(); raise

    def close(self):
        if self.closed: return
        self.closed = True
        if self.loop is not None:
            try: self.loop.run(self.transport.close())
            finally: self.loop.close()
        if self.input is not None and not self.completed: self.input.disconnect()
