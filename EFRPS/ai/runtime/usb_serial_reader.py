"""Bounded, polling START/PING/STOP USB transport; no automatic reconnection."""
import hashlib
import re
import time
import uuid

from .usb_model_input import USBModelInput


class USBSerialReader:
    def __init__(self, *, port, mount, bias, origin, serial_factory=None,
                 monotonic=time.monotonic, sleep=time.sleep, session=None, configuration=None):
        mount.require_model_ready()  # Before optional dependency import or device access.
        if not re.fullmatch(r'COM[1-9][0-9]*', port):
            raise ValueError('explicit_windows_com_port_required')
        self.port, self.mount, self.bias, self.origin = port, mount, bias, origin
        self.factory, self.now, self.sleep = serial_factory, monotonic, sleep
        self.session = uuid.uuid4().hex if session is None else session
        self.connection = self.input = None
        self.buffer = bytearray()
        self.stopping = self.completed = False
        self.last_data = self.last_ping = 0
        self.stop_at = None
        self.hash = hashlib.sha256()
        self.quality = None
        self.configuration = dict(configuration or {})

    def _write(self, text):
        payload = (text + '\n').encode('ascii')
        if self.connection.write(payload) != len(payload):
            raise ValueError('usb_incomplete_command_write')

    def _line(self):
        if b'\n' not in self.buffer:
            size = max(1, min(self.connection.in_waiting, 4096))
            self.buffer.extend(self.connection.read(size))
        if b'\n' not in self.buffer:
            if len(self.buffer) > 256:
                raise ValueError('usb_line_too_long')
            return None
        end = self.buffer.index(10)
        if end > 256:
            raise ValueError('usb_line_too_long')
        line = bytes(self.buffer[:end]).decode('ascii').rstrip('\r')
        del self.buffer[:end + 1]
        if line.startswith('#ERROR'):
            raise ValueError('usb_firmware_error')
        self.last_data = self.now()
        return line

    def _header_line(self):
        deadline = self.now() + 3
        while self.now() < deadline:
            line = self._line()
            if line is not None:
                return line
        raise ValueError('usb_handshake_timeout')

    def open(self):
        self.mount.require_model_ready()
        if self.connection is not None:
            raise ValueError('usb_reader_cannot_reopen')
        factory = self.factory
        if factory is None:
            try:
                from serial import Serial
            except ImportError as exc:
                raise ValueError('install_optional_pyserial_requirement') from exc
            factory = Serial
        self.connection = factory(port=self.port, baudrate=460800, timeout=0.02, write_timeout=1)
        try:
            self.sleep(4)  # Let an abandoned host heartbeat expire; never reset the board.
            self.connection.reset_input_buffer()
            self._write('START ' + self.session)
            self.last_data = self.last_ping = self.now()
            self.input = USBModelInput(session=self.session, metadata=self._header_line(),
                header=self._header_line(), mount=self.mount, bias=self.bias,
                origin=self.origin() if callable(self.origin) else self.origin)
        except Exception:
            self.close()
            raise

    def poll(self):
        if self.completed:
            return None
        if self.input is None:
            raise ValueError('usb_reader_not_open')
        now = self.now()
        if self.stopping and now - self.stop_at > 3:
            raise ValueError('usb_stop_timeout')
        if not self.stopping and now - self.last_ping >= 1:
            self._write('PING ' + self.session)
            self.last_ping = now
        line = self._line()
        if line is None:
            if self.now() - self.last_data > 3:
                raise ValueError('usb_idle_or_disconnect')
            return None
        if line.startswith('#STOPPED'):
            if not self.stopping or self.buffer:
                raise ValueError('unexpected_usb_stop_or_trailing_data')
            self.quality = self.input.finish(line)
            self.completed = True
            return None
        when, values = self.input.feed(line)
        self.hash.update((line + '\n').encode('ascii'))
        return when, values

    def request_stop(self):
        if not self.stopping:
            self._write('STOP ' + self.session)
            self.stop_at, self.stopping = self.now(), True

    def close(self):
        if self.connection is not None:
            try:
                if not self.completed:
                    self.request_stop()
            except Exception:
                pass
            finally:
                self.connection.close()
        if self.input is not None and not self.completed:
            self.input.disconnect()
