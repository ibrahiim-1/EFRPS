"""ONE integrated localhost/fake-board rehearsal. Never opens serial or an ESP32."""
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import socket
from tempfile import TemporaryDirectory
import threading
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from ai.runtime.imu_capture_check import read_samples
from ai.runtime.mounted_imu_stream import load_mount
from ai.runtime.mpu6500_calibration import META, HEADER
from ai.runtime.usb_serial_reader import USBSerialReader
from ai.runtime.wifi_imu_reader import WIFI_PREFIX, WiFiPreviewReader, WiFiTransportError, lan_address
from ai.verification.calibrate_mpu6500_capture import analyze as calibrate_file
from ai.verification import stream_mpu6500_wifi as capture

PAIR = '1' * 32  # Synthetic public test credential; never a real board code.
BIAS = (0.009, 0.026, 0.017)
PROFILE = capture.ROOT / 'hardware/mounts/lower_back_belt_v1.json'


def row(i, gap=False):
    return f'{i},{1000000 + i * 5000 + (20000 if gap and i >= 500 else 0)},0,1,0,' + ','.join(map(str, BIAS)) + '\n'


class FakeBoard:
    """Real loopback TCP, simulated device timestamps and packet fragmentation."""
    def __init__(self, mode='clean', *, sample_payload=None, sample_count=1001):
        self.mode, self.commands, self.errors = mode, [], []
        self.sample_payload, self.sample_count = sample_payload, sample_count
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.listener.bind(('127.0.0.1', 0))
        self.listener.listen(1)
        self.listener.settimeout(2)
        self.port = self.listener.getsockname()[1]
        self.connection = None
        self.thread = threading.Thread(target=self.run, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *_):
        if self.connection is not None:
            try: self.connection.shutdown(socket.SHUT_RDWR)
            except OSError: pass
            self.connection.close()
        self.listener.close()
        self.thread.join(2)
        if self.thread.is_alive():
            raise AssertionError('Fake peer failed to terminate')
        if self.errors:
            raise AssertionError(self.errors)

    def run(self):
        try:
            self.connection, _ = self.listener.accept()
            self.connection.settimeout(2)
            reader = self.connection.makefile('rb')
            with reader:
                command = reader.readline(256).decode().strip()
                self.commands.append(command.split()[0])
                _, session, pair = command.split()
                if pair != PAIR or self.mode == 'auth':
                    self.connection.sendall(b'#ERROR start_refused\n')
                    return
                meta_session = 'f' * 32 if self.mode == 'stale' else session
                payload = (WIFI_PREFIX + meta_session + '\n' + ','.join(HEADER) + '\n').encode()
                if self.sample_payload is not None: payload += self.sample_payload
                elif self.mode == 'long': payload += b'x' * 300 + b'\n'
                else:
                    for i in range(1001):
                        payload += row(0 if self.mode == 'sequence' and i == 2 else i,
                                       self.mode == 'gap').encode()
                        if self.mode in ('disconnect', 'idle') and i == 3: break
                # Fragment headers and CSV rows, then coalesce many rows per recv.
                offsets, cursor = (1, 7, 19, 509, 4096), 0
                for size in offsets:
                    self.connection.sendall(payload[cursor:cursor + size]); cursor += size
                if cursor < len(payload): self.connection.sendall(payload[cursor:])
                if self.mode == 'disconnect': return
                while True:
                    line = reader.readline(256)
                    if not line: return
                    text = line.decode().strip()
                    self.commands.append(text.split()[0])
                    if text == 'PING ' + session: continue
                    if text != 'STOP ' + session: raise AssertionError('Unexpected host command')
                    if self.mode == 'idle': continue
                    count = self.sample_count - 1 if self.mode == 'count' else self.sample_count
                    marker = f'#STOPPED session={session} samples={count}\n'.encode()
                    if self.mode == 'trailing': marker += row(1001).encode()
                    self.connection.sendall(marker)
                    return
        except (BrokenPipeError, ConnectionResetError):
            pass  # Expected when the reader refuses malformed data immediately.
        except OSError as exc:
            if self.connection is None: self.errors.append(type(exc).__name__)
        except Exception as exc:
            self.errors.append(repr(exc))
        finally:
            if self.connection is not None:
                self.connection.close()


class WiFiIntegratedRehearsal(unittest.TestCase):
    def test_one_integrated_wifi_capture_and_failure_rehearsal(self):
        mount = load_mount(PROFILE)
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
            mount.require_model_ready()
        with patch('socket.create_connection', side_effect=AssertionError('Gate must precede transport')):
            with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
                USBSerialReader(port='COM13', mount=mount, bias=BIAS, origin=None)
        for invalid in ('example.com', '8.8.8.8', '0.0.0.0', '192.168.1.255'):
            with self.assertRaises(ValueError): lan_address(invalid)

        # Execute actual production C++ queue (not a Python copy) under 300 ms
        # simulated backpressure, then consume those bytes with the real reader.
        from ai.verification.wifi_queue_fixture import firmware_queue_fixture
        queue_stats, wire = firmware_queue_fixture()
        with FakeBoard(sample_payload=wire, sample_count=4001) as peer:
            r = WiFiPreviewReader(host='127.0.0.1', port=peer.port, pair_code=PAIR, mount=mount, bias=BIAS)
            try:
                r.open()
                while r.preview.count < 4001: r.poll()
                r.request_stop()
                while r.state != 'completed': r.poll()
                self.assertEqual(r.quality['status'], 'preview_completed')
                self.assertEqual(r.quality['sample_rate_hz'], 200)
                self.assertEqual(r.quality['abnormal_intervals'], 0)
                self.assertFalse(r.quality['model_ready'])
            finally: r.close()
        print('firmware_queue=' + str(queue_stats))

        # Exercise actual framing, START/PING/STOP, burst delivery and close.
        with FakeBoard() as peer:
            r = WiFiPreviewReader(host='127.0.0.1', port=peer.port, pair_code=PAIR, mount=mount, bias=BIAS)
            try:
                r.open(); r.last_ping -= 1.1
                samples = []
                while len(samples) < 1001:
                    s = r.poll()
                    if s is not None: samples.append(s)
                r.request_stop()
                while r.state != 'completed': r.poll()
                self.assertEqual(r.quality['sample_rate_hz'], 200)
                self.assertEqual(r.quality['abnormal_intervals'], 0)
                self.assertEqual(r.quality['status'], 'preview_completed')
                self.assertEqual(r.quality['mean_proposed_body_acc_g'], [0, -1, 0])
                self.assertFalse(r.quality['model_ready'])
                self.assertFalse(r.quality['bias_refit_on_movement'])
                self.assertEqual(peer.commands, ['START', 'PING', 'STOP'])
                with self.assertRaisesRegex(ValueError, 'cannot_reopen'): r.open()
            finally: r.close()

        # Same reader, real TCP, no auto-resume after auth/stale/drop/clock errors.
        for mode, reason in (('auth', 'firmware_refused'), ('stale', 'stale_session'),
                             ('sequence', 'stream_reset_gap'), ('long', 'line_too_long'),
                             ('disconnect', 'disconnect'), ('idle', 'idle_timeout'),
                             ('count', 'stop_session_or_count'), ('trailing', 'trailing_data|data_after_stop')):
            with self.subTest(mode=mode), FakeBoard(mode) as peer:
                r = WiFiPreviewReader(host='127.0.0.1', port=peer.port, pair_code=PAIR, mount=mount,
                                      bias=BIAS, idle_seconds=0.15)
                try:
                    with self.assertRaisesRegex(ValueError, reason):
                        r.open()
                        while r.preview.count < 1001: r.poll()
                        r.request_stop()
                        while r.state != 'completed': r.poll()
                    self.assertEqual(r.state, 'failed')
                    with self.assertRaisesRegex(ValueError, 'not_active'): r.poll()
                    with self.assertRaisesRegex(ValueError, 'cannot_reopen'): r.open()
                    self.assertEqual(peer.commands.count('START'), 1)
                finally: r.close()

        # A connection/command/read OS error must retain its exact safe stage,
        # fail closed, and never echo arbitrary socket exception text/secrets.
        sensitive = 'must-not-be-printed-' + PAIR
        for stage in ('start_write', 'sample_read'):
            connection = Mock()
            r = WiFiPreviewReader(host='127.0.0.1', pair_code=PAIR, mount=mount, bias=BIAS)
            if stage == 'start_write':
                connection.sendall.side_effect = ConnectionResetError(10054, sensitive)
            else:
                connection.recv.side_effect = [(WIFI_PREFIX + r.session + '\n').encode(),
                                               (','.join(HEADER) + '\n').encode(),
                                               ConnectionResetError(10054, sensitive)]
            with patch('socket.create_connection', return_value=connection):
                with self.assertRaises(WiFiTransportError) as failure:
                    r.open()
                    r.poll()
            self.assertEqual(failure.exception.details['error_stage'], stage)
            self.assertEqual(failure.exception.details['error_type'], 'ConnectionResetError')
            self.assertNotIn(sensitive, str(failure.exception) + str(failure.exception.details))
            self.assertEqual(r.state, 'failed')
            self.assertIsNone(r._pair_code)
            connection.close.assert_called_once()

        # Public capture command, fixed saved bias, real files in a temp folder.
        with TemporaryDirectory(prefix='efrps wifi rehearsal ') as tmp:
            tmp = Path(tmp)
            source = tmp / 'stationary.csv'
            source.write_text(META + '\n' + ','.join(HEADER) + '\n' + ''.join(row(i) for i in range(2400)), encoding='utf-8')
            _, calibration, _ = calibrate_file(source)
            no_output = tmp / 'not-created'
            with redirect_stdout(io.StringIO()), patch('socket.create_connection', side_effect=AssertionError('No preflight network')):
                self.assertEqual(capture.main(['--host', '192.168.1.6', '--calibration', str(calibration),
                                               '--check-setup', '--output-directory', str(no_output)]), 0)
                self.assertFalse(no_output.exists())
            for mode in ('clean', 'gap', 'disconnect'):
                output = tmp / mode
                clock = iter(i * 0.02 for i in range(10000))
                # CLI uses the fixed firmware port; substitute this synthetic peer.
                with FakeBoard(mode) as peer, patch.object(capture, 'PORT', peer.port), \
                     patch.object(capture, 'WiFiPreviewReader', side_effect=lambda **kw: WiFiPreviewReader(port=peer.port, **kw)), \
                     patch.object(capture.getpass, 'getpass', return_value=PAIR), \
                     patch.object(capture, 'time', SimpleNamespace(monotonic=lambda: next(clock))), \
                     redirect_stdout(io.StringIO()) as stdout:
                    result = capture.main(['--host', '127.0.0.1', '--calibration', str(calibration),
                                           '--seconds', '5', '--output-directory', str(output)])
                report_text = next(output.glob('*.wifi.json')).read_text()
                report = json.loads(report_text)
                self.assertNotIn(PAIR, report_text + stdout.getvalue())
                self.assertFalse(report['model_ready'])
                if mode == 'clean':
                    self.assertEqual(result, 0)
                    self.assertEqual(report['sample_rate_hz'], 200)
                    self.assertEqual(report['samples'], 1001)
                    with self.assertRaises(ValueError):
                        read_samples(iter(Path(report['preview_capture']).read_text().splitlines()))
                else:
                    self.assertEqual(result, 1)
                    self.assertTrue(Path(report['raw_capture']).name.endswith('.partial.csv'))
                    self.assertTrue(Path(report['raw_capture']).exists())
                    self.assertFalse(list(output.glob('*.body-preview.csv')))
                    if mode == 'gap':
                        self.assertEqual(report['status'], 'quality_refused')
                        self.assertEqual(report['abnormal_intervals'], 1)
                    else: self.assertIn('disconnect', report['reason'])

            # Regression for the user's zero-byte generic network/file report.
            faults = (TimeoutError(sensitive), ConnectionRefusedError(10061, sensitive),
                      PermissionError(13, sensitive), OSError(None, sensitive, None, 10060))
            for number, error in enumerate(faults):
                output = tmp / ('connect-error-' + str(number))
                with patch('socket.create_connection', side_effect=error), \
                     patch.object(capture.getpass, 'getpass', return_value=PAIR), \
                     redirect_stdout(io.StringIO()) as stdout:
                    result = capture.main(['--host', '127.0.0.1', '--calibration', str(calibration),
                                           '--output-directory', str(output)])
                report_text = next(output.glob('*.wifi.json')).read_text()
                report = json.loads(report_text)
                self.assertEqual(result, 1)
                self.assertEqual(report['reason'], 'wifi_tcp_connect_failed')
                self.assertEqual(report['error_stage'], 'tcp_connect')
                self.assertEqual(report['error_type'], type(error).__name__)
                self.assertEqual(report['samples'], 0)
                self.assertFalse(report['model_ready'])
                self.assertEqual(Path(report['raw_capture']).stat().st_size, 0)
                self.assertTrue(Path(report['raw_capture']).name.endswith('.partial.csv'))
                self.assertNotIn(PAIR, report_text + stdout.getvalue())
                for name in ('errno', 'winerror'):
                    code = getattr(error, name, None)
                    if type(code) is int:
                        self.assertEqual(report['os_errno' if name == 'errno' else name], code)

            # File denial must remain a file failure, not become a TCP diagnosis.
            original_open = Path.open
            def deny_preview(path, *args, **kwargs):
                if path.name.endswith('.body-preview.partial.csv'):
                    raise PermissionError(13, sensitive)
                return original_open(path, *args, **kwargs)
            output = tmp / 'file-error'
            with patch.object(Path, 'open', new=deny_preview), \
                 patch('socket.create_connection', side_effect=AssertionError('No network before file open')), \
                 patch.object(capture.getpass, 'getpass', return_value=PAIR), \
                 redirect_stdout(io.StringIO()) as stdout:
                result = capture.main(['--host', '127.0.0.1', '--calibration', str(calibration),
                                       '--output-directory', str(output)])
            report_text = next(output.glob('*.wifi.json')).read_text()
            report = json.loads(report_text)
            self.assertEqual(result, 1)
            self.assertEqual(report['reason'], 'wifi_capture_file_error')
            self.assertEqual(report['error_stage'], 'capture_file_open')
            self.assertEqual(report['error_type'], 'PermissionError')
            self.assertNotIn(PAIR, report_text + stdout.getvalue())
        print('wifi_integrated=passed synthetic_200_hz loopback_tcp no_board no_model no_providers')


if __name__ == '__main__':
    unittest.main()
