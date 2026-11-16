"""ONE integrated synthetic GATT/file/guide check; never opens a physical board."""
import asyncio
from contextlib import redirect_stdout
import io
import json
import math
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from ai.runtime.ble_imu_reader import BLEPreviewReader, DATA, PACKET
from ai.runtime.mounted_imu_stream import Mount
from ai.verification import stream_mpu6500_ble as cli
from ai.verification.combined_mount_capture import CombinedMountGuide, CUES
from ai.verification.verify_ble_imu_stream import FakeClient, CODE

MOUNT = Mount('fixture_lower_back', ((0, 1), (1, -1), (2, -1)))
BIAS = (.06, .07, .08)  # Synthetic fixed bias; deliberately nonzero.


def physical_values(t):
    """Chip frame for independent right-hand 90-degree fixture rotations."""
    for axis, start, hold, reset in ((0, 4, 9, 13), (1, 22, 27, 31), (2, 40, 45, 51)):
        if start <= t < reset + 5:
            angle = min(1, (t-start)/5) * math.pi/2
            speed = math.pi/10 if t < hold else 0
            if t >= reset:
                angle = max(0, 1-(t-reset)/5) * math.pi/2
                speed = -math.pi/10
            gyro = [0., 0., 0.]
            gyro[axis] = speed * (1 if axis == 0 else -1)
            acc = ([0., math.cos(angle), -math.sin(angle)] if axis == 0 else
                   [0., 1., 0.] if axis == 1 else [-math.sin(angle), math.cos(angle), 0.])
            return acc, gyro
    return [0., 1., 0.], [0., 0., 0.]


class GuidedGatt(FakeClient):
    scenario = 'clean'

    async def produce(self):
        for seq in range(10001):
            if self.state != 2: return
            while self.notify.__self__.queue.qsize() >= 24:
                await asyncio.sleep(.001)
                if self.state != 2: return
            t = seq / 200
            acc, gyro = physical_values(t)
            if self.scenario == 'wrong_sign' and 40 <= t < 45: gyro[2] *= -1
            if self.scenario == 'cross_axis' and 4 <= t < 9: gyro[1] += .3
            if self.scenario == 'moving_hold' and 9.5 <= t <= 12.8: gyro[0] += .3
            packet = PACKET.pack(seq, ((1 << 32)-1000000+seq*5000) & 0xffffffff,
                                 *(round(v*8192) for v in acc),
                                 *(round((v+b)*180/math.pi*65.5) for v,b in zip(gyro, BIAS)))
            self.notify(DATA, packet)
            self.count += 1
            if self.scenario == 'disconnect' and seq == 3300:
                self.callback(self); return
            if seq % 8 == 7: await asyncio.sleep(0)


class CombinedBLEMount(unittest.TestCase):
    def test_one_integrated_capture_and_refusals(self):
        asyncio.run(asyncio.wait_for(self.rehearse(), 60), debug=False)

    async def rehearse(self):
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
            MOUNT.require_model_ready()
        with self.assertRaisesRegex(ValueError, 'requires_x_minus_y_minus_z'):
            CombinedMountGuide(Mount('wrong_guide', ((0, 1), (1, 1), (2, 1))))
        with TemporaryDirectory() as tmp:
            for scenario in ('clean', 'wrong_sign', 'cross_axis', 'moving_hold', 'late_cues', 'disconnect', 'plain'):
                logical_clock = [0.]
                client = type('ScenarioGatt', (GuidedGatt,), {'scenario': scenario})
                class TimedReader(BLEPreviewReader):
                    def decode(self, packet):
                        sample = super().decode(packet)
                        logical_clock[0] = sample.seq/200 + (
                            1 if scenario == 'late_cues' and sample.seq >= 1000 else 0)
                        return sample
                def factory(**kwargs): return TimedReader(**kwargs, client_factory=client)
                directory = Path(tmp)/scenario
                args = SimpleNamespace(output_directory=directory, seconds=50,
                                       combined_mount_check=scenario != 'plain')
                output = io.StringIO()
                with patch.object(cli, 'BLEPreviewReader', side_effect=factory), redirect_stdout(output):
                    result = await cli.capture(args, 'fake_no_radio', SimpleNamespace(values=BIAS),
                                               MOUNT, {'mount_status': 'proposed_unverified'}, CODE,
                                               clock=lambda: logical_clock[0])
                report = json.loads(next(directory.glob('*.ble.json')).read_text())
                self.assertEqual(result, 0 if scenario in ('clean', 'plain') else 1, scenario)
                self.assertFalse(report['model_ready'])
                self.assertNotIn(CODE, json.dumps(report)+output.getvalue())
                if scenario == 'plain':
                    self.assertNotIn('combined_mount_check', report)
                    continue
                check = report['combined_mount_check']
                self.assertFalse(check['model_ready'])
                self.assertFalse(check['bias_refit_on_movement'])
                if scenario == 'clean':
                    self.assertEqual(check['status'], 'passed')
                    self.assertEqual(len(check['prompts']), len(CUES))
                    self.assertTrue(check['prompt_timing_ok'])
                    self.assertEqual(report['samples'], 10001)
                    self.assertTrue(report['timing_ok'])
                    for i, turn in enumerate(check['turns']):
                        self.assertTrue(turn['passed'])
                        self.assertAlmostEqual(turn['integrated_gyro_rad'][i], math.pi/2, delta=.01)
                    self.assertFalse(list(directory.glob('*.partial.csv')))
                    self.assertIn('#STOPPED', Path(report['raw_capture']).read_text())
                else:
                    self.assertEqual(check['status'], 'refused')
                if scenario == 'late_cues': self.assertFalse(check['prompt_timing_ok'])
                if scenario == 'disconnect':
                    self.assertEqual(report['status'], 'refused')
                    self.assertTrue(list(directory.glob('*.partial.csv')))
                    self.assertNotIn('#STOPPED', Path(report['raw_capture']).read_text())
        print('combined_ble_mount=passed one_synthetic_gatt_rehearsal fixed_bias '
              'three_body_turns pose_endpoints timing_rollover_stop '
              'wrong_sign_cross_axis_motion_late_cue_disconnect_refused '
              'plain_preview_preserved no_radio model_gate_closed')


if __name__ == '__main__': unittest.main()
