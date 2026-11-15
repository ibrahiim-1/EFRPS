"""Explicit LAN TCP acquisition, chip/body PREVIEW only; never model input.

Device timestamps determine sample quality; TCP arrival bursts are not samples.
No discovery, automatic reconnection, fitting, provider calls or publication.
"""
import ipaddress
import math
import re
import socket
import time
import uuid

from .mounted_imu_stream import PREFIX, StreamPreview
from .mpu6500_calibration import HEADER

WIFI_PREFIX = PREFIX.replace('_STREAM_V1 ', '_WIFI_V1 ')
PORT = 18765


def safe_os_error(error, stage, reason):
    """Allowlisted type/numeric codes only; never str(error), payload or filename."""
    allowed = {'TimeoutError', 'ConnectionRefusedError', 'ConnectionResetError',
               'ConnectionAbortedError', 'BrokenPipeError', 'PermissionError',
               'FileNotFoundError', 'FileExistsError', 'OSError'}
    kind = type(error).__name__
    details = {'reason': reason, 'error_stage': stage,
               'error_type': kind if kind in allowed else 'OSError'}
    for name in ('errno', 'winerror'):
        number = getattr(error, name, None)
        if type(number) is int:
            details['os_errno' if name == 'errno' else name] = number
    return details


class WiFiTransportError(ValueError):
    def __init__(self, error, stage):
        self.details = safe_os_error(error, stage, 'wifi_' + stage + '_failed')
        super().__init__(self.details['reason'])


def lan_address(host):
    try:
        address = ipaddress.IPv4Address(host)
    except ipaddress.AddressValueError:
        raise ValueError('explicit_lan_ipv4_required') from None
    # No DNS, broadcast, public/cloud addresses, or device discovery.
    networks = ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '127.0.0.0/8')
    if not any(address in ipaddress.IPv4Network(n) for n in networks) or str(address).endswith(('.0', '.255')):
        raise ValueError('explicit_lan_ipv4_required')
    return str(address)


class WiFiPreviewReader:
    """Single-use reader. Preview values must never be passed to inference."""
    def __init__(self, *, host, pair_code, mount, bias, port=PORT,
                 session=None, monotonic=time.monotonic, idle_seconds=3.0):
        self.host = lan_address(host)
        if (not isinstance(port, int) or isinstance(port, bool) or not 1 <= port <= 65535
                or not re.fullmatch(r'[0-9a-f]{32}', pair_code)
                or not math.isfinite(idle_seconds) or not 0.1 <= idle_seconds <= 3):
            raise ValueError('invalid_wifi_reader_configuration')
        self.session = uuid.uuid4().hex if session is None else session
        # Reuse all sequence, units, range and fixed-bias validation.
        self.preview = StreamPreview(self.session, mount, bias)
        self.port, self._pair_code, self.now = port, pair_code, monotonic
        self.idle_seconds = idle_seconds
        self.connection = None
        self.buffer = bytearray()
        self.state, self.used = 'new', False
        self.last_data = self.last_ping = 0
        self.stop_at = None
        self.metadata = WIFI_PREFIX + self.session
        self.quality = None
        self.last_line = None
        self.stage = 'not_open'

    def _send(self, line):
        self.connection.sendall((line + '\n').encode('ascii'))

    def _line(self):
        if b'\n' not in self.buffer:
            try:
                data = self.connection.recv(4096)
            except socket.timeout:
                if self.now() - self.last_data >= self.idle_seconds:
                    raise ValueError('wifi_idle_timeout_no_automatic_reconnect') from None
                return None
            if not data:
                raise ValueError('wifi_disconnect_incomplete_capture')
            self.buffer.extend(data)
        if b'\n' not in self.buffer:
            if len(self.buffer) > 256:
                raise ValueError('wifi_line_too_long')
            if self.now() - self.last_data >= self.idle_seconds:
                raise ValueError('wifi_idle_timeout_no_automatic_reconnect')
            return None
        end = self.buffer.index(10)
        if end > 256:
            raise ValueError('wifi_line_too_long')
        try:
            line = bytes(self.buffer[:end]).decode('ascii').rstrip('\r')
        except UnicodeDecodeError:
            raise ValueError('wifi_non_ascii_data') from None
        del self.buffer[:end + 1]
        self.last_data = self.now()
        if line.startswith('#ERROR'):
            # Never include a peer's arbitrary text (or secrets) in an error.
            raise ValueError('wifi_firmware_refused')
        return line

    def _header(self):
        while True:
            line = self._line()
            if line is not None:
                return line

    def open(self):
        if self.used:
            raise ValueError('wifi_reader_cannot_reopen')
        self.used = True
        try:
            self.stage = 'tcp_connect'
            self.connection = socket.create_connection((self.host, self.port), timeout=3)
            self.stage = 'socket_setup'
            self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            self.connection.settimeout(0.02)
            self.last_data = self.last_ping = self.now()
            self.stage = 'start_write'
            self._send('START ' + self.session + ' ' + self._pair_code)
            self._pair_code = None
            self.stage = 'handshake_metadata'
            if self._header() != self.metadata:
                raise ValueError('wifi_wrong_or_stale_session_metadata')
            self.stage = 'handshake_header'
            if self._header() != ','.join(HEADER):
                raise ValueError('wifi_wrong_or_stale_session_metadata')
            self.state = 'streaming'
        except OSError as exc:
            self._fail()
            raise WiFiTransportError(exc, self.stage) from None
        except ValueError:
            self._fail()
            raise

    def poll(self):
        if self.state == 'completed':
            return None
        if self.state not in ('streaming', 'stopping'):
            raise ValueError('wifi_reader_not_active')
        try:
            now = self.now()
            if self.state == 'stopping' and now - self.stop_at >= 3:
                raise ValueError('wifi_stop_timeout')
            if self.state == 'streaming' and now - self.last_ping >= 1:
                self.stage = 'heartbeat_write'
                self._send('PING ' + self.session)
                self.last_ping = now
            self.stage = 'stop_read' if self.state == 'stopping' else 'sample_read'
            line = self._line()
            if line is None:
                return None
            if line.startswith('#STOPPED'):
                if self.state != 'stopping' or self.buffer:
                    raise ValueError('wifi_unexpected_stop_or_trailing_data')
                self.quality = self.preview.finish(line)
                # Firmware closes this one-shot connection AFTER flushing STOP.
                self.stage = 'stop_eof'
                self.connection.settimeout(self.idle_seconds)
                if self.connection.recv(1):
                    raise ValueError('wifi_data_after_stop')
                self.last_line = line
                self.state = 'completed'
                return None
            sample = self.preview.accept(line)
            self.last_line = line
            return sample
        except OSError as exc:
            self._fail()
            raise WiFiTransportError(exc, self.stage) from None
        except ValueError:
            self._fail()
            raise

    def request_stop(self):
        if self.state == 'streaming':
            try:
                self.stage = 'stop_write'
                self._send('STOP ' + self.session)
                self.state, self.stop_at = 'stopping', self.now()
            except OSError as exc:
                self._fail()
                raise WiFiTransportError(exc, self.stage) from None

    def _fail(self):
        self.state = 'failed'
        self._pair_code = None
        if self.connection is not None:
            self.connection.close()
            self.connection = None

    def close(self):
        if self.connection is not None:
            try:
                self.request_stop()
            except (OSError, WiFiTransportError):
                pass
            finally:
                if self.connection is not None:
                    self.connection.close()
                    self.connection = None
        if self.state != 'completed':
            self.state = 'failed'
        self._pair_code = None
