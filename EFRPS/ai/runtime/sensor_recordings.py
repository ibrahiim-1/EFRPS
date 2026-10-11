"""Load documented recorded IMU samples into the canonical master frame.

Hardware decoding belongs here. ``StreamPreprocessor`` already expects
canonical ``acc g`` + ``gyro rad/s`` in the locked master axis order.

Catalogued recordings are chosen from dataset metadata (split, activity code,
binary label, trial) before any model output is inspected. Live UCI HAR stays
withheld; this loader does not set axis-mapping signs.

This module does not invent model outputs. Missing raw files are reported as a
blocker; callers must not substitute synthetic predictions.
"""

from __future__ import annotations

import csv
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

SISFALL_CITATION = (
    'Sucerquia, A., López, J.D., & Vargas-Bonilla, J.F. (2017). '
    'SisFall: A Fall and Movement Dataset. Sensors, 17(1), 198.'
)
SISFALL_SPLIT_MANIFEST = (
    Path('datasets') / 'Processed' / 'SisFall' / 'FallDetection' / 'recording_split_manifest.csv'
)

CATALOG_WALKING_ADL = 'walking_adl'
CATALOG_FALL_TRAIN = 'fall_train'

# Walking milestone (preserved): bounded prefix chosen independently of model scores.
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

# Fall extension: first train-split F01/R01 for the same elderly subject, complete trial.
FALL_SAMPLE_ID = 'sisfall_F01_SE06_R01_complete'
FALL_RELATIVE_PATH = Path('datasets') / 'Raw' / 'SisFall_dataset' / 'SE06' / 'F01_SE06_R01.txt'
FALL_SUBJECT = 'SE06'
FALL_ACTIVITY_CODE = 'F01'
FALL_ACTIVITY_NAME = 'Fall forward while walking caused by a slip'
FALL_TRIAL = 'R01'
FALL_SPLIT = 'train'
FALL_ASSIGNED_START = datetime(2026, 3, 2, 10, 0, 0)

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
class SisFallCatalogEntry:
    catalog_id: str
    sample_id: str
    relative_path: Path
    subject: str
    activity_code: str
    activity_name: str
    trial: str
    split: str
    dataset_binary_label: int
    start_index: int
    sample_count: int | None
    assigned_start: datetime
    patient_id: str
    install_id: str
    state_subdir: str
    selection_reason: str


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


def _read_split_manifest(project_root: Path) -> list[dict[str, str]]:
    path = project_root / SISFALL_SPLIT_MANIFEST
    if not path.is_file():
        raise RecordedSampleError(
            f'SisFall split manifest is missing at {path}. '
            'Selection requires dataset metadata, not model scores.'
        )
    with path.open(encoding='utf-8', newline='') as handle:
        return list(csv.DictReader(handle))


def select_training_fall_from_manifest(*, project_root: str | Path | None = None) -> dict[str, str]:
    """Pick one train-split fall row from metadata only (no IMU, no model).

    Rule: first ``SE06`` + ``F01`` + ``R01`` row with ``binary_label=1`` and
    ``split=train``. That is the first elderly-subject fall activity and first
    trial, matching the walking-milestone subject without inspecting scores.
    """
    root = project_root_from(project_root)
    for row in _read_split_manifest(root):
        if (
            row.get('subject') == FALL_SUBJECT
            and row.get('activity') == FALL_ACTIVITY_CODE
            and row.get('recording') == FALL_TRIAL
            and str(row.get('binary_label')) == '1'
            and row.get('split') == FALL_SPLIT
        ):
            return dict(row)
    raise RecordedSampleError(
        'No training-split F01/SE06/R01 fall row exists in the split manifest.'
    )


def catalog_entry(catalog_id: str, *, project_root: str | Path | None = None) -> SisFallCatalogEntry:
    if catalog_id == CATALOG_WALKING_ADL:
        return SisFallCatalogEntry(
            catalog_id=CATALOG_WALKING_ADL,
            sample_id=SELECTED_SAMPLE_ID,
            relative_path=SELECTED_RELATIVE_PATH,
            subject=SELECTED_SUBJECT,
            activity_code=SELECTED_ACTIVITY_CODE,
            activity_name=SELECTED_ACTIVITY_NAME,
            trial=SELECTED_TRIAL,
            split=SELECTED_SPLIT,
            dataset_binary_label=0,
            start_index=SELECTED_START_INDEX,
            sample_count=SELECTED_SAMPLE_COUNT,
            assigned_start=SELECTED_ASSIGNED_START,
            patient_id='emu_patient_sensor_replay_001',
            install_id='install_sensor_replay_1',
            state_subdir='replay_state',
            selection_reason=(
                'Preserved walking-slowly ADL prefix: train-split D01/SE06/R01, '
                'first 800 samples. Selected from dataset metadata, not model scores.'
            ),
        )
    if catalog_id == CATALOG_FALL_TRAIN:
        row = select_training_fall_from_manifest(project_root=project_root)
        if row.get('file') != FALL_RELATIVE_PATH.name:
            raise RecordedSampleError(
                f'Manifest file {row.get("file")!r} does not match the catalogued '
                f'fall recording {FALL_RELATIVE_PATH.name}.'
            )
        return SisFallCatalogEntry(
            catalog_id=CATALOG_FALL_TRAIN,
            sample_id=FALL_SAMPLE_ID,
            relative_path=FALL_RELATIVE_PATH,
            subject=FALL_SUBJECT,
            activity_code=FALL_ACTIVITY_CODE,
            activity_name=FALL_ACTIVITY_NAME,
            trial=FALL_TRIAL,
            split=FALL_SPLIT,
            dataset_binary_label=1,
            start_index=0,
            sample_count=None,
            assigned_start=FALL_ASSIGNED_START,
            patient_id='emu_patient_sensor_replay_fall_001',
            install_id='install_sensor_replay_fall_1',
            state_subdir='replay_state_fall',
            selection_reason=(
                'Deterministic metadata rule: first train-split SE06/F01/R01 row '
                'with binary_label=1 in recording_split_manifest.csv. Complete '
                'trial (SisFall fall takes are short labeled recordings). Not '
                'chosen by inspecting model probabilities.'
            ),
        )
    raise RecordedSampleError(f'Unknown sensor-replay catalog {catalog_id!r}.')


def load_catalogued_sisfall_sample(
    catalog_id: str = CATALOG_WALKING_ADL,
    *,
    project_root: str | Path | None = None,
) -> RecordedSensorSample:
    root = project_root_from(project_root)
    entry = catalog_entry(catalog_id, project_root=root)
    path = root / entry.relative_path
    samples, timestamps, meta = load_sisfall_text(
        path,
        start_index=entry.start_index,
        sample_count=entry.sample_count,
        assigned_start=entry.assigned_start,
    )
    if entry.sample_count is None:
        slice_text = (
            f'complete recording ({meta["sample_count"]} samples; '
            f'nominal duration {meta["nominal_duration_seconds"]:.3f} s; '
            f'first-to-last timestamp span {meta["timestamp_span_seconds"]:.3f} s)'
        )
    else:
        slice_text = (
            f'first {entry.sample_count} samples of the recording '
            f'(nominal duration {entry.sample_count / SISFALL_NATIVE_HZ:.3f} s; '
            f'first-to-last timestamp span '
            f'{(entry.sample_count - 1) / SISFALL_NATIVE_HZ:.3f} s)'
        )
    provenance = {
        'catalog_id': entry.catalog_id,
        'sample_id': entry.sample_id,
        'dataset': 'SisFall',
        'citation': SISFALL_CITATION,
        'relative_path': entry.relative_path.as_posix(),
        'subject': entry.subject,
        'subject_group': 'elderly (SE)' if entry.subject.startswith('SE') else 'adult (SA)',
        'activity_code': entry.activity_code,
        'activity_name': entry.activity_name,
        'trial': entry.trial,
        'split': entry.split,
        'dataset_binary_label': entry.dataset_binary_label,
        'split_source': SISFALL_SPLIT_MANIFEST.as_posix(),
        'selection_reason': entry.selection_reason,
        'bounded_slice': slice_text,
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
                'Static wearable poses can establish chip/housing-to-body orientation '
                'but cannot alone establish the undocumented UCI phone/body frame. '
                'No replay_uci_signs override is applied.'
            ),
        },
        **meta,
    }
    return RecordedSensorSample(
        sample_id=entry.sample_id,
        relative_path=entry.relative_path.as_posix(),
        absolute_path=str(path.resolve()),
        provenance=provenance,
        samples=samples,
        timestamps=timestamps,
    )


def load_selected_sisfall_sample(*, project_root: str | Path | None = None) -> RecordedSensorSample:
    """Preserved walking-ADL loader (catalog ``walking_adl``)."""
    return load_catalogued_sisfall_sample(CATALOG_WALKING_ADL, project_root=project_root)
