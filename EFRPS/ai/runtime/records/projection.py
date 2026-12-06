"""Pure projection of canonical engine outputs → schemaVersion 1 documents.

Independent of Firestore transport. Risk documents are display projections,
not ``export_state()`` restore blobs.
"""

from __future__ import annotations

from copy import deepcopy
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Iterable, Mapping, Optional, Sequence

from ..activity_history import VALID_ACTIVITIES, ActivitySegment
from ..fall_events import ConfirmableFallEvent, FINAL_STATUSES, STATUS_POSSIBLE_FALL
from .allocation import AllocationState, NamespaceBinding
from .errors import RecordProjectionError
from .identity import document_id_for
from .timestamps import format_naive_timestamp, validate_naive_timestamp_text

SCHEMA_VERSION = 1
MAX_SEGMENTS_PER_WINDOW = 499
SOURCE_LAYER = 'EFRPS_DECISION_LAYER'


@dataclass(frozen=True)
class ProjectedDocument:
    collection: str
    document_id: str
    data: dict

    @property
    def path_suffix(self) -> str:
        return f'{self.collection}/{self.document_id}'


@dataclass(frozen=True)
class WindowBundle:
    window: ProjectedDocument
    segments: tuple[ProjectedDocument, ...]

    @property
    def segment_count(self) -> int:
        return len(self.segments)


def _require_patient_binding(patient_id: str, observed: str, *, context: str) -> None:
    if observed != patient_id:
        raise RecordProjectionError(
            f'{context} patient_id {observed!r} does not match bound '
            f'Auth patient {patient_id!r}. Refusing to relabel.'
        )


def _reject_demo_clinical_id(patient_id: str) -> None:
    if str(patient_id).startswith('EFRPS_DEMO_'):
        raise RecordProjectionError(
            'Demo clinical ids cannot be projected as Auth patient records.'
        )


class PatientRecordProjector:
    """Project engine outputs for one synthetic emulator Patient Auth UID."""

    def __init__(self, binding: NamespaceBinding, *, allocation: AllocationState | None = None):
        _reject_demo_clinical_id(binding.patient_id)
        self.binding = binding
        self.allocation = allocation
        if allocation is not None and allocation.patient_id != binding.patient_id:
            raise RecordProjectionError('Allocation state patient mismatch.')

    @property
    def patient_id(self) -> str:
        return self.binding.patient_id

    @property
    def source_namespace(self) -> str:
        return self.binding.source_namespace

    def _identity_fields(self, source_record_key: str) -> tuple[str, dict]:
        document_id = document_id_for(self.source_namespace, source_record_key)
        return document_id, {
            'schemaVersion': SCHEMA_VERSION,
            'patientId': self.patient_id,
            'sourceNamespace': self.source_namespace,
            'sourceRecordKey': source_record_key,
        }

    def project_fall_event(self, event: ConfirmableFallEvent) -> ProjectedDocument:
        if not isinstance(event, ConfirmableFallEvent):
            raise RecordProjectionError('fall event must be ConfirmableFallEvent')
        event_id = str(event.event_id)
        if not event_id:
            raise RecordProjectionError('fall event_id is required')
        started_at = format_naive_timestamp(event.started_at)
        validate_naive_timestamp_text(started_at, field='startedAt')
        document_id, envelope = self._identity_fields(event_id)
        peak, count = event.peak_fall_probability, event.positive_window_count
        data = {
            **envelope,
            'runtimeEventId': event_id,
            'startedAt': started_at,
            'status': str(event.status),
            'peakFallProbability': None if peak is None else float(peak),
            'positiveWindowCount': None if count is None else int(count),
        }
        if event.status == STATUS_POSSIBLE_FALL:
            if event.resolved_at is not None or event.confirmation_result is not None:
                raise RecordProjectionError(
                    'POSSIBLE_FALL must not include resolution fields.'
                )
        elif event.status in FINAL_STATUSES:
            if event.resolved_at is None or event.confirmation_result is None:
                raise RecordProjectionError(
                    'Resolved fall events require resolved_at and confirmation_result.'
                )
            resolved_at = format_naive_timestamp(event.resolved_at)
            validate_naive_timestamp_text(resolved_at, field='resolvedAt')
            if event.resolved_at < event.started_at:
                raise RecordProjectionError('resolved_at cannot precede started_at.')
            data['resolvedAt'] = resolved_at
            data['confirmationResult'] = str(event.confirmation_result)
        else:
            raise RecordProjectionError(f'Unsupported fall status {event.status!r}.')
        return ProjectedDocument(
            collection='fallEvents',
            document_id=document_id,
            data=data,
        )

    def project_risk_snapshot(
        self,
        snapshot: Mapping[str, Any],
        *,
        sequence: int | None = None,
    ) -> ProjectedDocument:
        """Project ``calculate_risk`` output into a display snapshot document."""
        if not isinstance(snapshot, Mapping):
            raise RecordProjectionError('risk snapshot must be a mapping')
        observed = str(snapshot.get('patient_id', ''))
        _require_patient_binding(self.patient_id, observed, context='risk snapshot')
        calculated_at_raw = snapshot.get('calculated_at')
        if not isinstance(calculated_at_raw, str):
            raise RecordProjectionError('risk snapshot calculated_at must be a string')
        # Preserve engine isoformat text (including fractional seconds).
        calculated_at = validate_naive_timestamp_text(
            calculated_at_raw, field='calculatedAt'
        )
        risk = snapshot.get('risk')
        if not isinstance(risk, Mapping):
            raise RecordProjectionError('risk snapshot missing risk payload')
        if sequence is None:
            if self.allocation is None:
                raise RecordProjectionError(
                    'risk snapshot sequence is required when no allocation state is bound'
                )
            sequence = self.allocation.next_risk_sequence()
        if int(sequence) < 1:
            raise RecordProjectionError('risk sequence must be >= 1')
        # Keys must not assume timestamps alone are unique.
        source_record_key = f'risk|{calculated_at}|seq_{int(sequence):06d}'
        document_id, envelope = self._identity_fields(source_record_key)
        data: dict[str, Any] = {
            **envelope,
            'snapshotId': document_id,
            'calculatedAt': calculated_at,
            'risk': deepcopy(dict(risk)),
        }
        if 'mobility_inputs' in snapshot:
            data['mobility_inputs'] = deepcopy(snapshot['mobility_inputs'])
        if 'shuffling_inputs' in snapshot:
            data['shuffling_inputs'] = deepcopy(snapshot['shuffling_inputs'])
        if 'total_fall_events' in snapshot:
            data['total_fall_events'] = snapshot['total_fall_events']
        return ProjectedDocument(
            collection='riskSnapshots',
            document_id=document_id,
            data=data,
        )

    def project_activity_window(
        self,
        *,
        interval_start: datetime | str,
        interval_end: datetime | str,
        segments: Sequence[ActivitySegment],
    ) -> WindowBundle:
        if isinstance(interval_start, datetime):
            start_text = format_naive_timestamp(interval_start)
            start_dt = interval_start
        else:
            start_text = validate_naive_timestamp_text(
                str(interval_start), field='intervalStart'
            )
            from .timestamps import parse_naive_timestamp_text

            start_dt = parse_naive_timestamp_text(start_text, field='intervalStart')
        if isinstance(interval_end, datetime):
            end_text = format_naive_timestamp(interval_end)
            end_dt = interval_end
        else:
            end_text = validate_naive_timestamp_text(
                str(interval_end), field='intervalEnd'
            )
            from .timestamps import parse_naive_timestamp_text

            end_dt = parse_naive_timestamp_text(end_text, field='intervalEnd')
        if end_dt <= start_dt:
            raise RecordProjectionError('Window interval must have positive duration.')

        segs = list(segments)
        if len(segs) > MAX_SEGMENTS_PER_WINDOW:
            raise RecordProjectionError(
                f'Window has {len(segs)} segments; max is {MAX_SEGMENTS_PER_WINDOW}. '
                'Oversized input is rejected (never truncated).'
            )

        window_key = f'window|{start_text}|{end_text}'
        window_id, window_envelope = self._identity_fields(window_key)

        projected_segments: list[ProjectedDocument] = []
        logical_keys: set[str] = set()
        previous_end: Optional[datetime] = None
        for segment in segs:
            if not isinstance(segment, ActivitySegment):
                raise RecordProjectionError('segments must be ActivitySegment instances')
            if segment.activity not in VALID_ACTIVITIES:
                raise RecordProjectionError(f'Unsupported activity {segment.activity!r}')
            if segment.end_time <= segment.start_time:
                raise RecordProjectionError('Activity segment must have positive duration.')
            if segment.start_time < start_dt or segment.end_time > end_dt:
                raise RecordProjectionError(
                    'Segment is outside the window interval.'
                )
            if previous_end is not None and segment.start_time < previous_end:
                raise RecordProjectionError('Window segments overlap.')
            previous_end = segment.end_time
            seg_start = format_naive_timestamp(segment.start_time)
            seg_end = format_naive_timestamp(segment.end_time)
            validate_naive_timestamp_text(seg_start, field='startTime')
            validate_naive_timestamp_text(seg_end, field='endTime')
            source_record_key = f'{seg_start}|{seg_end}|{segment.activity}'
            if source_record_key in logical_keys:
                raise RecordProjectionError(
                    f'Duplicate segment logical identity {source_record_key!r}'
                )
            logical_keys.add(source_record_key)
            segment_id, seg_envelope = self._identity_fields(source_record_key)
            projected_segments.append(
                ProjectedDocument(
                    collection='activitySegments',
                    document_id=segment_id,
                    data={
                        **seg_envelope,
                        'segmentId': segment_id,
                        'windowId': window_id,
                        'startTime': seg_start,
                        'endTime': seg_end,
                        'activity': segment.activity,
                        'source': getattr(segment, 'source', None) or SOURCE_LAYER,
                    },
                )
            )

        window_doc = ProjectedDocument(
            collection='activityWindows',
            document_id=window_id,
            data={
                **window_envelope,
                'windowId': window_id,
                'finalized': True,
                'intervalStart': start_text,
                'intervalEnd': end_text,
                'segmentCount': len(projected_segments),
                'source': SOURCE_LAYER,
            },
        )
        return WindowBundle(window=window_doc, segments=tuple(projected_segments))

    def project_engine_falls(
        self, events: Iterable[ConfirmableFallEvent]
    ) -> list[ProjectedDocument]:
        return [self.project_fall_event(event) for event in events]
