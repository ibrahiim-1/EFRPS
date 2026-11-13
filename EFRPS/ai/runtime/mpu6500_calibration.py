"""Offline chip-frame gyro bias estimate and independent stationary holdout.

Never removes gravity, changes axes/timestamps, or publishes to the model.
Operator-confirmed stillness is essential: constant rotation can mimic bias.
"""

import csv
import math
from statistics import fmean, pstdev

from .imu_capture_check import Sample, check_capture

META = '#EFRPS_MPU6500_USB_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500'
HEADER = ('seq', 't_us', 'chip_acc_x_g', 'chip_acc_y_g', 'chip_acc_z_g',
          'chip_gyro_x_rad_s', 'chip_gyro_y_rad_s', 'chip_gyro_z_rad_s')
ROWS = 2400
WARMUP = 400
BIAS_END = 1400


def read_raw(lines):
    if next(lines, '').rstrip('\r\n') != META:
        raise ValueError('wrong_firmware_metadata')
    reader = csv.reader(lines, strict=True)
    if tuple(next(reader, ())) != HEADER:
        raise ValueError('wrong_chip_frame_header')
    samples = []
    for row in reader:
        if len(samples) >= ROWS or len(row) != 8:
            raise ValueError('wrong_row_count_or_columns')
        try:
            seq, timestamp = int(row[0]), int(row[1])
            values = tuple(float(v) for v in row[2:])
        except (ValueError, OverflowError):
            raise ValueError('invalid_sample') from None
        if seq < 0 or timestamp < 0 or not all(math.isfinite(v) for v in values):
            raise ValueError('invalid_sample')
        samples.append(Sample(seq, timestamp, values))
    if len(samples) != ROWS or samples[0].seq != 0:
        raise ValueError('incomplete_capture')
    return samples


def _stationary(samples):
    acc_std = [pstdev(s.values[i] for s in samples) for i in range(3)]
    gyro_std = [pstdev(s.values[i] for s in samples) for i in range(3, 6)]
    acc_span = [max(s.values[i] for s in samples) - min(s.values[i] for s in samples) for i in range(3)]
    magnitude = [math.sqrt(sum(v * v for v in s.values[:3])) for s in samples]
    gyro_mean = [fmean(s.values[i] for s in samples) for i in range(3, 6)]
    # Bench heuristics, not a motion-proof calibration or medical tolerance.
    ok = (all(0.85 <= m <= 1.15 for m in magnitude)
          and max(acc_std) <= 0.02 and max(acc_span) <= 0.10
          and max(gyro_std) <= math.radians(0.5)
          and max(abs(v) for v in gyro_mean) <= math.radians(5)
          and all(abs(v) < math.radians(490) for s in samples for v in s.values[3:]))
    return ok, {'mean_acc_g': [fmean(s.values[i] for s in samples) for i in range(3)],
                'acc_std_g': acc_std, 'acc_span_g': acc_span,
                'magnitude_min_g': min(magnitude), 'magnitude_max_g': max(magnitude),
                'gyro_mean_rad_s': gyro_mean, 'gyro_std_rad_s': gyro_std}


def calibrate(samples):
    if len(samples) != ROWS:
        raise ValueError('incomplete_capture')
    timing = check_capture(samples, contract={'stream_health': {
        'master_sampling_rate_hz': 200, 'normal_interval_ms': {'min': 2.5, 'max': 7.5}}})
    result = {'schema': 1, 'frame': 'chip', 'acc_units': 'g', 'gyro_units': 'rad/s',
              'status': 'refused', 'timing': timing,
              'warmup_rows': WARMUP, 'bias_rows': 1000, 'validation_rows': 1000,
              'scope': 'bench_bias_only_not_body_mapping_or_model_validation'}
    if not timing['timing_ok'] or samples[0].seq != 0:
        result['reason'] = 'timing_or_sequence'
        return result, []
    fit, holdout = samples[WARMUP:BIAS_END], samples[BIAS_END:]
    fit_ok, fit_stats = _stationary(fit)
    hold_ok, hold_stats = _stationary(holdout)
    result.update(bias_segment=fit_stats, validation_segment=hold_stats)
    if not fit_ok or not hold_ok:
        result['reason'] = 'movement_or_unreasonable_stationary_values'
        return result, []
    if max(abs(a - b) for a, b in zip(fit_stats['mean_acc_g'], hold_stats['mean_acc_g'])) > 0.05:
        result['reason'] = 'pose_changed_between_segments'
        return result, []
    bias = fit_stats['gyro_mean_rad_s']
    corrected = [Sample(s.seq, s.t_us, (*s.values[:3], *(s.values[i + 3] - bias[i] for i in range(3))))
                 for s in holdout]
    rms = [math.sqrt(fmean(s.values[i] ** 2 for s in corrected)) for i in range(3, 6)]
    result.update(bias_rad_s=bias, bias_deg_s=[math.degrees(v) for v in bias], validation_gyro_rms_rad_s=rms)
    if max(rms) > math.radians(0.5):
        result['reason'] = 'bias_not_stable_on_holdout'
        return result, []
    result.update(status='passed', reason='stationary_holdout_within_bench_threshold')
    return result, corrected
