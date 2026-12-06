"""Bounded-memory continuous USB parser and PROPOSED body-frame preview.

No inference, transport, cloud access, interpolation or calibration fitting.
"""
from dataclasses import dataclass
import json
import math
from pathlib import Path
import re

from .imu_capture_check import Sample
from .mpu6500_calibration import HEADER

PREFIX = '#EFRPS_MPU6500_STREAM_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500 session='
PREVIEW_HEADER = ('seq', 't_us', 'preview_body_acc_x_g', 'preview_body_acc_y_g', 'preview_body_acc_z_g',
                  'preview_body_gyro_x_rad_s', 'preview_body_gyro_y_rad_s', 'preview_body_gyro_z_rad_s')


@dataclass(frozen=True)
class Mount:
    mount_id: str
    axes: tuple
    status: str = 'proposed_unverified'

    def preview(self, values, bias):
        acc = tuple(sign * values[axis] for axis, sign in self.axes)
        gyro = tuple(sign * (values[axis + 3] - bias[axis]) for axis, sign in self.axes)
        return acc + gyro

    def require_model_ready(self):
        raise ValueError('physical_mount_not_verified_preview_only')


def load_mount(path):
    return mount_from_data(json.loads(Path(path).read_text(encoding='utf-8-sig')))


def mount_from_data(data):
    if (not isinstance(data, dict) or data.get('schema') != 1 or data.get('placement') != 'lower_back_belt'
            or data.get('status') != 'proposed_unverified'
            or not re.fullmatch(r'[a-z0-9_]{1,64}', data.get('mount_id', ''))):
        raise ValueError('unsupported_mount_profile')
    mapping = data.get('body_from_chip')
    if not isinstance(mapping, list) or len(mapping) != 3 or any(
            not isinstance(v, str) or not re.fullmatch(r'[+-][xyz]', v) for v in mapping):
        raise ValueError('invalid_mount_axes')
    axes = tuple(('xyz'.index(v[1]), 1 if v[0] == '+' else -1) for v in mapping)
    indices = [axis for axis, _ in axes]
    if len(set(indices)) != 3:
        raise ValueError('repeated_mount_axis')
    parity = (-1) ** sum(indices[i] > indices[j] for i in range(3) for j in range(i + 1, 3))
    if parity * math.prod(sign for _, sign in axes) != 1:
        raise ValueError('mount_must_be_proper_rotation_not_reflection')
    return Mount(data['mount_id'], axes)


class StreamPreview:
    """One explicit session. Sequence/reset errors abort; timing gaps are counted."""
    def __init__(self, session, mount, bias):
        if not re.fullmatch(r'[0-9a-f]{32}', session):
            raise ValueError('invalid_stream_session')
        if len(bias) != 3 or not all(math.isfinite(v) and abs(v) <= math.radians(5) for v in bias):
            raise ValueError('invalid_fixed_bias')
        self.session, self.mount, self.bias = session, mount, tuple(bias)
        self.count = 0
        self.first_us = self.last_us = None
        self.minimum_ms = self.maximum_ms = None
        self.abnormal = self.near_range = 0
        self.last_interval_ms = None
        self.last_near_acceleration = self.last_near_gyro = False
        self.means = [0.0] * 6

    def accept(self, line):
        cells = line.rstrip('\r\n').split(',')
        if len(cells) != 8:
            raise ValueError('wrong_stream_columns')
        try:
            seq, timestamp = int(cells[0]), int(cells[1])
            values = tuple(float(v) for v in cells[2:])
        except ValueError:
            raise ValueError('invalid_stream_sample') from None
        if seq != self.count or timestamp < 0 or not all(math.isfinite(v) for v in values):
            raise ValueError('stream_reset_gap_or_invalid_value')
        if self.last_us is not None:
            gap = (timestamp - self.last_us) / 1000
            if gap <= 0:
                raise ValueError('stream_clock_reset_or_duplicate')
            self.last_interval_ms = gap
            self.abnormal += not 2.5 <= gap <= 7.5
            self.minimum_ms = gap if self.minimum_ms is None else min(gap, self.minimum_ms)
            self.maximum_ms = gap if self.maximum_ms is None else max(gap, self.maximum_ms)
        else:
            self.first_us = timestamp
        if any(abs(v) > 4.1 for v in values[:3]) or any(abs(v) > math.radians(510) for v in values[3:]):
            raise ValueError('stream_values_exceed_declared_range')
        self.last_near_acceleration = any(abs(v) >= 3.9 for v in values[:3])
        self.last_near_gyro = any(abs(v) >= math.radians(490) for v in values[3:])
        self.near_range += self.last_near_acceleration or self.last_near_gyro
        self.last_us = timestamp
        self.count += 1
        preview = self.mount.preview(values, self.bias)
        for i, value in enumerate(preview):
            self.means[i] += (value - self.means[i]) / self.count
        return Sample(seq, timestamp, preview)

    def finish(self, marker):
        if marker.rstrip('\r\n') != f'#STOPPED session={self.session} samples={self.count}':
            raise ValueError('stream_stop_session_or_count_mismatch')
        elapsed = 0 if self.count < 2 else (self.last_us - self.first_us) / 1e6
        hz = 0 if not elapsed else (self.count - 1) / elapsed
        quality = elapsed >= 2 and abs(hz - 200) <= 10 and not self.abnormal and not self.near_range
        return {'status': 'preview_completed' if quality else 'quality_refused', 'samples': self.count,
                'device_seconds': elapsed, 'sample_rate_hz': hz, 'abnormal_intervals': self.abnormal,
                'min_interval_ms': self.minimum_ms, 'max_interval_ms': self.maximum_ms,
                'near_range_samples': self.near_range, 'timing_ok': elapsed >= 2 and abs(hz - 200) <= 10 and not self.abnormal,
                'mean_proposed_body_acc_g': self.means[:3], 'mean_proposed_body_gyro_rad_s': self.means[3:],
                'mount_id': self.mount.mount_id, 'mount_status': self.mount.status,
                'model_ready': False, 'bias_refit_on_movement': False}


def preview_file(lines, writer, mount, bias):
    meta = next(lines, '').rstrip('\r\n')
    if not meta.startswith(PREFIX):
        raise ValueError('wrong_continuous_firmware_metadata')
    parser = StreamPreview(meta[len(PREFIX):], mount, bias)
    if next(lines, '').rstrip('\r\n') != ','.join(HEADER):
        raise ValueError('wrong_chip_frame_stream_header')
    writer.writerow(PREVIEW_HEADER)
    for line in lines:
        if line.startswith('#STOPPED'):
            result = parser.finish(line)
            if next(lines, None) is not None:
                raise ValueError('data_after_stream_stop')
            return result
        sample = parser.accept(line)
        writer.writerow((sample.seq, sample.t_us, *sample.values))
    raise ValueError('incomplete_stream_no_stop_marker')
