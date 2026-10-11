"""Load a documented recorded IMU sample into the canonical master frame.

Hardware decoding belongs here. ``StreamPreprocessor`` already expects
canonical ``acc g`` + ``gyro rad/s`` in the locked master axis order.

Selected recording (bounded milestone):

* Source: public SisFall dataset (Sucerquia et al., Universidad de Antioquia)
* File: ``datasets/Raw/SisFall_dataset/SE06/D01_SE06_R01.txt``
* Subject ``SE06`` (elderly), activity ``D01`` (walking slowly), trial ``R01``
* Split: Training (``recording_split_manifest.csv``), not a Test recording
* Raw columns: 9 ADC integers; first 6 kept (ADXL345 + ITG3200); MMA8451Q discarded
* Scales: ADXL345 ``raw / 256 → g``; ITG3200 ``raw / 14.375 → °/s`` then ``× π/180 → rad/s``
  (same divisors as ``ai/preprocessing/SisFall_Preprocessing.ipynb``)
* Native rate: 200 Hz (5 ms). SisFall files have no wall clock — timestamps are
  assigned by this loader for replay, not recovered from the original capture.
* Bounded slice: first 800 samples. Nominal duration is 4.000 s (800 / 200 Hz);
  first-to-last assigned timestamp span is 3.995 s (799 intervals).

This module does not invent model outputs. Missing raw files are reported as a
blocker; callers must not substitute synthetic predictions.
"""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

import numpy as np

# Notebook / training conversion constants (do not retune).
ADXL345_DIVISOR = 256.0
ITG3200_DIVISOR = 14.375
SISFALL_NATIVE_HZ = 200.0
SISFALL_INTERVAL_MS = 5.0
KEPT_CHANNEL_COUNT = 6
RAW_CHANNEL_COUNT = 9

SELECTED_SAMPLE_ID = 'sisfall_D01_SE06_R01_prefix_800'
SELECTED_RELATIVE_PATH = Path('datasets') / 'Raw' / 'SisFall_dataset' / 'SE06' / 'D01_SE06_R01.txt'
SELECTED_SUBJECT = 'SE06'
SELECTED_ACTIVITY_CODE = 'D01'
SELECTED_ACTIVITY_NAME = 'Walking slowly'
SELECTED_TRIAL = 'R01'
SELECTED_SPLIT = 'train'
SELECTED_START_INDEX = 0
SELECTED_SAMPLE_COUNT = 800
SELECTED_ASSIGNED_START = datetime(2026, 3, 1, 10, 0, 0)

MASTER_CHANNELS = ('acc_x', 'acc_y', 'acc_z', 'gyro_x', 'gyro_y', 'gyro_z')
RAW_CHANNEL_NAMES = (
    'ADXL345 Accel X',
    'ADXL345 Accel Y',
    'ADXL345 Accel Z',
    'ITG3200 Gyro X',
    'ITG3200 Gyro Y',
    'ITG3200 Gyro Z',
    'MMA8451Q Accel X (discarded)',
    'MMA8451Q Accel Y (discarded)',
    'MMA8451Q Accel Z (discarded)',
)


class RecordedSampleError(ValueError):
    """Missing or incompatible recorded-sensor input."""


@dataclass(frozen=True)
class RecordedSensorSample:
    sample_id: str
    relative_path: str
    absolute_path: str
    provenance: dict[str, Any]
    samples: np.ndarray
    timestamps: tuple[datetime, ...]

    @property
    def sample_count(self) -> int:
        return int(self.samples.shape[0])

    @property
    def first_timestamp(self) -> datetime:
        return self.timestamps[0]

    @property
    def last_timestamp(self) -> datetime:
        return self.timestamps[-1]


def project_root_from(path: str | Path | None = None) -> Path:
    if path is not None:
        return Path(path).resolve()
    return Path(__file__).resolve().parents[2]


def convert_sisfall_raw_row(raw_six: np.ndarray) -> np.ndarray:
    """Convert six SisFall ADC channels to canonical master units."""
    values = np.asarray(raw_six, dtype=np.float64)
    if values.shape != (KEPT_CHANNEL_COUNT,):
        raise RecordedSampleError('Expected six SisFall ADC channels (ADXL345 + ITG3200).')
    converted = np.empty(KEPT_CHANNEL_COUNT, dtype=np.float64)
    converted[:3] = values[:3] / ADXL345_DIVISOR
    converted[3:] = (values[3:] / ITG3200_DIVISOR) * (np.pi / 180.0)
    return converted


def _parse_sisfall_line(line: str, *, line_no: int) -> np.ndarray:
    text = line.strip()
    if not text:
        raise RecordedSampleError(f'Empty SisFall row at line {line_no}.')
    if text.endswith(';'):
        text = text[:-1]
    parts = [part.strip() for part in text.split(',')]
    if len(parts) != RAW_CHANNEL_COUNT:
        raise RecordedSampleError(
            f'SisFall row {line_no} has {len(parts)} columns; expected {RAW_CHANNEL_COUNT}.'
        )
    try:
        raw = np.array([int(part) for part in parts], dtype=np.float64)
    except ValueError as exc:
        raise RecordedSampleError(f'SisFall row {line_no} is not integer ADC text.') from exc
    return raw


def load_sisfall_text(
    path: str | Path,
    *,
    start_index: int = 0,
    sample_count: int | None = None,
    assigned_start: datetime = SELECTED_ASSIGNED_START,
) -> tuple[np.ndarray, tuple[datetime, ...], dict[str, Any]]:
    source = Path(path)
    if not source.is_file():
        raise RecordedSampleError(
            f'Recorded SisFall sample is missing at {source}. '
            'This path is a local raw-dataset artifact. Restore the SisFall '
            'recording before replay; do not substitute synthetic predictions.'
        )
    if start_index < 0:
        raise RecordedSampleError('start_index must be >= 0.')
    if sample_count is not None and sample_count <= 0:
        raise RecordedSampleError('sample_count must be a positive integer.')
    if not isinstance(assigned_start, datetime) or assigned_start.tzinfo is not None:
        raise RecordedSampleError('assigned_start must be a naive datetime.')

    digest = hashlib.sha256()
    converted_rows: list[np.ndarray] = []
    kept = 0
    seen = 0
    with source.open(encoding='utf-8') as handle:
        for line_no, line in enumerate(handle, start=1):
            digest.update(line.encode('utf-8'))
            raw = _parse_sisfall_line(line, line_no=line_no)
            if seen < start_index:
                seen += 1
                continue
            seen += 1
            converted_rows.append(convert_sisfall_raw_row(raw[:KEPT_CHANNEL_COUNT]))
            kept += 1
            if sample_count is not None and kept >= sample_count:
                # Still hash the remainder so the file identity is complete.
                for rest in handle:
                    digest.update(rest.encode('utf-8'))
                break

    if sample_count is not None and kept < sample_count:
        raise RecordedSampleError(
            f'{source} has only {kept} samples after index {start_index}; '
            f'needed {sample_count}.'
        )
    if kept < 2:
        raise RecordedSampleError('Recording must contain at least two samples.')

    samples = np.stack(converted_rows, axis=0)
    timestamps = tuple(
        assigned_start + timedelta(milliseconds=SISFALL_INTERVAL_MS * index)
        for index in range(kept)
    )
    meta = {
        'source_sha256': digest.hexdigest(),
        'file_rows_scanned': seen,
        'start_index': start_index,
        'sample_count': kept,
        'sampling_rate_hz': SISFALL_NATIVE_HZ,
        'sample_interval_ms': SISFALL_INTERVAL_MS,
        'raw_channels': list(RAW_CHANNEL_NAMES),
        'kept_channels': list(MASTER_CHANNELS),
        'units': {
            'accelerometer': 'g',
            'gyroscope': 'rad/s',
        },
        'conversion': {
            'accelerometer': f'ADXL345_raw / {ADXL345_DIVISOR}',
            'gyroscope': f'(ITG3200_raw / {ITG3200_DIVISOR}) * pi / 180',
        },
        'timestamp_origin': (
            'Assigned naive acquisition clock for replay; SisFall text files '
            'have no original wall-clock timestamps.'
        ),
        'assigned_start': assigned_start.isoformat(),
        'nominal_duration_seconds': kept / SISFALL_NATIVE_HZ,
        'timestamp_span_seconds': (kept - 1) / SISFALL_NATIVE_HZ,
    }
    return samples, timestamps, meta


def load_selected_sisfall_sample(*, project_root: str | Path | None = None) -> RecordedSensorSample:
    root = project_root_from(project_root)
    path = root / SELECTED_RELATIVE_PATH
    samples, timestamps, meta = load_sisfall_text(
        path,
        start_index=SELECTED_START_INDEX,
        sample_count=SELECTED_SAMPLE_COUNT,
        assigned_start=SELECTED_ASSIGNED_START,
    )
    provenance = {
        'sample_id': SELECTED_SAMPLE_ID,
        'dataset': 'SisFall',
        'citation': (
            'Sucerquia, A., López, J.D., & Vargas-Bonilla, J.F. (2017). '
            'SisFall: A Fall and Movement Dataset. Sensors, 17(1), 198.'
        ),
        'relative_path': SELECTED_RELATIVE_PATH.as_posix(),
        'subject': SELECTED_SUBJECT,
        'subject_group': 'elderly (SE)',
        'activity_code': SELECTED_ACTIVITY_CODE,
        'activity_name': SELECTED_ACTIVITY_NAME,
        'trial': SELECTED_TRIAL,
        'split': SELECTED_SPLIT,
        'split_source': 'datasets/Processed/SisFall/FallDetection/recording_split_manifest.csv',
        'bounded_slice': (
            f'first {SELECTED_SAMPLE_COUNT} samples of the recording '
            f'(nominal duration {SELECTED_SAMPLE_COUNT / SISFALL_NATIVE_HZ:.3f} s; '
            f'first-to-last timestamp span '
            f'{(SELECTED_SAMPLE_COUNT - 1) / SISFALL_NATIVE_HZ:.3f} s)'
        ),
        'model_compatibility': {
            'sisfall': (
                'Compatible: 200 Hz, 6-ch waist IMU, locked master axes, '
                'gyro converted to rad/s so StreamPreprocessor can apply °/s.'
            ),
            'har70plus': (
                'Windows can be formed from the 200→50 Hz resampler; live pairing '
                'to activity decisions still requires UCI.'
            ),
            'uci_har': (
                'Live inference withheld: contract Y/Z physical signs are not LOCKED. '
                'No replay_uci_signs override is applied.'
            ),
        },
        **meta,
    }
    return RecordedSensorSample(
        sample_id=SELECTED_SAMPLE_ID,
        relative_path=SELECTED_RELATIVE_PATH.as_posix(),
        absolute_path=str(path.resolve()),
        provenance=provenance,
        samples=samples,
        timestamps=timestamps,
    )
