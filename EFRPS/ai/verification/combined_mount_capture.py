"""One guided lower-back BLE bench capture; never approves model input."""
from ai.runtime.imu_capture_check import check_capture
from ai.runtime.runtime_contract import load_runtime_contract

PROTOCOL = 'lower_back_combined_v1'
SECONDS = 50
AXES = ((0, 1), (1, -1), (2, -1))
# Times are relative to the FIRST actual acquisition timestamp, not packet count.
CUES = (
    (0, 'UPRIGHT: USB socket UP, sensor/component face TOWARD YOU. HOLD STILL.'),
    (4, 'TURN X NOW: tilt TOP TOWARD YOU slowly 90 degrees; component face ends DOWN. Finish before HOLD.'),
    (9, 'HOLD X: component face DOWN; do not move.'),
    (13, 'RETURN UPRIGHT NOW: undo that tilt slowly; USB UP, component face TOWARD YOU.'),
    (18, 'HOLD UPRIGHT: do not move.'),
    (22, 'TURN Y NOW: keep USB UP; bring RIGHT EDGE TOWARD YOU slowly 90 degrees, like a door.'),
    (27, 'HOLD Y: USB stays UP; do not move.'),
    (31, 'RETURN UPRIGHT NOW: undo the door turn; component face TOWARD YOU.'),
    (36, 'HOLD UPRIGHT: do not move.'),
    (40, 'TURN Z NOW: looking at component face, rotate CLOCKWISE 90 degrees; USB goes RIGHT.'),
    (45, 'HOLD Z: USB points RIGHT, component face still TOWARD YOU; do not move.'),
    (49, 'FINISHED MOVEMENTS: keep still while capture stops.'),
)
# 0.5 s settling margins; reset movements are outside the integrated windows.
TURNS = (
    ('x-positive', 0, .5, 3.8, 9.5, 12.8, 'z-up'),
    ('y-positive', 1, 18.5, 21.8, 27.5, 30.8, 'y-down'),
    ('z-positive', 2, 36.5, 39.8, 45.5, 48.8, 'x-down'),
)


class CombinedMountGuide:
    def __init__(self, mount, *, emit=print):
        if tuple(mount.axes) != AXES:
            raise ValueError('combined_mount_requires_x_minus_y_minus_z')
        self.emit = emit
        self.samples, self.prompts = [], []
        self.origin_us = self.origin_wall = None
        self.next_cue = 0

    def observe(self, sample, wall_seconds):
        if self.origin_us is None:
            self.origin_us, self.origin_wall = sample.t_us, wall_seconds
        elapsed = (sample.t_us - self.origin_us) / 1e6
        self.samples.append(sample)
        while self.next_cue < len(CUES) and elapsed >= CUES[self.next_cue][0]:
            at, message = CUES[self.next_cue]
            host_elapsed = wall_seconds - self.origin_wall
            self.prompts.append({'at_seconds': at, 'device_seconds': elapsed,
                                 'host_seconds': host_elapsed})
            self.emit(f'[{at:02d}s] {message}', flush=True)
            self.next_cue += 1

    def finish(self, quality):
        contract = load_runtime_contract()
        def window(start, stop):
            return [s for s in self.samples
                    if start <= (s.t_us - self.origin_us) / 1e6 <= stop]
        results = []
        for name, axis, start, pre_end, post_start, end, end_pose in TURNS:
            before, after = window(start, pre_end), window(post_start, end)
            movement = window(start, end)
            try:
                pre = check_capture(before, contract=contract, pose='y-down')
                post = check_capture(after, contract=contract, pose=end_pose)
                # Values ALREADY have the saved bias removed and body map applied.
                # Do not estimate/subtract a new stationary or movement baseline.
                angles = [sum((a.values[i+3] + b.values[i+3]) * .5 *
                              (b.t_us-a.t_us) / 1e6
                              for a, b in zip(movement, movement[1:])) for i in range(3)]
                angle_ok = 1.1 <= angles[axis] <= 2.1 and all(
                    abs(v) <= .45 for i, v in enumerate(angles) if i != axis)
                passed = all(v['physical_ok'] and v['timing_ok'] for v in (pre, post)) and angle_ok
                results.append({'turn': name, 'passed': passed,
                                'integrated_gyro_rad': [round(v, 4) for v in angles],
                                'initial_pose': pre, 'final_pose': post,
                                'angle_ok': angle_ok})
            except ValueError:
                results.append({'turn': name, 'passed': False, 'reason': 'incomplete_pose_window'})
        # Device time controls windows; host timing only guards delayed operator cues.
        cue_ok = len(self.prompts) == len(CUES) and all(
            0 <= p['device_seconds'] - p['at_seconds'] <= .25 and
            abs(p['host_seconds'] - p['device_seconds']) <= .4 for p in self.prompts)
        passed = (quality.get('status') == 'preview_completed' and
                  quality.get('timing_ok') is True and
                  quality.get('near_range_samples') == 0 and cue_ok and
                  all(r['passed'] for r in results))
        return {'protocol': PROTOCOL, 'status': 'passed' if passed else 'refused',
                'frame': 'proposed_body', 'bias_refit_on_movement': False,
                'model_ready': False, 'prompt_timing_ok': cue_ok,
                'prompts': self.prompts, 'turns': results}
