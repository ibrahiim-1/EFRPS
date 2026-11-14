import csv
import json
import math
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from ai.runtime.imu_capture_check import POSES, Sample
from ai.runtime.mpu6500_calibration import HEADER, META
from ai.runtime.mpu6500_pose_turn import FixedBias, TURNS, check_pose_turn, load_fixed_bias
from ai.verification.calibrate_mpu6500_capture import analyze as stationary_analysis
from ai.verification.check_mpu6500_pose_turn import analyze

BIAS = (0.009327555, 0.026200667, 0.0170979)
SOURCE = FixedBias(BIAS, Path('stationary.calibration.json'), Path('stationary.csv'), 'a' * 64, 'b' * 64)


def pose_samples(pose='z-up'):
    axis, sign = POSES[pose]
    return [Sample(i, 2_000_000 + i * 5000, (*[sign if j == axis else 0 for j in range(3)], *BIAS))
            for i in range(2400)]


def turn_samples(turn):
    axis, sign = TURNS[turn]
    # 3-second motion safely inside the explicit 2..9 second movement window.
    speed = sign * math.pi / 6
    return [Sample(s.seq, s.t_us, (*s.values[:3], *[
        BIAS[j] + (speed if j == axis and 600 <= s.seq < 1200 else 0) for j in range(3)]))
        for s in pose_samples()]


def write_raw(path, samples):
    with path.open('w', encoding='utf-8', newline='') as handle:
        handle.write(META + '\n')
        writer = csv.writer(handle)
        writer.writerow(HEADER)
        writer.writerows((s.seq, s.t_us, *s.values) for s in samples)


class PoseTurnTest(unittest.TestCase):
    def test_turn_diagnostics_separate_initial_final_and_geometry_failures(self):
        for kind, reason, initial_ok, final_ok, geometry_ok in (
            ('initial', 'initial_hold_not_still', False, True, True),
            ('final', 'final_hold_not_still', True, False, True),
            ('sign', 'turn_axis_sign_or_angle_mismatch', True, True, False),
            ('good', 'quarter_turn_with_fixed_bias', True, True, True),
        ):
            with self.subTest(kind=kind):
                samples = turn_samples('z-negative' if kind == 'sign' else 'z-positive')
                for i in range(2400):
                    if (kind == 'initial' and i < 400) or (kind == 'final' and i >= 1800):
                        s = samples[i]
                        samples[i] = Sample(s.seq, s.t_us, (*s.values[:3], s.values[3] + math.radians(2), *s.values[4:]))
                report, corrected = check_pose_turn(samples, SOURCE, turn='z-positive')
                self.assertEqual(report['reason'], reason)
                self.assertEqual(report['initial_rest_ok'], initial_ok)
                self.assertEqual(report['final_rest_ok'], final_ok)
                self.assertEqual(report['turn_geometry_ok'], geometry_ok)
                self.assertEqual(report['status'], 'passed' if kind == 'good' else 'refused')
                self.assertEqual(bool(corrected), kind == 'good')

    def test_all_pose_signs_and_quarter_turn_signs_with_one_fixed_bias(self):
        for pose in POSES:
            with self.subTest(pose=pose):
                report, corrected = check_pose_turn(pose_samples(pose), SOURCE, pose=pose)
                self.assertEqual(report['status'], 'passed')
                self.assertEqual(corrected[500].values[:3], pose_samples(pose)[500].values[:3])
        for turn, (axis, sign) in TURNS.items():
            with self.subTest(turn=turn):
                report, corrected = check_pose_turn(turn_samples(turn), SOURCE, turn=turn)
                self.assertEqual(report['status'], 'passed')
                self.assertAlmostEqual(report['integrated_gyro_rad'][axis], sign * math.pi / 2)
                self.assertEqual(report['fixed_bias_rad_s'], list(BIAS))
                self.assertFalse(report['bias_refit_on_movement'])
                self.assertEqual((corrected[0].seq, corrected[0].t_us), (0, 2_000_000))

    def test_movement_path_does_not_fit_a_new_baseline_and_refuses_wrong_motion(self):
        samples = turn_samples('z-positive')
        # Residual 0.2 deg/s must remain in the angle: auto-baselining would erase it.
        residual = math.radians(0.2)
        samples = [Sample(s.seq, s.t_us, (*s.values[:5], s.values[5] + residual)) for s in samples]
        with patch('ai.runtime.mpu6500_pose_turn.calibrate', side_effect=AssertionError('must not refit movement')):
            report, _ = check_pose_turn(samples, SOURCE, turn='z-positive')
        self.assertEqual(report['status'], 'passed')
        self.assertAlmostEqual(report['integrated_gyro_rad'][2], math.pi / 2 + residual * 11.995)
        for actual, selected in [('x-positive', 'z-positive'), ('z-negative', 'z-positive')]:
            self.assertEqual(check_pose_turn(turn_samples(actual), SOURCE, turn=selected)[0]['status'], 'refused')
        half_turn = [Sample(s.seq, s.t_us, (*s.values[:3], *[
            BIAS[j] + (s.values[j + 3] - BIAS[j]) * 0.5 for j in range(3)])) for s in turn_samples('z-positive')]
        self.assertEqual(check_pose_turn(half_turn, SOURCE, turn='z-positive')[0]['status'], 'refused')
        clipped = turn_samples('z-positive')
        clipped[800] = Sample(clipped[800].seq, clipped[800].t_us, (0, 0, 1, 0, 0, math.radians(499)))
        self.assertEqual(check_pose_turn(clipped, SOURCE, turn='z-positive')[0]['reason'], 'near_sensor_range_limit')
        moving_rest = [Sample(s.seq, s.t_us, (*s.values[:3], s.values[3] + math.radians(2), *s.values[4:]))
                       for s in turn_samples('z-positive')]
        self.assertEqual(check_pose_turn(moving_rest, SOURCE, turn='z-positive')[0]['status'], 'refused')
        self.assertEqual(check_pose_turn(pose_samples('x-down'), SOURCE, pose='x-up')[0]['status'], 'refused')
        gap = turn_samples('z-positive')
        gap = [Sample(s.seq, s.t_us + (10000 if i >= 900 else 0), s.values) for i, s in enumerate(gap)]
        self.assertEqual(check_pose_turn(gap, SOURCE, turn='z-positive')[0]['reason'], 'timing_or_sequence')

    def test_source_provenance_snapshot_and_output_preservation(self):
        with TemporaryDirectory() as tmp:
            source = Path(tmp) / 'stationary.csv'
            write_raw(source, pose_samples())
            _, calibration, _ = stationary_analysis(source)
            bias = load_fixed_bias(calibration)
            motion = Path(tmp) / 'turn.csv'
            write_raw(motion, turn_samples('z-positive'))
            before = motion.read_bytes()
            source_before = source.read_bytes()
            report, output, corrected = analyze(motion, calibration, turn='z-positive',
                expected_report_sha=bias.report_sha256, expected_raw_sha=bias.raw_sha256)
            self.assertEqual(report['status'], 'passed')
            self.assertTrue(corrected.exists())
            self.assertEqual(motion.read_bytes(), before)
            self.assertEqual(source.read_bytes(), source_before)
            self.assertEqual(json.loads(output.read_text())['calibration_raw_sha256'], bias.raw_sha256)
            with self.assertRaisesRegex(ValueError, 'already_exists'): analyze(motion, calibration, pose='z-up')
            with self.assertRaisesRegex(ValueError, 'changed_during_capture'):
                analyze(motion, calibration, turn='z-positive', expected_report_sha='0' * 64)
            saved = json.loads(calibration.read_text())
            saved['bias_rad_s'][0] += 0.01
            calibration.write_text(json.dumps(saved), encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'does_not_match'): load_fixed_bias(calibration)

    def test_refused_partial_source_and_units_do_not_produce_passed_output(self):
        with TemporaryDirectory() as tmp:
            source = Path(tmp) / 'stationary.csv'
            write_raw(source, pose_samples())
            _, calibration, _ = stationary_analysis(source)
            invalid = Path(tmp) / 'invalid.csv'
            invalid.write_text('wrong metadata\n', encoding='utf-8')
            report, _, corrected = analyze(invalid, calibration, pose='z-up')
            self.assertEqual(report['status'], 'refused')
            self.assertIsNone(corrected)
            with self.assertRaisesRegex(ValueError, 'fresh_pose_turn'): analyze(source, calibration, pose='z-up')
            with self.assertRaisesRegex(ValueError, 'partial_capture'): analyze(Path(tmp) / 'x.partial.csv', calibration, pose='z-up')
            saved = json.loads(calibration.read_text())
            for field, value in [('frame', 'body'), ('status', 'refused'), ('gyro_units', 'deg/s')]:
                changed = dict(saved)
                changed[field] = value
                calibration.write_text(json.dumps(changed), encoding='utf-8')
                with self.assertRaisesRegex(ValueError, 'invalid_stationary'): load_fixed_bias(calibration)


if __name__ == '__main__':
    unittest.main()
