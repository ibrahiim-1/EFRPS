"""Chip-frame pose/turn checks using an explicit fixed stationary gyro bias."""

from dataclasses import dataclass
import hashlib
import io
import json
import math
from pathlib import Path
from statistics import fmean

from .imu_capture_check import POSES, Sample, check_capture
from .mpu6500_calibration import ROWS, _stationary, calibrate, read_raw

TURNS = {f'{axis}-{direction}': (i, sign) for i, axis in enumerate('xyz')
         for direction, sign in (('positive', 1), ('negative', -1))}
CONTRACT = {'stream_health': {'master_sampling_rate_hz': 200,
                            'normal_interval_ms': {'min': 2.5, 'max': 7.5}}}


@dataclass(frozen=True)
class FixedBias:
    values: tuple[float, float, float]
    report_path: Path
    raw_path: Path
    report_sha256: str
    raw_sha256: str


def load_fixed_bias(report_path):
    """Recheck only the ORIGINAL stationary recording, never the movement file."""
    report_path = Path(report_path).resolve()
    suffix = '.calibration.json'
    if not report_path.name.endswith(suffix):
        raise ValueError('expected_stationary_calibration_report')
    raw_path = report_path.with_name(report_path.name[:-len(suffix)] + '.csv')
    report_bytes, raw_bytes = report_path.read_bytes(), raw_path.read_bytes()
    saved = json.loads(report_bytes.decode('utf-8-sig'))
    # Do not follow an arbitrary raw_file field; source must be its sibling CSV.
    if (not isinstance(saved, dict) or saved.get('status') != 'passed'
            or saved.get('frame') != 'chip' or saved.get('gyro_units') != 'rad/s'
            or saved.get('acc_units') != 'g'
            or Path(saved.get('raw_file', '')).resolve() != raw_path):
        raise ValueError('invalid_stationary_calibration_source')
    original = read_raw(iter(io.StringIO(raw_bytes.decode('utf-8-sig'))))
    recomputed, _ = calibrate(original)
    if recomputed['status'] != 'passed' or any(saved.get(k) != v for k, v in recomputed.items()):
        raise ValueError('stationary_report_does_not_match_original_capture')
    return FixedBias(tuple(saved['bias_rad_s']), report_path, raw_path,
                     hashlib.sha256(report_bytes).hexdigest(), hashlib.sha256(raw_bytes).hexdigest())


def _rest_check(samples):
    plausible, stats = _stationary(samples)
    rms = [math.sqrt(fmean(s.values[i] ** 2 for s in samples)) for i in range(3, 6)]
    return plausible and max(rms) <= math.radians(0.5), {
        'gyro_rms_rad_s': rms, 'mean_acc_g': stats['mean_acc_g']}


def check_pose_turn(samples, bias, *, pose=None, turn=None):
    if (pose is None) == (turn is None) or (pose is not None and pose not in POSES) or (turn is not None and turn not in TURNS):
        raise ValueError('select_one_chip_pose_or_turn')
    if len(samples) != ROWS or samples[0].seq != 0:
        raise ValueError('incomplete_capture')
    if len(bias.values) != 3 or not all(math.isfinite(v) and abs(v) <= math.radians(5) for v in bias.values):
        raise ValueError('invalid_fixed_bias')
    timing = check_capture(samples, contract=CONTRACT)
    result = {'schema': 1, 'status': 'refused', 'frame': 'chip', 'pose': pose, 'turn': turn,
              'acc_units': 'g', 'gyro_units': 'rad/s', 'timing': timing,
              'fixed_bias_rad_s': list(bias.values), 'bias_refit_on_movement': False,
              'calibration_report': str(bias.report_path), 'calibration_raw': str(bias.raw_path),
              'calibration_report_sha256': bias.report_sha256, 'calibration_raw_sha256': bias.raw_sha256,
              'scope': 'single_chip_axis_bench_check_not_body_mapping_or_model_validation'}
    if not timing['timing_ok']:
        result['reason'] = 'timing_or_sequence'
        return result, []
    if any(abs(v) >= 3.9 for s in samples for v in s.values[:3]) or any(
            abs(v) >= math.radians(490) for s in samples for v in s.values[3:]):
        result['reason'] = 'near_sensor_range_limit'
        return result, []
    corrected = [Sample(s.seq, s.t_us, (*s.values[:3], *(s.values[i + 3] - bias.values[i] for i in range(3))))
                 for s in samples]
    if pose is not None:
        # Allow first two seconds to settle; never fit a new gyro baseline.
        observed = check_capture(corrected[400:], contract=CONTRACT, pose=pose)
        still, stats = _rest_check(corrected[400:])
        result.update(pose_result=observed, stationary_result=stats)
        passed = observed['physical_ok'] and still
        result['reason'] = 'pose_with_fixed_bias' if passed else 'pose_or_stillness_mismatch'
    else:
        # Positive rotation uses the chip-axis right-hand rule. Keep first 2 s
        # and final 3 s still; integrate the fixed-bias values over the ENTIRE
        # capture. In particular, do not call the old auto-baselining turn check.
        initial_ok, initial = _rest_check(corrected[:400])
        final_ok, final = _rest_check(corrected[1800:])
        angles = [sum((a.values[i + 3] + b.values[i + 3]) * 0.5 * (b.t_us - a.t_us) / 1e6
                      for a, b in zip(corrected, corrected[1:])) for i in range(3)]
        axis, sign = TURNS[turn]
        aligned = 1.1 <= sign * angles[axis] <= 2.1 and all(abs(v) <= 0.45 for i, v in enumerate(angles) if i != axis)
        result.update(initial_still=initial, final_still=final,
                      integrated_gyro_rad=angles, expected_turn_degrees=sign * 90,
                      initial_rest_ok=initial_ok, final_rest_ok=final_ok,
                      turn_geometry_ok=aligned)
        passed = initial_ok and final_ok and aligned
        if not initial_ok:
            result['reason'] = 'initial_hold_not_still'
        elif not final_ok:
            result['reason'] = 'final_hold_not_still'
        elif not aligned:
            result['reason'] = 'turn_axis_sign_or_angle_mismatch'
        else:
            result['reason'] = 'quarter_turn_with_fixed_bias'
    result['status'] = 'passed' if passed else 'refused'
    return result, corrected if passed else []
