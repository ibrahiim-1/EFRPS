"""Fall-response command contracts, clocks, journals, and durable workflow state.

Stage 1 (emulator-only). Patient clients may submit ``IM_OK`` / ``CALL_FOR_HELP``
commands. ``NO_RESPONSE`` is processor-generated only. Production response
duration is unresolved; arming requires an explicit test-only window.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import threading
import time
from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterator, Mapping, Optional, Protocol

from .errors import PublicationValidationError
from .validation import require_safe_patient_id

# Imported lazily in PublicationJournal validation to avoid cycles with alerts.

PATIENT_ACTIONS = frozenset({'IM_OK', 'CALL_FOR_HELP'})
PROCESSOR_ONLY_ACTION = 'NO_RESPONSE'
COMMAND_SCHEMA_VERSION = 1
WORKFLOW_VERSION = 1
JOURNAL_VERSION = 1
ENGINE_RECORD_VERSION = 1
RECEIPT_VERSION = 1
CLINICAL_EPSILON = timedelta(milliseconds=1)
# Labeled test default only — not a production contract value.
TEST_ONLY_DEFAULT_RESPONSE_WINDOW = timedelta(seconds=30)

OUTCOME_APPLIED = 'applied'
OUTCOME_NOOP_DUPLICATE = 'noop_duplicate'
OUTCOME_REJECTED_ALREADY_RESOLVED = 'rejected_already_resolved'
OUTCOME_REJECTED_CONFLICT = 'rejected_conflict'
OUTCOME_REJECTED_LATE = 'rejected_late'
OUTCOME_REJECTED_INVALID_TARGET = 'rejected_invalid_target'
OUTCOME_TIMEOUT_APPLIED = 'timeout_applied'
OUTCOME_TIMEOUT_NOOP_ALREADY_RESOLVED = 'timeout_noop_already_resolved'

WORKFLOW_ARMED = 'armed'
WORKFLOW_RESOLVED = 'resolved'

JOURNAL_DECIDED = 'decided'
JOURNAL_FALL_PUBLISHED = 'fall_published'
JOURNAL_RISK_PUBLISHED = 'risk_published'
JOURNAL_COMPLETED = 'completed'

JOURNAL_PHASE_ORDER = {
    JOURNAL_DECIDED: 0,
    JOURNAL_FALL_PUBLISHED: 1,
    JOURNAL_RISK_PUBLISHED: 2,
    JOURNAL_COMPLETED: 3,
}

DECISION_ADMISSION_CLOSED = 'admission_closed'
DECISION_SCHEMA_VERSION = 1

# Client-readable processor projections (no engine/journal payloads).
PROJECTION_SCHEMA_VERSION = 1
PROJECTION_STATUS_ARMED = 'armed'
PROJECTION_STATUS_PROCESSING = 'processing'
PROJECTION_STATUS_COMPLETED = 'completed'
PROJECTION_STATUS_ORDER = {
    PROJECTION_STATUS_ARMED: 0,
    PROJECTION_STATUS_PROCESSING: 1,
    PROJECTION_STATUS_COMPLETED: 2,
}

_SAFE_DOC_ID_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$')


def decision_fingerprint(journal: 'PublicationJournal') -> str:
    """Stable id for a durable resolution decision (not a version counter)."""
    return '|'.join(
        [
            journal.fall_document_id,
            journal.action,
            journal.clinical_resolved_at,
            journal.risk_document_id,
            str(journal.winning_command_id or ''),
        ]
    )


class WorkflowClock(Protocol):
    def now(self) -> datetime:
        ...


@dataclass
class SystemUtcClock:
    """Wall-clock UTC for emulator demos (injectable in tests)."""

    def now(self) -> datetime:
        return datetime.now(timezone.utc)


@dataclass
class FixedClock:
    """Injectable clock for deterministic tests."""

    current: datetime

    def now(self) -> datetime:
        return self.current

    def advance(self, delta: timedelta) -> datetime:
        self.current = self.current + delta
        return self.current


def require_safe_document_id(document_id: str, *, field: str = 'document_id') -> str:
    document_id = str(document_id or '').strip()
    if not document_id:
        raise PublicationValidationError(f'{field} is required.')
    if '/' in document_id or '\\' in document_id or '..' in document_id:
        raise PublicationValidationError(f'{field} contains unsafe path characters.')
    if not (
        _SAFE_DOC_ID_RE.fullmatch(document_id)
        or re.fullmatch(r'[a-f0-9]{64}', document_id)
    ):
        raise PublicationValidationError(
            f'{field} is not a safe path component: {document_id!r}'
        )
    return document_id


def require_response_window(response_window: timedelta | None) -> timedelta:
    """Require an explicit window. Production default remains unresolved."""
    if response_window is None:
        raise PublicationValidationError(
            'response_window is required. No production confirmation duration '
            'is established; pass an explicit test-only timedelta.'
        )
    if not isinstance(response_window, timedelta):
        raise PublicationValidationError('response_window must be a timedelta.')
    if response_window.total_seconds() <= 0:
        raise PublicationValidationError('response_window must be positive.')
    return response_window


def validate_patient_command_payload(
    data: Mapping[str, Any],
    *,
    expected_patient_id: str | None = None,
    expected_command_id: str | None = None,
) -> dict[str, Any]:
    """Validate exact client command fields (before or after Firestore write)."""
    if not isinstance(data, Mapping):
        raise PublicationValidationError('command payload must be a mapping.')
    allowed = {
        'schemaVersion',
        'commandId',
        'patientId',
        'fallDocumentId',
        'action',
        'submittedAt',
    }
    keys = set(data.keys())
    if keys != allowed:
        raise PublicationValidationError(
            f'command fields must be exactly {sorted(allowed)}; got {sorted(keys)}.'
        )
    if int(data['schemaVersion']) != COMMAND_SCHEMA_VERSION:
        raise PublicationValidationError('schemaVersion must be 1.')
    command_id = require_safe_document_id(
        str(data['commandId'] or ''), field='commandId'
    )
    patient_id = require_safe_patient_id(str(data['patientId'] or ''))
    fall_document_id = require_safe_document_id(
        str(data['fallDocumentId'] or ''), field='fallDocumentId'
    )
    action = str(data['action'] or '').upper()
    if action not in PATIENT_ACTIONS:
        raise PublicationValidationError(
            'action must be IM_OK or CALL_FOR_HELP (NO_RESPONSE is processor-only).'
        )
    submitted = data['submittedAt']
    if submitted is None or submitted == '':
        raise PublicationValidationError('submittedAt is required.')
    if expected_patient_id is not None and patient_id != expected_patient_id:
        raise PublicationValidationError(
            'command patientId must match path patient id.'
        )
    if expected_command_id is not None and command_id != expected_command_id:
        raise PublicationValidationError(
            'command commandId must match path command id.'
        )
    return {
        'schemaVersion': COMMAND_SCHEMA_VERSION,
        'commandId': command_id,
        'patientId': patient_id,
        'fallDocumentId': fall_document_id,
        'action': action,
        'submittedAt': submitted,
    }


def parse_workflow_timestamp(value: Any) -> datetime:
    if isinstance(value, datetime):
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)
    text = str(value or '').strip()
    if not text:
        raise PublicationValidationError('timestamp is required.')
    if text.endswith('Z'):
        text = text[:-1] + '+00:00'
    parsed = datetime.fromisoformat(text)
    if parsed.tzinfo is None:
        return parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc)


def format_workflow_timestamp(value: datetime) -> str:
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    else:
        value = value.astimezone(timezone.utc)
    return value.strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z'


def parse_clinical_naive(value: str) -> datetime:
    text = str(value or '').strip()
    if not text:
        raise PublicationValidationError('clinical timestamp is required.')
    parsed = datetime.fromisoformat(text)
    if parsed.tzinfo is not None:
        raise PublicationValidationError(
            'clinical timestamps must be naive (no timezone offset).'
        )
    return parsed


def clinical_resolved_at(
    *,
    started_at: datetime,
    armed_at: datetime,
    workflow_now: datetime,
) -> datetime:
    """Map workflow elapsed time onto the clinical occurrence clock."""
    if started_at.tzinfo is not None:
        raise PublicationValidationError('started_at must be naive clinical time.')
    elapsed = workflow_now - armed_at
    if elapsed < CLINICAL_EPSILON:
        elapsed = CLINICAL_EPSILON
    return started_at + elapsed


def command_is_timely(
    *,
    submitted_at: datetime,
    deadline_at: datetime,
) -> bool:
    """Exact deadline equality is timely: submittedAt <= deadlineAt."""
    return submitted_at <= deadline_at


@dataclass(frozen=True)
class TimelyCommand:
    command_id: str
    action: str
    submitted_at: datetime
    fall_document_id: str
    patient_id: str


def select_winning_timely_command(
    commands: list[TimelyCommand],
) -> TimelyCommand | None:
    """Deterministic winner: earliest submittedAt, then commandId ascending."""
    if not commands:
        return None
    ordered = sorted(
        commands,
        key=lambda item: (item.submitted_at, item.command_id),
    )
    return ordered[0]


@dataclass
class FallResponseWorkflow:
    version: int
    patient_id: str
    fall_document_id: str
    runtime_event_id: str
    source_namespace: str
    source_record_key: str
    install_id: str
    allocation_epoch: str
    clinical_started_at: str
    peak_fall_probability: float | None
    positive_window_count: int | None
    armed_at: str
    deadline_at: str
    response_window_seconds: float
    status: str
    applied_command_id: str | None = None
    applied_action: str | None = None
    outcome: str | None = None
    clinical_resolved_at: str | None = None
    risk_document_id: str | None = None
    engine_version_at_arm: int | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            'version': self.version,
            'patient_id': self.patient_id,
            'fall_document_id': self.fall_document_id,
            'runtime_event_id': self.runtime_event_id,
            'source_namespace': self.source_namespace,
            'source_record_key': self.source_record_key,
            'install_id': self.install_id,
            'allocation_epoch': self.allocation_epoch,
            'clinical_started_at': self.clinical_started_at,
            'peak_fall_probability': self.peak_fall_probability,
            'positive_window_count': self.positive_window_count,
            'armed_at': self.armed_at,
            'deadline_at': self.deadline_at,
            'response_window_seconds': self.response_window_seconds,
            'status': self.status,
            'applied_command_id': self.applied_command_id,
            'applied_action': self.applied_action,
            'outcome': self.outcome,
            'clinical_resolved_at': self.clinical_resolved_at,
            'risk_document_id': self.risk_document_id,
            'engine_version_at_arm': self.engine_version_at_arm,
        }

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> 'FallResponseWorkflow':
        version = int(data['version'])
        if version != WORKFLOW_VERSION:
            raise PublicationValidationError(
                f'Unsupported workflow version {version}; expected {WORKFLOW_VERSION}.'
            )
        return cls(
            version=version,
            patient_id=require_safe_patient_id(str(data['patient_id'])),
            fall_document_id=require_safe_document_id(
                str(data['fall_document_id']), field='fall_document_id'
            ),
            runtime_event_id=str(data['runtime_event_id']),
            source_namespace=str(data['source_namespace']),
            source_record_key=str(data['source_record_key']),
            install_id=str(data['install_id']),
            allocation_epoch=str(data['allocation_epoch']),
            clinical_started_at=str(data['clinical_started_at']),
            peak_fall_probability=None if data['peak_fall_probability'] is None else float(data['peak_fall_probability']),
            positive_window_count=None if data['positive_window_count'] is None else int(data['positive_window_count']),
            armed_at=str(data['armed_at']),
            deadline_at=str(data['deadline_at']),
            response_window_seconds=float(data['response_window_seconds']),
            status=str(data['status']),
            applied_command_id=data.get('applied_command_id'),
            applied_action=data.get('applied_action'),
            outcome=data.get('outcome'),
            clinical_resolved_at=data.get('clinical_resolved_at'),
            risk_document_id=data.get('risk_document_id'),
            engine_version_at_arm=data.get('engine_version_at_arm'),
        )


@dataclass
class PublicationJournal:
    """Durable decision + publication plan. Restart resumes without reminting."""

    version: int
    patient_id: str
    fall_document_id: str
    action: str
    winning_command_id: str | None
    clinical_resolved_at: str
    risk_document_id: str
    risk_sequence: int
    source_namespace: str
    fall_payload: dict[str, Any]
    risk_payload: dict[str, Any]
    engine_state_after: dict[str, Any]
    engine_version_before: int
    engine_version_after: int
    outcome: str
    phase: str
    expected_fall_version: str | None = None
    # Client projections published after journal completion (recoverable).
    projections_published: bool = False
    # Caretaker emergency alert publication (separate from clinical workflow).
    # Recipient / skip is locked before alerts_published becomes true.
    alerts_published: bool = False
    alert_publication_status: str | None = None
    alert_link_id: str | None = None
    alert_caretaker_id: str | None = None
    # Locked operational timestamp for created alerts (fixed-precision UTC).
    alert_created_at: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            'version': self.version,
            'patient_id': self.patient_id,
            'fall_document_id': self.fall_document_id,
            'action': self.action,
            'winning_command_id': self.winning_command_id,
            'clinical_resolved_at': self.clinical_resolved_at,
            'risk_document_id': self.risk_document_id,
            'risk_sequence': self.risk_sequence,
            'source_namespace': self.source_namespace,
            'fall_payload': deepcopy(self.fall_payload),
            'risk_payload': deepcopy(self.risk_payload),
            'engine_state_after': deepcopy(self.engine_state_after),
            'engine_version_before': self.engine_version_before,
            'engine_version_after': self.engine_version_after,
            'outcome': self.outcome,
            'phase': self.phase,
            'expected_fall_version': self.expected_fall_version,
            'projections_published': bool(self.projections_published),
            'alerts_published': bool(self.alerts_published),
            'alert_publication_status': self.alert_publication_status,
            'alert_link_id': self.alert_link_id,
            'alert_caretaker_id': self.alert_caretaker_id,
            'alert_created_at': self.alert_created_at,
        }

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> 'PublicationJournal':
        from .caretaker_emergency_alerts import validate_alert_publication_fields

        if 'projections_published' in data and not isinstance(
            data.get('projections_published'), bool
        ):
            raise PublicationValidationError(
                'projections_published must be a boolean when present.'
            )
        if 'alerts_published' in data and not isinstance(
            data.get('alerts_published'), bool
        ):
            raise PublicationValidationError(
                'alerts_published must be a boolean when present.'
            )
        alerts_published = bool(data.get('alerts_published', False))
        projections_published = bool(data.get('projections_published', False))
        validate_alert_publication_fields(
            alerts_published=alerts_published,
            alert_publication_status=data.get('alert_publication_status'),
            alert_link_id=data.get('alert_link_id'),
            alert_caretaker_id=data.get('alert_caretaker_id'),
            alert_created_at=data.get('alert_created_at'),
        )
        return cls(
            version=int(data['version']),
            patient_id=require_safe_patient_id(str(data['patient_id'])),
            fall_document_id=require_safe_document_id(
                str(data['fall_document_id']), field='fall_document_id'
            ),
            action=str(data['action']),
            winning_command_id=data.get('winning_command_id'),
            clinical_resolved_at=str(data['clinical_resolved_at']),
            risk_document_id=str(data['risk_document_id']),
            risk_sequence=int(data['risk_sequence']),
            source_namespace=str(data['source_namespace']),
            fall_payload=deepcopy(data['fall_payload']),
            risk_payload=deepcopy(data['risk_payload']),
            engine_state_after=deepcopy(data['engine_state_after']),
            engine_version_before=int(data['engine_version_before']),
            engine_version_after=int(data['engine_version_after']),
            outcome=str(data['outcome']),
            phase=str(data['phase']),
            expected_fall_version=data.get('expected_fall_version'),
            projections_published=projections_published,
            alerts_published=alerts_published,
            alert_publication_status=data.get('alert_publication_status'),
            alert_link_id=data.get('alert_link_id'),
            alert_caretaker_id=data.get('alert_caretaker_id'),
            alert_created_at=data.get('alert_created_at'),
        )


@dataclass
class ProcessorReceipt:
    """Processor outcome separate from immutable client command payloads."""

    version: int
    patient_id: str
    fall_document_id: str
    command_id: str | None
    action: str
    outcome: str
    clinical_resolved_at: str
    risk_document_id: str
    winning_command_id: str | None
    detail: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            'version': self.version,
            'patient_id': self.patient_id,
            'fall_document_id': self.fall_document_id,
            'command_id': self.command_id,
            'action': self.action,
            'outcome': self.outcome,
            'clinical_resolved_at': self.clinical_resolved_at,
            'risk_document_id': self.risk_document_id,
            'winning_command_id': self.winning_command_id,
            'detail': self.detail,
        }

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> 'ProcessorReceipt':
        return cls(
            version=int(data['version']),
            patient_id=require_safe_patient_id(str(data['patient_id'])),
            fall_document_id=str(data['fall_document_id']),
            command_id=data.get('command_id'),
            action=str(data['action']),
            outcome=str(data['outcome']),
            clinical_resolved_at=str(data['clinical_resolved_at']),
            risk_document_id=str(data['risk_document_id']),
            winning_command_id=data.get('winning_command_id'),
            detail=data.get('detail'),
        )


@dataclass
class EventBinding:
    """Namespace/document-qualified identity for one fall in patient history."""

    fall_document_id: str
    runtime_event_id: str
    source_namespace: str
    source_record_key: str

    def to_dict(self) -> dict[str, str]:
        return {
            'fall_document_id': self.fall_document_id,
            'runtime_event_id': self.runtime_event_id,
            'source_namespace': self.source_namespace,
            'source_record_key': self.source_record_key,
        }

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> 'EventBinding':
        return cls(
            fall_document_id=require_safe_document_id(
                str(data['fall_document_id']), field='fall_document_id'
            ),
            runtime_event_id=str(data['runtime_event_id']),
            source_namespace=str(data['source_namespace']),
            source_record_key=str(data['source_record_key']),
        )


@dataclass
class PatientEngineRecord:
    """Versioned authoritative patient engine + bindings + applied decisions.

    Engine ``fall_events[].event_id`` values are durable ``fall_document_id``
    keys (unique across epochs). Published runtimeEventId / sourceRecordKey
    remain the clinical ids from ``event_bindings``. Risk formulas are unchanged.
    """

    version: int
    patient_id: str
    engine_state: dict[str, Any]
    namespace_risk_sequences: dict[str, int] = field(default_factory=dict)
    event_bindings: list[EventBinding] = field(default_factory=list)
    applied_decision_ids: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            'version': self.version,
            'patient_id': self.patient_id,
            'engine_state': deepcopy(self.engine_state),
            'namespace_risk_sequences': dict(self.namespace_risk_sequences),
            'event_bindings': [b.to_dict() for b in self.event_bindings],
            'applied_decision_ids': list(self.applied_decision_ids),
        }

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> 'PatientEngineRecord':
        return cls(
            version=int(data['version']),
            patient_id=require_safe_patient_id(str(data['patient_id'])),
            engine_state=deepcopy(data['engine_state']),
            namespace_risk_sequences={
                str(k): int(v)
                for k, v in (data.get('namespace_risk_sequences') or {}).items()
            },
            event_bindings=[
                EventBinding.from_dict(item)
                for item in (data.get('event_bindings') or [])
            ],
            applied_decision_ids=[
                str(item) for item in (data.get('applied_decision_ids') or [])
            ],
        )


def _unique_tmp_path(path: Path) -> Path:
    return path.with_suffix(f'.{os.getpid()}.{secrets.token_hex(6)}.tmp')


def _atomic_write_json(path: Path, payload: Mapping[str, Any]) -> None:
    """Write via unique temp + replace so readers never see partial JSON."""
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(dict(payload), indent=2, sort_keys=True) + '\n'
    tmp = _unique_tmp_path(path)
    try:
        tmp.write_text(text, encoding='utf-8')
        os.replace(tmp, path)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


@contextmanager
def _exclusive_path_lock(lock_path: Path, *, timeout_s: float = 30.0) -> Iterator[None]:
    """Single-host exclusive lock (Windows msvcrt / POSIX fcntl).

    The OS releases the lock if the holding process terminates, so a crashed
    processor does not permanently block the patient.
    """
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(str(lock_path), os.O_RDWR | os.O_CREAT)
    deadline = time.monotonic() + timeout_s
    locked = False
    try:
        while True:
            try:
                if os.name == 'nt':
                    import msvcrt

                    msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
                else:
                    import fcntl

                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                locked = True
                break
            except OSError:
                if time.monotonic() >= deadline:
                    raise PublicationValidationError(
                        f'Timed out acquiring lock {lock_path}.'
                    )
                time.sleep(0.01)
        yield
    finally:
        if locked:
            try:
                if os.name == 'nt':
                    import msvcrt

                    msvcrt.locking(fd, msvcrt.LK_UNLCK, 1)
                else:
                    import fcntl

                    fcntl.flock(fd, fcntl.LOCK_UN)
            except OSError:
                pass
        os.close(fd)


_PROCESS_THREAD_LOCKS: dict[str, threading.Lock] = {}
_PROCESS_THREAD_LOCKS_GUARD = threading.Lock()


def _process_thread_lock(lock_path: Path) -> threading.Lock:
    """Same-process mutex for a lock path (Windows file locks are per-process)."""
    key = str(lock_path.resolve())
    with _PROCESS_THREAD_LOCKS_GUARD:
        lock = _PROCESS_THREAD_LOCKS.get(key)
        if lock is None:
            lock = threading.Lock()
            _PROCESS_THREAD_LOCKS[key] = lock
        return lock


class PatientOperationLock:
    """Cross-process, per-patient operation lock with same-thread reentry.

    Serializes recover → decide → publish → complete for one patient on one
    host. Different patients use different lock files and may run in parallel.
    Nested calls from the same thread (e.g. arm → resume_outstanding) reenter
    without deadlock. Same-process threads share a mutex because OS file locks
    do not reliably exclude sibling threads; crashed holders release the OS lock.
    """

    def __init__(self, lock_path: str | Path, *, timeout_s: float = 120.0):
        self.lock_path = Path(lock_path)
        self.timeout_s = float(timeout_s)
        self._local = threading.local()

    @contextmanager
    def hold(self) -> Iterator[None]:
        depth = int(getattr(self._local, 'depth', 0) or 0)
        if depth > 0:
            self._local.depth = depth + 1
            try:
                yield
            finally:
                self._local.depth = depth
            return
        self.lock_path.parent.mkdir(parents=True, exist_ok=True)
        thread_lock = _process_thread_lock(self.lock_path)
        deadline = time.monotonic() + self.timeout_s
        while not thread_lock.acquire(blocking=False):
            if time.monotonic() >= deadline:
                raise PublicationValidationError(
                    f'Timed out acquiring thread lock {self.lock_path}.'
                )
            time.sleep(0.01)
        try:
            remaining = max(0.01, deadline - time.monotonic())
            with _exclusive_path_lock(self.lock_path, timeout_s=remaining):
                self._local.depth = 1
                try:
                    yield
                finally:
                    self._local.depth = 0
        finally:
            thread_lock.release()


class FallResponseWorkflowStore:
    """Local durable workflow state. Restart must not reset the deadline."""

    def __init__(self, path: str | Path):
        self.path = Path(path)

    def load(self) -> Optional[FallResponseWorkflow]:
        if not self.path.is_file():
            return None
        try:
            data = json.loads(self.path.read_text(encoding='utf-8'))
        except json.JSONDecodeError as exc:
            raise PublicationValidationError(
                f'Corrupt workflow file {self.path}: {exc}'
            ) from exc
        data.pop('engine_state', None)
        return FallResponseWorkflow.from_dict(data)

    def save(self, workflow: FallResponseWorkflow) -> None:
        _atomic_write_json(self.path, workflow.to_dict())


def _require_bool_flag(value: Any, *, field: str) -> bool:
    """Reject non-bool flag values before any coercion (e.g. string \"false\")."""
    if not isinstance(value, bool):
        raise PublicationValidationError(f'{field} must be a boolean.')
    return value


def _validate_incoming_journal_flags(journal: PublicationJournal) -> None:
    """Validate flag types and alert-field consistency before create/save mutate."""
    from .caretaker_emergency_alerts import validate_alert_publication_fields

    _require_bool_flag(journal.projections_published, field='projections_published')
    _require_bool_flag(journal.alerts_published, field='alerts_published')
    validate_alert_publication_fields(
        alerts_published=journal.alerts_published,
        alert_publication_status=journal.alert_publication_status,
        alert_link_id=journal.alert_link_id,
        alert_caretaker_id=journal.alert_caretaker_id,
        alert_created_at=journal.alert_created_at,
    )


def _reject_conflicting_journal_alert_save(
    current: PublicationJournal, journal: PublicationJournal
) -> None:
    """Reject stale/conflicting alert binding updates without mutating storage."""
    # Incoming flags/bindings must already be type-safe (save entry validates).
    # Decision identity must remain stable on same-phase repairs.
    if (
        current.patient_id != journal.patient_id
        or current.fall_document_id != journal.fall_document_id
        or current.action != journal.action
        or current.winning_command_id != journal.winning_command_id
        or current.clinical_resolved_at != journal.clinical_resolved_at
        or current.risk_document_id != journal.risk_document_id
        or current.outcome != journal.outcome
    ):
        raise PublicationValidationError(
            'Refusing same-phase journal save that changes decision identity.'
        )
    if current.alert_publication_status is None:
        return
    # Locked bindings are immutable; identical retries are allowed.
    if (
        journal.alert_publication_status is not None
        and journal.alert_publication_status != current.alert_publication_status
    ):
        raise PublicationValidationError(
            'Refusing alert_publication_status change after lock.'
        )
    if (
        journal.alert_link_id is not None
        and journal.alert_link_id != current.alert_link_id
    ):
        raise PublicationValidationError(
            'Refusing alert_link_id change after lock.'
        )
    if (
        journal.alert_caretaker_id is not None
        and journal.alert_caretaker_id != current.alert_caretaker_id
    ):
        raise PublicationValidationError(
            'Refusing alert_caretaker_id change after lock.'
        )
    if (
        journal.alert_created_at is not None
        and journal.alert_created_at != current.alert_created_at
    ):
        raise PublicationValidationError(
            'Refusing alert_created_at change after lock.'
        )
    if current.alerts_published and not journal.alerts_published:
        raise PublicationValidationError(
            'Refusing to clear alerts_published once set.'
        )


class PublicationJournalStore:
    """Create-once journal with atomic publish and monotonic phase updates."""

    def __init__(self, path: str | Path):
        self.path = Path(path)
        self.lock_path = self.path.with_suffix(self.path.suffix + '.lock')

    def load(self) -> Optional[PublicationJournal]:
        if not self.path.is_file():
            return None
        try:
            raw = self.path.read_text(encoding='utf-8')
            data = json.loads(raw)
        except json.JSONDecodeError as exc:
            raise PublicationValidationError(
                f'Corrupt publication journal {self.path}: {exc}. '
                'Refusing to delete or mark completed.'
            ) from exc
        return PublicationJournal.from_dict(data)

    def try_create(self, journal: PublicationJournal) -> PublicationJournal:
        """Atomically publish a complete journal file; first writer wins."""
        _validate_incoming_journal_flags(journal)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with _exclusive_path_lock(self.lock_path):
            existing = self.load()
            if existing is not None:
                return existing
            tmp = _unique_tmp_path(self.path)
            payload = json.dumps(journal.to_dict(), indent=2, sort_keys=True) + '\n'
            tmp.write_text(payload, encoding='utf-8')
            try:
                # O_EXCL create of final name, then replace contents via os.replace
                # from a fully-written temp so readers never see a partial final.
                flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
                try:
                    fd = os.open(self.path, flags)
                except FileExistsError:
                    tmp.unlink(missing_ok=True)
                    loaded = self.load()
                    if loaded is None:
                        raise PublicationValidationError(
                            'Journal path exists but could not be loaded.'
                        )
                    return loaded
                os.close(fd)
                os.replace(tmp, self.path)
            except Exception:
                tmp.unlink(missing_ok=True)
                if self.path.is_file() and self.path.stat().st_size == 0:
                    # Empty exclusive placeholder without payload — not completed.
                    raise PublicationValidationError(
                        f'Interrupted journal create left empty file at {self.path}.'
                    )
                raise
            return journal

    def save(self, journal: PublicationJournal) -> None:
        """Advance phase monotonically under lock."""
        _validate_incoming_journal_flags(journal)
        with _exclusive_path_lock(self.lock_path):
            current = self.load()
            if current is None:
                raise PublicationValidationError(
                    'Cannot update missing publication journal.'
                )
            cur_ord = JOURNAL_PHASE_ORDER.get(current.phase)
            new_ord = JOURNAL_PHASE_ORDER.get(journal.phase)
            if cur_ord is None or new_ord is None:
                raise PublicationValidationError(
                    f'Unknown journal phase transition {current.phase!r} -> '
                    f'{journal.phase!r}.'
                )
            if new_ord < cur_ord:
                raise PublicationValidationError(
                    f'Refusing non-monotonic journal phase {current.phase!r} -> '
                    f'{journal.phase!r}.'
                )
            if new_ord == cur_ord:
                # Same phase: repair projection / alert flags after interrupt.
                if current.phase != JOURNAL_COMPLETED:
                    return
                _reject_conflicting_journal_alert_save(current, journal)

                changed = False
                if journal.projections_published and not current.projections_published:
                    current.projections_published = True
                    changed = True
                # Lock recipient/skip once; never replace an existing lock.
                if (
                    journal.alert_publication_status is not None
                    and current.alert_publication_status is None
                ):
                    current.alert_publication_status = journal.alert_publication_status
                    current.alert_link_id = journal.alert_link_id
                    current.alert_caretaker_id = journal.alert_caretaker_id
                    current.alert_created_at = journal.alert_created_at
                    changed = True
                if journal.alerts_published and not current.alerts_published:
                    if current.alert_publication_status is None:
                        raise PublicationValidationError(
                            'Cannot set alerts_published without a locked '
                            'alert_publication_status.'
                        )
                    current.alerts_published = True
                    changed = True
                if changed:
                    _atomic_write_json(self.path, current.to_dict())
                return
            # Identity of the decision must not change across phases.
            if decision_fingerprint(current) != decision_fingerprint(
                PublicationJournal(
                    version=journal.version,
                    patient_id=journal.patient_id,
                    fall_document_id=journal.fall_document_id,
                    action=journal.action,
                    winning_command_id=journal.winning_command_id,
                    clinical_resolved_at=journal.clinical_resolved_at,
                    risk_document_id=journal.risk_document_id,
                    risk_sequence=journal.risk_sequence,
                    source_namespace=journal.source_namespace,
                    fall_payload=journal.fall_payload,
                    risk_payload=journal.risk_payload,
                    engine_state_after=journal.engine_state_after,
                    engine_version_before=journal.engine_version_before,
                    engine_version_after=journal.engine_version_after,
                    outcome=journal.outcome,
                    phase=current.phase,
                    expected_fall_version=journal.expected_fall_version,
                )
            ):
                # Compare core decision fields directly.
                if (
                    current.action != journal.action
                    or current.winning_command_id != journal.winning_command_id
                    or current.clinical_resolved_at != journal.clinical_resolved_at
                    or current.risk_document_id != journal.risk_document_id
                ):
                    raise PublicationValidationError(
                        'Journal decision identity changed during phase update.'
                    )
            _atomic_write_json(self.path, journal.to_dict())


class PatientEngineStore:
    """Locked load/CAS for single-host emulator serialization."""

    def __init__(self, path: str | Path):
        self.path = Path(path)
        self.lock_path = self.path.with_suffix(self.path.suffix + '.lock')

    def load(self) -> Optional[PatientEngineRecord]:
        if not self.path.is_file():
            return None
        try:
            return PatientEngineRecord.from_dict(
                json.loads(self.path.read_text(encoding='utf-8'))
            )
        except json.JSONDecodeError as exc:
            raise PublicationValidationError(
                f'Corrupt patient engine file {self.path}: {exc}'
            ) from exc

    def save(self, record: PatientEngineRecord) -> None:
        with _exclusive_path_lock(self.lock_path):
            _atomic_write_json(self.path, record.to_dict())

    def save_if_version(
        self, record: PatientEngineRecord, *, expected_version: int
    ) -> bool:
        """Atomic compare-and-swap under exclusive lock."""
        with _exclusive_path_lock(self.lock_path):
            current = self.load()
            if current is None:
                if expected_version != 0:
                    return False
            elif current.version != expected_version:
                return False
            _atomic_write_json(self.path, record.to_dict())
            return True

    def apply_decision(
        self,
        *,
        expected_version: int,
        next_record: PatientEngineRecord,
        decision_id: str,
        require_event_final: tuple[str, str],
    ) -> bool:
        """CAS-apply a journal decision; record durable decision id.

        ``require_event_final`` is ``(fall_document_id, confirmation_result)``.
        """
        with _exclusive_path_lock(self.lock_path):
            current = self.load()
            if current is not None and decision_id in current.applied_decision_ids:
                # This exact decision was already applied.
                return True
            if current is None:
                if expected_version != 0:
                    return False
            elif current.version != expected_version:
                return False
            fall_doc_id, confirmation = require_event_final
            events = next_record.engine_state.get('fall_events') or []
            matched = [
                e
                for e in events
                if str(e.get('event_id')) == fall_doc_id
                and str(e.get('confirmation_result')) == confirmation
            ]
            if len(matched) != 1:
                raise PublicationValidationError(
                    'Refusing to complete journal: resolution absent from '
                    'authoritative engine history.'
                )
            if decision_id not in next_record.applied_decision_ids:
                next_record.applied_decision_ids = list(
                    next_record.applied_decision_ids
                ) + [decision_id]
            _atomic_write_json(self.path, next_record.to_dict())
            return True


class ProcessorReceiptStore:
    def __init__(self, directory: str | Path):
        self.directory = Path(directory)

    def path_for(
        self, *, fall_document_id: str, command_id: str | None, action: str
    ) -> Path:
        if command_id:
            name = f'cmd_{command_id}.json'
        else:
            name = f'timeout_{fall_document_id}_{action}.json'
        return self.directory / name

    def save(self, receipt: ProcessorReceipt) -> None:
        path = self.path_for(
            fall_document_id=receipt.fall_document_id,
            command_id=receipt.command_id,
            action=receipt.action,
        )
        _atomic_write_json(path, receipt.to_dict())

    def load_for(
        self, *, fall_document_id: str, command_id: str | None, action: str
    ) -> Optional[ProcessorReceipt]:
        path = self.path_for(
            fall_document_id=fall_document_id,
            command_id=command_id,
            action=action,
        )
        if not path.is_file():
            return None
        return ProcessorReceipt.from_dict(
            json.loads(path.read_text(encoding='utf-8'))
        )

    def load_winner_for_fall(
        self, fall_document_id: str
    ) -> Optional[ProcessorReceipt]:
        if not self.directory.is_dir():
            return None
        for path in sorted(self.directory.glob('*.json')):
            receipt = ProcessorReceipt.from_dict(
                json.loads(path.read_text(encoding='utf-8'))
            )
            if (
                receipt.fall_document_id == fall_document_id
                and receipt.outcome
                in {OUTCOME_APPLIED, OUTCOME_TIMEOUT_APPLIED, OUTCOME_NOOP_DUPLICATE}
            ):
                return receipt
        return None


def command_path(patient_id: str, command_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    command_id = require_safe_document_id(command_id, field='commandId')
    return f'patients/{patient_id}/fallResponseCommands/{command_id}'


def commands_collection_path(patient_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    return f'patients/{patient_id}/fallResponseCommands'


def decision_path(patient_id: str, fall_document_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return f'patients/{patient_id}/fallResponseDecisions/{fall_document_id}'


def fall_path(patient_id: str, fall_document_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return f'patients/{patient_id}/fallEvents/{fall_document_id}'


def workflow_projection_path(patient_id: str, fall_document_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return f'patients/{patient_id}/fallResponseWorkflows/{fall_document_id}'


def receipt_projection_path(patient_id: str, receipt_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    receipt_id = require_safe_document_id(receipt_id, field='receiptId')
    return f'patients/{patient_id}/fallResponseReceipts/{receipt_id}'


def timeout_receipt_id(fall_document_id: str) -> str:
    fall_document_id = require_safe_document_id(
        fall_document_id, field='fallDocumentId'
    )
    return f'timeout_{fall_document_id}'


def workflows_collection_path(patient_id: str) -> str:
    return f'patients/{require_safe_patient_id(patient_id)}/fallResponseWorkflows'


def receipts_collection_path(patient_id: str) -> str:
    return f'patients/{require_safe_patient_id(patient_id)}/fallResponseReceipts'
