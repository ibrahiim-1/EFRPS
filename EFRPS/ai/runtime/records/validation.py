"""Pre-publication validation for projected record bundles.

Validates defensive copies at the publication boundary — projector origin is
never trusted alone because ``ProjectedDocument.data`` is a mutable dict.
"""

from __future__ import annotations

import math
import re
from copy import deepcopy
from typing import Any, Mapping, Optional

from ..activity_history import VALID_ACTIVITIES
from .errors import PublicationValidationError
from .identity import document_id_for
from .projection import (
    MAX_SEGMENTS_PER_WINDOW,
    SCHEMA_VERSION,
    ProjectedDocument,
    WindowBundle,
)
from .timestamps import parse_naive_timestamp_text, validate_naive_timestamp_text

ALLOWED_COLLECTIONS = frozenset(
    {'activityWindows', 'activitySegments', 'riskSnapshots', 'fallEvents'}
)
FALL_STATUSES = frozenset(
    {
        'POSSIBLE_FALL',
        'DISMISSED',
        'EMERGENCY_USER_REQUESTED',
        'EMERGENCY_NO_RESPONSE',
    }
)
FINAL_FALL = frozenset(
    {'DISMISSED', 'EMERGENCY_USER_REQUESTED', 'EMERGENCY_NO_RESPONSE'}
)
CONFIRMATION_BY_STATUS = {
    'DISMISSED': 'IM_OK',
    'EMERGENCY_USER_REQUESTED': 'CALL_FOR_HELP',
    'EMERGENCY_NO_RESPONSE': 'NO_RESPONSE',
}
_SAFE_ID_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$')
_RISK_COMPONENT_KEYS = (
    'recent_serious_fall_event',
    'persistent_shuffling',
    'possible_fall_frequency',
    'mobility_decline',
)


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise PublicationValidationError(message)


def require_safe_patient_id(patient_id: str) -> str:
    patient_id = str(patient_id or '').strip()
    _require(bool(patient_id), 'patient_id is required')
    _require(
        _SAFE_ID_RE.fullmatch(patient_id) is not None,
        f'patient_id is not a safe path component: {patient_id!r}',
    )
    _require(
        '/' not in patient_id and '\\' not in patient_id and '..' not in patient_id,
        f'patient_id contains unsafe path characters: {patient_id!r}',
    )
    _require(
        not patient_id.startswith('EFRPS_DEMO_'),
        'Demo clinical ids cannot be used as Auth patient path ids.',
    )
    return patient_id


def _require_int(value: Any, *, field: str, min_value: int | None = None) -> int:
    # Reject bool (bool is a subclass of int in Python).
    _require(
        isinstance(value, int) and not isinstance(value, bool),
        f'{field} must be an integer (not bool/float/string)',
    )
    if min_value is not None:
        _require(value >= min_value, f'{field} must be >= {min_value}')
    return value


def _require_finite_number(value: Any, *, field: str) -> float:
    _require(isinstance(value, (int, float)) and not isinstance(value, bool), f'{field} must be a number')
    number = float(value)
    _require(math.isfinite(number), f'{field} must be finite')
    return number


def _snapshot_document(doc: ProjectedDocument) -> ProjectedDocument:
    return ProjectedDocument(
        collection=doc.collection,
        document_id=doc.document_id,
        data=deepcopy(doc.data),
    )


def validate_projected_document(
    doc: ProjectedDocument, *, expected_patient_id: str
) -> ProjectedDocument:
    """Validate and return a deep-copied document snapshot."""
    expected_patient_id = require_safe_patient_id(expected_patient_id)
    snap = _snapshot_document(doc)
    _require(snap.collection in ALLOWED_COLLECTIONS, f'Unknown collection {snap.collection}')
    _require(bool(snap.document_id), 'document_id is required')
    _require(
        _SAFE_ID_RE.fullmatch(snap.document_id) is not None
        or re.fullmatch(r'[a-f0-9]{64}', snap.document_id) is not None,
        f'document_id is not a safe path component: {snap.document_id!r}',
    )
    data = snap.data
    _require(isinstance(data, dict), 'document data must be a mapping')
    schema_version = data.get('schemaVersion')
    _require(
        isinstance(schema_version, int)
        and not isinstance(schema_version, bool)
        and schema_version == SCHEMA_VERSION,
        'schemaVersion must be integer 1',
    )
    _require(
        data.get('patientId') == expected_patient_id,
        'payload patientId must match bound Auth patient',
    )
    _require(
        isinstance(data.get('sourceNamespace'), str) and data['sourceNamespace'].strip(),
        'sourceNamespace required',
    )
    _require(
        isinstance(data.get('sourceRecordKey'), str) and data['sourceRecordKey'].strip(),
        'sourceRecordKey required',
    )
    expected_id = document_id_for(data['sourceNamespace'], data['sourceRecordKey'])
    _require(
        snap.document_id == expected_id,
        'document_id must equal encode(sourceNamespace, sourceRecordKey)',
    )

    if snap.collection == 'activityWindows':
        _validate_window_fields(snap)
    elif snap.collection == 'activitySegments':
        _validate_segment_fields(snap)
    elif snap.collection == 'riskSnapshots':
        _validate_risk_fields(snap)
    elif snap.collection == 'fallEvents':
        _validate_fall_fields(snap)
    return snap


def _validate_window_fields(doc: ProjectedDocument) -> None:
    data = doc.data
    _require(data.get('windowId') == doc.document_id, 'windowId must equal document id')
    _require(data.get('finalized') is True, 'windows must be finalized')
    start = validate_naive_timestamp_text(data['intervalStart'], field='intervalStart')
    end = validate_naive_timestamp_text(data['intervalEnd'], field='intervalEnd')
    start_dt = parse_naive_timestamp_text(start, field='intervalStart')
    end_dt = parse_naive_timestamp_text(end, field='intervalEnd')
    _require(end_dt > start_dt, 'Window interval must have positive duration.')
    count = _require_int(data.get('segmentCount'), field='segmentCount', min_value=0)
    _require(
        count <= MAX_SEGMENTS_PER_WINDOW,
        f'segmentCount must be 0..{MAX_SEGMENTS_PER_WINDOW}',
    )
    if 'source' in data and data['source'] is not None:
        _require(isinstance(data['source'], str) and data['source'].strip(), 'malformed source')


def _validate_segment_fields(doc: ProjectedDocument, *, expected_window_id: str | None = None) -> None:
    data = doc.data
    _require(data.get('segmentId') == doc.document_id, 'segmentId must equal document id')
    _require(isinstance(data.get('windowId'), str) and data['windowId'], 'windowId required')
    if expected_window_id is not None:
        _require(data['windowId'] == expected_window_id, 'segment windowId mismatch')
    activity = data.get('activity')
    _require(
        isinstance(activity, str) and activity in VALID_ACTIVITIES,
        f'Unsupported or missing activity {activity!r}',
    )
    start = validate_naive_timestamp_text(data['startTime'], field='startTime')
    end = validate_naive_timestamp_text(data['endTime'], field='endTime')
    start_dt = parse_naive_timestamp_text(start, field='startTime')
    end_dt = parse_naive_timestamp_text(end, field='endTime')
    _require(end_dt > start_dt, 'Activity segment must have positive duration.')


def _validate_optional_finite(
    payload: Mapping[str, Any], key: str, *, field: str
) -> None:
    if key not in payload:
        return
    value = payload[key]
    if value is None:
        return
    _require_finite_number(value, field=field)


def _validate_risk_component(comp: Mapping[str, Any], *, key: str) -> None:
    _require_int(comp.get('points'), field=f'{key}.points', min_value=0)
    _require_int(comp.get('maximum'), field=f'{key}.maximum', min_value=0)
    if 'available' not in comp:
        for ratio_key in ('ratio', 'decline_ratio'):
            _validate_optional_finite(comp, ratio_key, field=f'{key}.{ratio_key}')
        return
    _require(isinstance(comp['available'], bool), f'{key}.available must be bool')
    if comp['available'] is False:
        # Preserve unavailable: ratio/decline_ratio may be null or omitted.
        for ratio_key in ('ratio', 'decline_ratio'):
            if ratio_key in comp:
                _require(
                    comp[ratio_key] is None,
                    f'{key}.{ratio_key} must be null when unavailable',
                )
        return
    # available=true: any present numeric optional must be finite.
    for ratio_key in ('ratio', 'decline_ratio'):
        _validate_optional_finite(comp, ratio_key, field=f'{key}.{ratio_key}')


# Canonical engine mobility_inputs keys (document root; see PATIENT_RECORDS.md /
# Flutter RiskAssessmentSnapshot parser). Null means unavailable/omitted value.
_MOBILITY_BOOL_KEYS = frozenset({'baseline_available', 'current_day_valid'})
_MOBILITY_INT_KEYS = frozenset({'valid_baseline_days'})
_MOBILITY_NUMBER_KEYS = frozenset(
    {
        'current_active_ratio',
        'baseline_active_ratio',
        'current_day_waking_hours',
    }
)
_MOBILITY_STRING_LIST_KEYS = frozenset({'baseline_days_used'})


def _validate_mobility_inputs(mobility: Any) -> None:
    """Validate root-level ``mobility_inputs`` (not nested under ``risk``)."""
    if mobility is None:
        return
    _require(isinstance(mobility, Mapping), 'mobility_inputs must be a map')
    for key, value in mobility.items():
        field = f'mobility_inputs.{key}'
        if value is None:
            continue
        if key in _MOBILITY_BOOL_KEYS:
            _require(isinstance(value, bool), f'{field} must be a bool')
            continue
        if key in _MOBILITY_INT_KEYS:
            _require_int(value, field=field, min_value=0)
            continue
        if key in _MOBILITY_NUMBER_KEYS:
            # Reject numeric strings and non-finite floats; ints/floats OK.
            _require(
                not isinstance(value, str),
                f'{field} must be a number (not a string)',
            )
            _require_finite_number(value, field=field)
            continue
        if key in _MOBILITY_STRING_LIST_KEYS:
            _require(isinstance(value, list), f'{field} must be a list')
            _require(
                all(isinstance(item, str) for item in value),
                f'{field} must be a list of strings',
            )
            continue
        # Unknown keys: still reject non-finite numbers / bool-as-number traps.
        if isinstance(value, bool):
            continue
        if isinstance(value, (int, float)):
            _require_finite_number(value, field=field)
        elif isinstance(value, list):
            for index, item in enumerate(value):
                if isinstance(item, (int, float)) and not isinstance(item, bool):
                    _require_finite_number(item, field=f'{field}[{index}]')


def _validate_risk_fields(doc: ProjectedDocument) -> None:
    data = doc.data
    _require(data.get('snapshotId') == doc.document_id, 'snapshotId must equal document id')
    validate_naive_timestamp_text(data['calculatedAt'], field='calculatedAt')
    risk = data.get('risk')
    _require(isinstance(risk, Mapping), 'risk payload required')
    for key in ('raw_score', 'final_score'):
        _require_int(risk.get(key), field=f'risk.{key}', min_value=0)
    level = risk.get('risk_level')
    _require(level in {'LOW', 'MODERATE', 'HIGH'}, f'invalid risk_level {level!r}')
    components = risk.get('components')
    _require(isinstance(components, Mapping), 'risk.components required')
    for key in _RISK_COMPONENT_KEYS:
        _require(key in components, f'missing risk component {key}')
        comp = components[key]
        _require(isinstance(comp, Mapping), f'risk.components.{key} must be a map')
        _validate_risk_component(comp, key=key)
    for optional_numeric in ('confidence', 'score_ratio'):
        _validate_optional_finite(risk, optional_numeric, field=f'risk.{optional_numeric}')
    overrides = risk.get('safety_overrides')
    _require(isinstance(overrides, list), 'risk.safety_overrides must be a list')
    _require(all(isinstance(x, str) for x in overrides), 'safety_overrides must be strings')
    reasons = risk.get('reasons')
    _require(isinstance(reasons, list), 'risk.reasons must be a list')
    _require(all(isinstance(x, str) for x in reasons), 'reasons must be strings')
    # Canonical engine placement: mobility_inputs at document root.
    if 'mobility_inputs' in data:
        _validate_mobility_inputs(data.get('mobility_inputs'))
    if 'total_fall_events' in data and data['total_fall_events'] is not None:
        _require_int(data['total_fall_events'], field='total_fall_events', min_value=0)


def _validate_fall_fields(doc: ProjectedDocument) -> None:
    data = doc.data
    started = validate_naive_timestamp_text(data['startedAt'], field='startedAt')
    started_dt = parse_naive_timestamp_text(started, field='startedAt')
    status = data.get('status')
    _require(status in FALL_STATUSES, f'unsupported fall status {status!r}')
    runtime_id = data.get('runtimeEventId')
    if runtime_id is not None:
        _require(isinstance(runtime_id, str), 'runtimeEventId must be a string')
        _require(runtime_id == data['sourceRecordKey'], 'runtimeEventId must match sourceRecordKey')
    peak = data.get('peakFallProbability')
    if peak is not None:
        value = _require_finite_number(peak, field='peakFallProbability')
        _require(0.0 <= value <= 1.0, 'peakFallProbability must be in [0,1]')
    positive = data.get('positiveWindowCount')
    if positive is not None:
        _require_int(positive, field='positiveWindowCount', min_value=1)
    if status == 'POSSIBLE_FALL':
        _require('resolvedAt' not in data or data.get('resolvedAt') is None, 'pending fall must omit resolvedAt')
        _require(
            'confirmationResult' not in data or data.get('confirmationResult') is None,
            'pending fall must omit confirmationResult',
        )
        # Normalize: reject explicit nulls as present malformed fields
        if 'resolvedAt' in data and data['resolvedAt'] is None:
            raise PublicationValidationError('pending fall must omit resolvedAt')
    else:
        _require(status in FINAL_FALL, 'unexpected final status')
        resolved = validate_naive_timestamp_text(data['resolvedAt'], field='resolvedAt')
        resolved_dt = parse_naive_timestamp_text(resolved, field='resolvedAt')
        _require(resolved_dt >= started_dt, 'resolvedAt cannot precede startedAt')
        confirmation = data.get('confirmationResult')
        _require(isinstance(confirmation, str), 'confirmationResult required for resolved falls')
        _require(
            CONFIRMATION_BY_STATUS[status] == confirmation,
            f'status {status} does not match confirmationResult {confirmation}',
        )


def validate_window_bundle(
    bundle: WindowBundle, *, expected_patient_id: str
) -> WindowBundle:
    """Validate a deep-copied window bundle; reject duplicates before write."""
    expected_patient_id = require_safe_patient_id(expected_patient_id)
    window = validate_projected_document(
        bundle.window, expected_patient_id=expected_patient_id
    )
    _require(
        window.collection == 'activityWindows',
        'window bundle member must be collection activityWindows',
    )
    segments: list[ProjectedDocument] = []
    doc_ids: set[str] = set()
    logical_ids: set[str] = set()
    previous_end = None
    interval_start = parse_naive_timestamp_text(
        window.data['intervalStart'], field='intervalStart'
    )
    interval_end = parse_naive_timestamp_text(
        window.data['intervalEnd'], field='intervalEnd'
    )
    for segment in bundle.segments:
        validated = validate_projected_document(
            segment, expected_patient_id=expected_patient_id
        )
        _require(
            validated.collection == 'activitySegments',
            'segment bundle member must be collection activitySegments',
        )
        _validate_segment_fields(validated, expected_window_id=window.document_id)
        _require(
            validated.document_id not in doc_ids,
            f'duplicate segment document id {validated.document_id}',
        )
        logical = (
            f'{validated.data["sourceNamespace"]}\\0{validated.data["sourceRecordKey"]}'
        )
        _require(logical not in logical_ids, f'duplicate segment logical identity {logical}')
        doc_ids.add(validated.document_id)
        logical_ids.add(logical)
        start_dt = parse_naive_timestamp_text(
            validated.data['startTime'], field='startTime'
        )
        end_dt = parse_naive_timestamp_text(validated.data['endTime'], field='endTime')
        _require(
            start_dt >= interval_start and end_dt <= interval_end,
            'Segment is outside the window interval.',
        )
        if previous_end is not None:
            _require(start_dt >= previous_end, 'Window segments overlap.')
        previous_end = end_dt
        segments.append(validated)

    _require(
        window.data['segmentCount'] == len(segments),
        'segmentCount must equal unique projected segment list length',
    )
    _require(
        len(segments) <= MAX_SEGMENTS_PER_WINDOW,
        f'segmentCount must be 0..{MAX_SEGMENTS_PER_WINDOW}',
    )
    return WindowBundle(window=window, segments=tuple(segments))


def validate_active_patient_profile(profile: Optional[Mapping[str, Any]]) -> None:
    _require(profile is not None, 'Target emulator user profile is missing.')
    assert profile is not None
    _require(profile.get('role') == 'patient', 'Target user must have role patient.')
    _require(profile.get('status') == 'active', 'Target user must be an active patient.')
