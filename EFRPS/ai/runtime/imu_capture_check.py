"""Bench checks for acquisition packets at the canonical IMU boundary."""

from __future__ import annotations

import csv
import math
from dataclasses import dataclass
from statistics import fmean

HEADER = (
    'seq', 't_us', 'acc_x_g', 'acc_y_g', 'acc_z_g',
    'gyro_x_rad_s', 'gyro_y_rad_s', 'gyro_z_rad_s',
)
POSES = {f'{axis}-{pose}': (i, sign) for i, axis in enumerate('xyz')
         for pose, sign in (('up', 1), ('down', -1))}
TURNS = {f'{axis}-positive': i for i, axis in enumerate('xyz')}
MAX_ROWS = 20_000


@dataclass(frozen=True)
class Sample:
    seq: int
    t_us: int
    values: tuple[float, ...]


def read_samples(lines) -> list[Sample]:
    reader = csv.reader(lines, strict=True)
    if tuple(next(reader, ())) != HEADER:
        raise ValueError('expected_header=' + ','.join(HEADER))
    samples = []
    for line, row in enumerate(reader, start=2):
        if len(samples) == MAX_ROWS:
            raise ValueError('capture_too_long')
        try:
            if len(row) != len(HEADER):
                raise ValueError
            seq, t_us = int(row[0]), int(row[1])
            values = tuple(float(value) for value in row[2:])
            if min(seq, t_us) < 0 or not all(math.isfinite(v) for v in values):
                raise ValueError
        except ValueError:
            raise ValueError(f'invalid_sample line={line}') from None
        samples.append(Sample(seq, t_us, values))
    return samples


def check_capture(samples: list[Sample], *, contract: dict, pose=None, turn=None) -> dict:
    timing = contract['stream_health']
    nominal_hz = timing['master_sampling_rate_hz']
    if len(samples) < 2:
        raise ValueError('capture_too_short need_at_least_two_seconds')
    intervals = []
    sequence_errors = 0
    for previous, current in zip(samples, samples[1:]):
        interval = current.t_us - previous.t_us
        if interval <= 0:
            raise ValueError(f'nonmonotonic_device_timestamp seq={current.seq}')
        intervals.append(interval / 1000)
        sequence_errors += current.seq != previous.seq + 1
    elapsed = (samples[-1].t_us - samples[0].t_us) / 1_000_000
    if elapsed < 2:
        raise ValueError('capture_too_short need_at_least_two_seconds')
    hz = len(intervals) / elapsed
    bounds = timing['normal_interval_ms']
    abnormal = sum(not bounds['min'] <= gap <= bounds['max'] for gap in intervals)
    timing_ok = abs(hz - nominal_hz) <= nominal_hz * 0.05 and not (sequence_errors or abnormal)
    result = {
        'samples': len(samples), 'device_seconds': round(elapsed, 4),
        'sample_rate_hz': round(hz, 3), 'expected_hz': nominal_hz,
        'min_interval_ms': min(intervals), 'max_interval_ms': max(intervals),
        'sequence_errors': sequence_errors, 'abnormal_intervals': abnormal,
        'timing_ok': timing_ok, 'physical_check': 'not_run',
    }
    if pose is not None:
        axis, sign = POSES[pose]
        gravity = [fmean(s.values[i] for s in samples) for i in range(3)]
        # Check per-channel error as well as mean to catch movement that averages out.
        acc_ok = all(
            math.sqrt(fmean((s.values[i] - (sign if i == axis else 0)) ** 2 for s in samples)) <= 0.2
            for i in range(3)
        )
        gyro_ok = all(
            math.sqrt(fmean(s.values[i] ** 2 for s in samples)) <= 0.15 for i in range(3, 6)
        )
        result.update(
            physical_check=pose, physical_ok=acc_ok and gyro_ok,
            mean_acc_g=[round(value, 4) for value in gravity], gyro_rest_ok=gyro_ok,
        )
    elif turn is not None:
        axis = TURNS[turn]
        # Operator holds still for the first quarter second.
        resting = [s for s in samples if s.t_us - samples[0].t_us < 250_000]
        bias = [fmean(s.values[i] for s in resting) for i in range(3, 6)]
        baseline_ok = all(
            math.sqrt(fmean(s.values[i] ** 2 for s in resting)) <= 0.15 for i in range(3, 6)
        )
        angles = [
            sum(
                ((a.values[i + 3] + b.values[i + 3]) / 2 - bias[i]) * dt / 1000
                for a, b, dt in zip(samples, samples[1:], intervals)
            )
            for i in range(3)
        ]
        axis_ok = 1.1 <= angles[axis] <= 2.1 and all(
            abs(value) <= 0.45 for i, value in enumerate(angles) if i != axis
        )
        result.update(
            physical_check=turn, physical_ok=baseline_ok and axis_ok,
            integrated_gyro_rad=[round(value, 4) for value in angles],
            gyro_baseline_ok=baseline_ok,
        )
    return result
