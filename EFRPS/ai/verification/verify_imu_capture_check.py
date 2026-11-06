import unittest

from ai.runtime.imu_capture_check import HEADER, POSES, TURNS, Sample, check_capture, read_samples
from ai.runtime.runtime_contract import load_runtime_contract


class ImuCaptureCheckTest(unittest.TestCase):
    contract = load_runtime_contract()

    def check(self, samples, **options):
        return check_capture(samples, contract=self.contract, **options)

    def test_all_static_axes_and_bad_acceleration_units(self):
        for pose, (axis, sign) in POSES.items():
            values = tuple(sign if i == axis else 0 for i in range(6))
            samples = [Sample(i, i * 5000, values) for i in range(401)]
            result = self.check(samples, pose=pose)
            self.assertTrue(result['timing_ok'])
            self.assertTrue(result['physical_ok'])
            self.assertEqual(result['sample_rate_hz'], 200)
        wrong_units = [Sample(i, i * 5000, (0, -9.81, 0, 0, 0, 0)) for i in range(401)]
        self.assertFalse(self.check(wrong_units, pose='y-down')['physical_ok'])

    def test_gyro_sign_axis_and_units_for_a_quarter_turn(self):
        def turn_samples(axis, speed):
            return [
                Sample(i, i * 5000, (0, 0, 0, *(
                    speed if j == axis and 100 <= i < 300 else 0 for j in range(3)
                )))
                for i in range(401)
            ]
        for turn, axis in TURNS.items():
            self.assertTrue(self.check(turn_samples(axis, 1.57), turn=turn)['physical_ok'])
        for axis, speed in [(1, 1.57), (0, -1.57), (0, 90)]:
            self.assertFalse(self.check(turn_samples(axis, speed), turn='x-positive')['physical_ok'])

    def test_csv_rejects_nonfinite_and_timing_rejects_duplicate_and_drop(self):
        header = ','.join(HEADER)
        with self.assertRaisesRegex(ValueError, 'invalid_sample'):
            read_samples([header, '1,5000,nan,0,1,0,0,0'])
        with self.assertRaisesRegex(ValueError, 'expected_header'):
            read_samples([header.replace('rad_s', 'deg_s')])
        samples = read_samples([header, *(f'{i},{i * 5000},0,0,1,0,0,0' for i in range(403))])
        self.assertFalse(self.check(samples[0:5] + samples[6:])['timing_ok'])
        slow = [Sample(s.seq, s.t_us * 2, s.values) for s in samples]
        self.assertFalse(self.check(slow)['timing_ok'])
        samples[5] = Sample(5, samples[4].t_us, samples[5].values)
        with self.assertRaisesRegex(ValueError, 'nonmonotonic_device_timestamp'):
            self.check(samples)


if __name__ == '__main__':
    unittest.main()
