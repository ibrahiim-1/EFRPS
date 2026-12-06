"""Mount-gated BLE -> canonical model frames; preview values are never forwarded."""
import asyncio
from datetime import datetime, timedelta
import hashlib
from queue import Queue, Empty, Full
from threading import Event, Thread, current_thread

from .ble_imu_reader import BLEPreviewReader
from .mounted_imu_stream import StreamPreview


class BLEModelQualityError(ValueError):
    def __init__(self, reason, parser):
        super().__init__(reason)
        self.details = {
            'sample_index': parser.count - 1,
            'sample_interval_ms': parser.last_interval_ms,
            'acceleration_near_range': parser.last_near_acceleration,
            'gyro_near_range': parser.last_near_gyro,
        }


class BLEModelInput:
    def __init__(self, *, session, mount, bias, origin, quarantine_near_range=False):
        mount.require_model_ready()
        if hasattr(mount, 'require_ble_input'): mount.require_ble_input(bias)
        if not isinstance(origin, datetime) or origin.tzinfo is not None:
            raise ValueError('explicit_naive_acquisition_origin_required')
        self.parser, self.origin = StreamPreview(session, mount, bias), origin
        self.quarantine_near_range = quarantine_near_range
        self.state = 'active'

    def feed(self, raw_chip_line):
        if self.state != 'active': raise ValueError('ble_model_session_cannot_resume')
        try:
            sample = self.parser.accept(raw_chip_line)
            if self.parser.abnormal:
                raise BLEModelQualityError('ble_model_timing_gap', self.parser)
            near_range = self.parser.last_near_acceleration or self.parser.last_near_gyro
            if near_range and not self.quarantine_near_range:
                raise BLEModelQualityError('ble_model_sensor_near_range', self.parser)
            timestamp = self.origin + timedelta(microseconds=sample.t_us - self.parser.first_us)
            return timestamp, None if near_range else sample.values
        except (ValueError, OverflowError):
            self.state = 'refused'; raise

    def finish(self, marker):
        if self.state != 'active': raise ValueError('ble_model_session_cannot_resume')
        try:
            result = self.parser.finish(marker)
            if result['status'] != 'preview_completed':
                if not (self.quarantine_near_range and result['timing_ok'] and result['near_range_samples']):
                    raise ValueError('ble_model_completion_quality_refused')
                result['status'] = 'completed_with_quarantined_samples'
        except ValueError:
            self.state = 'refused'; raise
        self.state = 'complete'
        return result

    def disconnect(self):
        self.state = 'disconnected'


class BLEModelReader:
    """One background-owned GATT loop; bounded RAW queue to the synchronous model.

    Backend/model work cannot pause BLE PING/receive. Overflow/disconnect still
    refuses the entire acquisition; no dropping, auto-resume or model on this thread.
    """
    transport_kind = 'ble_gatt'

    def __init__(self, *, device, pair_code, mount, bias, origin, client_factory=None,
                 configuration=None, monotonic=None, device_factory=None, runner_factory=asyncio.Runner,
                 buffer_size=2048, quarantine_near_range=False):
        mount.require_model_ready()  # Before loop creation, SDK import or device I/O.
        if hasattr(mount, 'require_ble_input'): mount.require_ble_input(bias)
        self.mount, self.bias, self.origin = mount, bias, origin
        self.quarantine_near_range = quarantine_near_range
        self.device_factory = device_factory
        self.runner_factory = runner_factory
        if type(buffer_size) is not int or not 1 <= buffer_size <= 4096:
            raise ValueError('ble_model_invalid_buffer_bound')
        options = {} if monotonic is None else {'monotonic': monotonic}
        self.transport = BLEPreviewReader(device=device, pair_code=pair_code, mount=mount, bias=bias,
                                          client_factory=client_factory, **options)
        self.session = self.transport.session
        self.configuration = {**dict(configuration or {}), 'source': 'ble_sensor',
                              'hashEncoding': 'ble_v1_little_endian_20_byte_packets',
                              'clock': 'device_acquisition_u32_unwrapped'}
        self.loop = self.input = self.thread = self.task = self.async_loop = None
        self.used = self.completed = self.closed = False
        self.quality = None
        self.hash = hashlib.sha256()
        self.buffer = Queue(maxsize=buffer_size)
        self.opened, self.done, self.closing, self.stop = Event(), Event(), Event(), Event()
        self.failure = self.transport_quality = None
        self.stop_marker = None
        self.queue_high_water = 0

    async def _receive(self):
        self.async_loop, self.task = asyncio.get_running_loop(), asyncio.current_task()
        try:
            if self.device_factory is not None:
                self.transport.device = await self.device_factory()
            await self.transport.open()
            self.opened.set()
            while not self.closing.is_set():
                if self.stop.is_set(): await self.transport.request_stop()
                sample = await self.transport.poll()
                if self.transport.state == 'completed':
                    self.transport_quality = self.transport.quality
                    self.stop_marker = self.transport.last_line
                    break
                if sample is not None:
                    try:
                        self.buffer.put_nowait((self.transport.last_line, self.transport.last_packet))
                    except Full:
                        raise ValueError('ble_model_host_queue_full') from None
                    self.queue_high_water = max(self.queue_high_water, self.buffer.qsize())
        except BaseException as exc:
            if not (self.closing.is_set() and isinstance(exc, asyncio.CancelledError)):
                self.failure = exc
        finally:
            self.opened.set()  # Unblock open even if discovery/auth/start failed.
            await self.transport.close()

    def _thread_main(self):
        try:
            self.loop = self.runner_factory()
            self.loop.run(self._receive())
        except BaseException as exc:
            self.failure = exc
        finally:
            try:
                if self.loop is not None: self.loop.close()
            finally:
                self.opened.set()
                self.done.set()

    def open(self):
        self.mount.require_model_ready()
        if self.used: raise ValueError('ble_model_reader_cannot_reopen')
        self.used = True
        try:
            self.thread = Thread(target=self._thread_main, name='EFRPS-BLE-receive', daemon=True)
            self.thread.start()
            if not self.opened.wait(40): raise ValueError('ble_model_open_timeout')
            if self.failure is not None: raise self.failure
            self.input = BLEModelInput(session=self.session, mount=self.mount, bias=self.bias,
                                      origin=self.origin() if callable(self.origin) else self.origin,
                                      quarantine_near_range=self.quarantine_near_range)
        except BaseException:
            self.close(); raise

    def poll(self):
        if self.completed: return None
        if self.closed or self.input is None: raise ValueError('ble_model_reader_not_open')
        try:
            if self.failure is not None: raise self.failure
            # Drain a received burst, then return to authority/lease checks;
            # do not wait a whole 200-Hz interval for each of 1024 slots.
            try: packet = self.buffer.get(timeout=.001)
            except Empty: packet = None
            if self.failure is not None: raise self.failure
            if packet is not None:
                line, raw = packet
                frame = self.input.feed(line)  # Strict RAW parser; preview values are discarded.
                self.hash.update(raw)
                return frame
            if self.done.is_set():
                if self.transport_quality is None: raise ValueError('ble_model_receive_incomplete')
                self.quality = self.input.finish(self.stop_marker)
                self.completed = True
            return None
        except BaseException:
            self.close(); raise

    def request_stop(self):
        if self.closed or self.thread is None: raise ValueError('ble_model_reader_not_open')
        self.stop.set()  # Only the background thread writes GATT control.

    def close(self):
        if self.closed: return
        self.closed = True
        self.closing.set()
        if self.async_loop is not None and self.task is not None and not self.done.is_set():
            try: self.async_loop.call_soon_threadsafe(self.task.cancel)
            except RuntimeError: pass  # Loop already completed/closed.
        if self.thread is not None and self.thread is not current_thread():
            self.thread.join(5)
            if self.thread.is_alive(): raise ValueError('ble_model_shutdown_timeout')
        if self.input is not None and not self.completed: self.input.disconnect()
