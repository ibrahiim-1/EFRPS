"""Storage interface and in-memory test-harness transport.

``InMemoryRecordStorage`` is a **test harness**, not a deployed ingestion
service. It models versioned conditional/transactional publication semantics.
"""

from __future__ import annotations

from copy import deepcopy
from dataclasses import dataclass
from typing import Callable, Optional, Protocol


@dataclass(frozen=True)
class StoredDocument:
    """Document body plus the storage version observed at read time."""

    data: dict
    version: str


@dataclass(frozen=True)
class WriteOp:
    """One document write inside an atomic batch.

    Server-side (or harness-equivalent) preconditions:
    - ``require_absent`` → require that the document does not exist
    - ``expected_version`` → update only if the live version still matches the
      version observed when the publisher validated the read
    - ``merge_fields`` → versioned top-level partial update; omitted fields
      retain their stored values/types rather than being re-encoded
    - ``verify_only`` → check the precondition without changing the document
    """

    path: str
    data: dict
    require_absent: bool = False
    expected_version: Optional[str] = None
    merge_fields: Optional[tuple[str, ...]] = None
    verify_only: bool = False

    def validate_merge(self) -> None:
        if self.verify_only and (self.data or self.merge_fields is not None):
            raise ValueError('A verification cannot include update fields')
        if self.merge_fields is not None and (
            self.require_absent or self.expected_version is None or not self.merge_fields
            or set(self.merge_fields) != set(self.data)
            or any(not isinstance(field, str) or not field.isidentifier() for field in self.merge_fields)
        ):
            raise ValueError('Masked writes require exact top-level fields and an observed version.')


class RecordStorage(Protocol):
    def patient_session_preparations(self) -> list[tuple[str, StoredDocument]]:
        """Bounded local demo worker queue, at most 20 Patient owners."""
        ...

    def search_caretaker_directory(self, prefix: str) -> list[tuple[str, StoredDocument]]:
        """At most 20 active opted-in entries matching a normalized name prefix."""
        ...

    def active_caretaker_relationships(self, caretaker_id: str) -> list[tuple[str, StoredDocument]]:
        """At most 20 active relationship candidates for this caretaker."""
        ...

    def pending_caretaker_link_requests(self, caretaker_id: str) -> list[tuple[str, StoredDocument]]:
        """At most 20 pending requests addressed to this caretaker."""
        ...

    def pending_caretaker_unlink_requests(self, caretaker_id: str) -> list[tuple[str, StoredDocument]]:
        """At most 20 pending unlink requests addressed to this caretaker."""
        ...

    def patient_emergency_candidates(self, patient_id: str) -> list[tuple[str, StoredDocument]]:
        """Newest 20 completed workflow candidates in one patient's collection."""
        ...

    def hospital_run_candidates(self, hospital_id: str | None) -> list[tuple[str, StoredDocument]]:
        """At most 20 run candidates; hospital queries filter current assignment."""
        ...

    def recent_emergency_alerts(self, caretaker_id: str) -> list[tuple[str, StoredDocument]]:
        """Newest 20 owner-filtered alert candidates, with full relative paths."""
        ...

    def get(self, path: str) -> Optional[StoredDocument]:
        ...

    def commit(self, ops: list[WriteOp]) -> None:
        """Apply all ops atomically or raise without partial application."""
        ...

    def list_documents(self, collection_path: str) -> list[tuple[str, StoredDocument]]:
        """List documents directly under a collection path (id, document)."""
        ...


class PreconditionFailed(RuntimeError):
    """Create/update precondition rejected (conflict or lost race)."""


class InMemoryRecordStorage:
    """Process-local document map used as a labeled test harness."""

    def patient_session_preparations(self):
        return sorted(self.list_documents('patientSessionPreparations'), key=lambda row: row[0])[:20]

    def __init__(self):
        self._docs: dict[str, dict] = {}
        self._versions: dict[str, int] = {}
        self._clock = 0
        self.commit_count = 0
        self.fail_before_commit: Optional[Callable[[list[WriteOp]], None]] = None
        # Labeled fault injection: commit succeeds locally, then raise as if the
        # client lost the success response (retry must be idempotent).
        self.lose_commit_response: bool = False

    def get(self, path: str) -> Optional[StoredDocument]:
        data = self._docs.get(path)
        if data is None:
            return None
        return StoredDocument(data=deepcopy(data), version=str(self._versions[path]))

    def pending_caretaker_link_requests(self, caretaker_id):
        return self._pending_caretaker_requests(caretaker_id, 'linkRequests')

    def active_caretaker_relationships(self, caretaker_id):
        from .validation import require_safe_patient_id
        require_safe_patient_id(caretaker_id)
        rows = [(key, doc) for key, doc in self.list_documents('relationships')
                if doc.data.get('caretakerId') == caretaker_id and doc.data.get('status') == 'active']
        rows.sort(key=lambda item: item[0], reverse=True)
        return rows[:20]

    def search_caretaker_directory(self, prefix):
        rows = [(key, doc) for key, doc in self.list_documents('caretakerDirectory')
                if doc.data.get('status') == 'active' and doc.data.get('emailSource') == 'verified_id_token'
                and isinstance(doc.data.get('nameKey'), str) and doc.data['nameKey'].startswith(prefix)]
        rows.sort(key=lambda item: (item[1].data['nameKey'], item[0]))
        return rows[:20]

    def pending_caretaker_unlink_requests(self, caretaker_id):
        return self._pending_caretaker_requests(caretaker_id, 'unlinkRequests')

    def _pending_caretaker_requests(self, caretaker_id, collection):
        from .validation import require_safe_patient_id
        require_safe_patient_id(caretaker_id)
        rows = [(key, doc) for key, doc in self.list_documents(collection)
                if doc.data.get('caretakerId') == caretaker_id and doc.data.get('status') == 'pending']
        rows.sort(key=lambda item: (str(item[1].data.get('createdAt', '')), item[0]), reverse=True)
        return rows[:20]

    def hospital_run_candidates(self, hospital_id: str | None) -> list[tuple[str, StoredDocument]]:
        candidates = [(run, doc) for run, doc in self.list_documents('hospitalDemoRuns')
                      if 'dispatchedAt' in doc.data and
                      (hospital_id is None or doc.data.get('assignedHospital') == hospital_id)]
        candidates.sort(key=lambda item: item[0], reverse=True)
        candidates.sort(key=lambda item: item[1].data['dispatchedAt'] or '')
        return candidates[:20]

    def patient_emergency_candidates(self, patient_id: str) -> list[tuple[str, StoredDocument]]:
        from .validation import require_safe_patient_id
        patient_id = require_safe_patient_id(patient_id)
        candidates = [(fall, doc) for fall, doc in self.list_documents(f'patients/{patient_id}/fallResponseWorkflows')
                      if doc.data.get('status') == 'completed' and isinstance(doc.data.get('updatedAt'), str)]
        candidates.sort(key=lambda item: (item[1].data['updatedAt'], item[0]), reverse=True)
        return candidates[:20]

    def recent_emergency_alerts(self, caretaker_id: str) -> list[tuple[str, StoredDocument]]:
        candidates = []
        for path, data in self._docs.items():
            parts = path.split('/')
            if (len(parts) == 4 and parts[0] == 'relationships' and parts[2] == 'emergencyAlerts'
                    and data.get('caretakerId') == caretaker_id and isinstance(data.get('createdAt'), str)):
                candidates.append((path, self.get(path)))
        candidates.sort(key=lambda item: (item[1].data['createdAt'], item[0]), reverse=True)
        return candidates[:20]

    def list_documents(self, collection_path: str) -> list[tuple[str, StoredDocument]]:
        prefix = collection_path.strip('/') + '/'
        out: list[tuple[str, StoredDocument]] = []
        for path, data in self._docs.items():
            if not path.startswith(prefix):
                continue
            rest = path[len(prefix) :]
            if not rest or '/' in rest:
                continue
            out.append(
                (
                    rest,
                    StoredDocument(
                        data=deepcopy(data), version=str(self._versions[path])
                    ),
                )
            )
        out.sort(key=lambda item: item[0])
        return out

    def snapshot(self) -> dict[str, dict]:
        return {path: deepcopy(data) for path, data in self._docs.items()}

    def commit(self, ops: list[WriteOp]) -> None:
        if self.fail_before_commit is not None:
            self.fail_before_commit(ops)
        pending_data: dict[str, dict] = {}
        pending_versions: dict[str, int] = {}
        for op in ops:
            op.validate_merge()
            current = self._docs.get(op.path)
            current_version = self._versions.get(op.path)
            if op.require_absent:
                if current is not None:
                    raise PreconditionFailed(f'Path already exists: {op.path}')
                if op.expected_version is not None:
                    raise ValueError('require_absent cannot set expected_version')
            elif op.expected_version is not None:
                if current is None or str(current_version) != str(op.expected_version):
                    raise PreconditionFailed(f'Version precondition failed for {op.path}')
            else:
                raise ValueError(
                    'WriteOp must set require_absent or expected_version '
                    '(server-enforced precondition required).'
                )
            if op.verify_only:
                continue
            self._clock += 1
            pending_data[op.path] = deepcopy({**current, **op.data} if op.merge_fields is not None else op.data)
            pending_versions[op.path] = self._clock
        self._docs.update(pending_data)
        self._versions.update(pending_versions)
        self.commit_count += 1
        if self.lose_commit_response:
            self.lose_commit_response = False
            raise RuntimeError(
                'labeled fault injection: commit succeeded but response was lost'
            )
