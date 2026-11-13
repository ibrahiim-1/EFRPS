import csv
import io
import json
import math
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from ai.runtime.imu_capture_check import Sample
from ai.runtime.mpu6500_calibration import HEADER, META, calibrate, read_raw
from ai.verification.calibrate_mpu6500_capture import analyze


def capture():
    bias = (math.radians(0.5), math.radians(1.5), math.radians(0.95))
    return [Sample(i, 1000000 + i * 5000, (0.09, 0.06, 0.98, *bias)) for i in range(2400)]


def encoded(samples):
    output = io.StringIO()
    output.write(META + '\n')
    writer = csv.writer(output, lineterminator='\n')
    writer.writerow(HEADER)
    writer.writerows((s.seq, s.t_us, *s.values) for s in samples)
    return output.getvalue()


class CalibrationTest(unittest.TestCase):
    def test_bias_and_independent_holdout_preserve_gravity_sequence_and_clock(self):
        samples = read_raw(iter(encoded(capture()).splitlines()))
        result, corrected = calibrate(samples)
        self.assertEqual(result['status'], 'passed')
        self.assertEqual(result['frame'], 'chip')
        self.assertAlmostEqual(result['bias_deg_s'][1], 1.5)
        self.assertEqual(len(corrected), 1000)
        for raw, output in zip(samples[1400:], corrected):
            self.assertEqual((raw.seq, raw.t_us, raw.values[:3]), (output.seq, output.t_us, output.values[:3]))
            self.assertLess(max(abs(v) for v in output.values[3:]), 1e-10)

    def test_motion_pose_change_and_unstable_bias_refuse_correction(self):
        for kind in ('motion', 'pose_change', 'bias_change', 'bad_gravity'):
            with self.subTest(kind=kind):
                samples = capture()
                for i in range(1400, 2400):
                    s = samples[i]
                    values = list(s.values)
                    if kind == 'motion': values[0] += 0.2 if i % 2 else -0.2
                    if kind == 'pose_change': values[:3] = [0.98, 0.06, 0.09]
                    if kind == 'bias_change': values[4] += math.radians(1)
                    if kind == 'bad_gravity': values[2] = 9.81
                    samples[i] = Sample(s.seq, s.t_us, tuple(values))
                result, corrected = calibrate(samples)
                self.assertEqual(result['status'], 'refused')
                self.assertFalse(corrected)

    def test_bad_timing_sequence_nonfinite_and_firmware_are_rejected(self):
        for kind in ('gap', 'duplicate_sequence', 'slow'):
            samples = capture()
            if kind == 'gap': samples = [Sample(s.seq, s.t_us + (10000 if i >= 800 else 0), s.values) for i, s in enumerate(samples)]
            if kind == 'duplicate_sequence': samples[100] = Sample(99, samples[100].t_us, samples[100].values)
            if kind == 'slow': samples = [Sample(s.seq, s.t_us * 2, s.values) for s in samples]
            self.assertEqual(calibrate(samples)[0]['status'], 'refused')
        good = encoded(capture())
        for invalid in (good.replace('who=0x70', 'who=0x71'), good.replace('chip_acc_x_g', 'acc_x_g'),
                        good.replace('0.09', 'nan', 1), '\n'.join(good.splitlines()[:-1])):
            with self.assertRaises(ValueError): read_raw(iter(invalid.splitlines()))

    def test_files_preserve_raw_and_refuse_overwrite_or_bad_capture(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / 'stationary.csv'
            original = encoded(capture())
            path.write_text(original, encoding='utf-8')
            report, report_path, corrected_path = analyze(path)
            self.assertEqual(report['status'], 'passed')
            self.assertEqual(path.read_text(encoding='utf-8'), original)
            self.assertTrue(corrected_path.exists())
            self.assertEqual(json.loads(report_path.read_text())['frame'], 'chip')
            with self.assertRaisesRegex(ValueError, 'already_exists'): analyze(path)
            partial = Path(tmp) / 'interrupted.partial.csv'
            partial.write_text(original, encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'partial_capture_not_eligible'): analyze(partial)
            bad = Path(tmp) / 'truncated.csv'
            bad.write_text(META + '\n' + ','.join(HEADER) + '\n', encoding='utf-8')
            report, _, corrected_path = analyze(bad)
            self.assertEqual(report['status'], 'refused')
            self.assertIsNone(corrected_path)


if __name__ == '__main__':
    unittest.main()
