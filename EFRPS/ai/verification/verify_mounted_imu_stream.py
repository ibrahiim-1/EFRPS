import csv
import io
import json
import math
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from ai.runtime.imu_capture_check import read_samples
from ai.runtime.mounted_imu_stream import PREFIX, PREVIEW_HEADER, StreamPreview, load_mount, mount_from_data, preview_file
from ai.runtime.mpu6500_calibration import META, HEADER
from ai.verification.calibrate_mpu6500_capture import analyze as calibrate_file
from ai.verification.check_mounted_imu_stream import analyze, preflight

PROFILE = Path(__file__).resolve().parents[2] / 'hardware/mounts/lower_back_belt_v1.json'
SESSION = 'a' * 32
BIAS = (0.009, 0.026, 0.017)


def row(i, timestamp=None):
    return f'{i},{i * 5000 if timestamp is None else timestamp},0,1,0,' + ','.join(map(str, BIAS)) + '\n'


def stream(count=500):
    yield PREFIX + SESSION + '\n'
    yield ','.join(HEADER) + '\n'
    for i in range(count): yield row(i)
    yield f'#STOPPED session={SESSION} samples={count}\n'


class MountedStreamTest(unittest.TestCase):
    @unittest.skipUnless(os.name == 'nt', 'Windows PowerShell startup regression')
    def test_actual_powershell_startup_default_mount_and_setup_only_no_output_or_serial(self):
        script = PROFILE.parents[2] / 'ai/verification/stream_mpu6500_usb.ps1'
        with TemporaryDirectory(prefix='efrps stream startup ') as tmp:
            source = Path(tmp) / 'stationary.csv'
            with source.open('w', encoding='utf-8', newline='') as handle:
                handle.write(META + '\n' + ','.join(HEADER) + '\n')
                for i in range(2400): handle.write(row(i))
            _, calibration, _ = calibrate_file(source)
            output = Path(tmp) / 'must-not-be-created'
            command = ['powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', str(script),
                       '-Port', 'COM13', '-Python', sys.executable, '-CalibrationFile', str(calibration),
                       '-CheckSetup', '-OutputDirectory', str(output)]
            for mount_args in ([], ['-MountFile', str(PROFILE)]):
                result = subprocess.run(command + mount_args, cwd=tmp, capture_output=True, text=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('stream_setup=passed no_serial_access', result.stdout)
                self.assertIn('"mount_status": "proposed_unverified"', result.stdout)
                self.assertFalse(output.exists())

    def test_lower_back_transform_fixed_bias_gravity_and_model_gate(self):
        mount = load_mount(PROFILE)
        self.assertEqual(mount.preview((0, 1, 0, *BIAS), BIAS), (0, -1, 0, 0, 0, 0))
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'): mount.require_model_ready()
        output = io.StringIO()
        result = preview_file(iter(stream()), csv.writer(output), mount, BIAS)
        self.assertEqual(result['status'], 'preview_completed')
        self.assertFalse(result['model_ready'])
        self.assertFalse(result['bias_refit_on_movement'])
        self.assertEqual(result['mean_proposed_body_acc_g'], [0, -1, 0])
        self.assertTrue(output.getvalue().startswith(','.join(PREVIEW_HEADER)))
        with self.assertRaisesRegex(ValueError, 'expected_header'): read_samples(iter(output.getvalue().splitlines()))

    def test_bad_mounts_do_not_create_reflections_or_claim_verification(self):
        original = json.loads(PROFILE.read_text())
        for mapping in (['+x', '+y', '-z'], ['+x', '-x', '+z'], ['x', 'y', 'z']):
            changed = dict(original, body_from_chip=mapping)
            with self.assertRaises(ValueError): mount_from_data(changed)
        for changed in (dict(original, status='verified'), [], dict(original, placement='wrist')):
            with self.assertRaises(ValueError): mount_from_data(changed)

    def test_reset_disconnect_session_and_missing_stop_are_refused(self):
        mount = load_mount(PROFILE)
        parser = StreamPreview(SESSION, mount, BIAS)
        parser.accept(row(0))
        with self.assertRaisesRegex(ValueError, 'stream_reset_gap'): parser.accept(row(0, 5000))
        with self.assertRaisesRegex(ValueError, 'clock_reset'): parser.accept(row(1, 0))
        with self.assertRaisesRegex(ValueError, 'stop_session'): parser.finish('#STOPPED session=' + 'b' * 32 + ' samples=1')
        for lines in (list(stream())[:-1], [PREFIX + 'bad\n', ','.join(HEADER) + '\n'],
                      [*list(stream())[:-1], f'#STOPPED session={SESSION} samples=1\n'],
                      [*stream(), row(500)]):
            with self.assertRaises(ValueError): preview_file(iter(lines), csv.writer(io.StringIO()), mount, BIAS)

    def test_long_stream_constant_state_and_timing_gap_is_not_repaired(self):
        parser = StreamPreview(SESSION, load_mount(PROFILE), BIAS)
        for i in range(12000): parser.accept(row(i))
        result = parser.finish(f'#STOPPED session={SESSION} samples=12000')
        self.assertEqual(result['sample_rate_hz'], 200)
        self.assertEqual(result['samples'], 12000)  # Beyond the old 2400-row stop.
        self.assertFalse(any(isinstance(v, list) and len(v) > 6 for v in vars(parser).values()))
        parser = StreamPreview(SESSION, load_mount(PROFILE), BIAS)
        for i in range(500): parser.accept(row(i, i * 5000 + (20000 if i >= 200 else 0)))
        result = parser.finish(f'#STOPPED session={SESSION} samples=500')
        self.assertEqual(result['abnormal_intervals'], 1)
        self.assertEqual(result['status'], 'quality_refused')
        self.assertEqual(parser.count, 500)

    def test_file_provenance_no_overwrite_and_refusal_preserve_raw(self):
        with TemporaryDirectory() as tmp:
            source = Path(tmp) / 'stationary.csv'
            with source.open('w', encoding='utf-8', newline='') as handle:
                handle.write(META + '\n' + ','.join(HEADER) + '\n')
                for i in range(2400): handle.write(row(i))
            _, calibration, _ = calibrate_file(source)
            _, _, identity = preflight(calibration, PROFILE)
            capture = Path(tmp) / 'continuous.csv'
            capture.write_text(''.join(stream()), encoding='utf-8')
            before = capture.read_bytes()
            report, path = analyze(capture, calibration, PROFILE, identity)
            self.assertEqual(report['status'], 'preview_completed')
            self.assertEqual(capture.read_bytes(), before)
            self.assertFalse(json.loads(path.read_text())['model_ready'])
            with self.assertRaisesRegex(ValueError, 'output_exists'): analyze(capture, calibration, PROFILE)
            with self.assertRaisesRegex(ValueError, 'configuration_changed'):
                analyze(capture, calibration, PROFILE, dict(identity, mount_sha256='0' * 64))
            failed = Path(tmp) / 'incomplete.csv'
            failed.write_text(''.join(list(stream())[:-1]), encoding='utf-8')
            report, _ = analyze(failed, calibration, PROFILE)
            self.assertEqual(report['status'], 'refused')
            self.assertFalse(failed.with_suffix('.body-preview.csv').exists())


if __name__ == '__main__':
    unittest.main()
