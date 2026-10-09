"""Publication orchestration with safe repeat semantics.

The executable emulator publication path **requires** an active-Patient profile
lookup. Harness-only construction may set ``allow_missing_profile_lookup=True``
and must be identified as a test helper.

Account authorization proves the Auth subject exists as an active Patient — it
does **not** prove that projected payloads were produced by on-device inference.
"""

from __future__ import annotations

from copy import deepcopy
from dataclasses import dataclass, field
from typing import Callable, Mapping, Optional

from .errors import PublicationConflictError, PublicationValidationError
from .projection import ProjectedDocument, WindowBundle
from .storage import PreconditionFailed, RecordStorage, WriteOp
from .validation import (
    require_safe_patient_id,
    validate_active_patient_profile,
    validate_projected_document,
    validate_window_bundle,
)

ProfileLookup = Callable[[str], Optional[Mapping]]

_FINAL_FALL = frozenset(
    {'DISMISSED', 'EMERGENCY_USER_REQUESTED', 'EMERGENCY_NO_RESPONSE'}
)
_WINDOW_COLLECTIONS = frozenset({'activityWindows', 'activitySegments'})


def patient_doc_path(patient_id: str, collection: str, document_id: str) -> str:
    patient_id = require_safe_patient_id(patient_id)
    return f'patients/{patient_id}/{collection}/{document_id}'


@dataclass
class PublishResult:
    written: list[str] = field(default_factory=list)
    noop: list[str] = field(default_factory=list)
    updated: list[str] = field(default_factory=list)

    @property
    def touched(self) -> list[str]:
        return [*self.written, *self.updated, *self.noop]


def _strip_optional_receipt(data: dict) -> dict:
    cleaned = deepcopy(data)
    cleaned.pop('receivedAt', None)
    return cleaned


def _documents_equal(left: dict, right: dict) -> bool:
    return _strip_optional_receipt(left) == _strip_optional_receipt(right)


def _fall_transition_or_conflict(existing: dict, incoming: dict) -> str:
    """Return 'noop', 'update', or a conflict reason string."""
    if _documents_equal(existing, incoming):
        return 'noop'
    existing_status = existing.get('status')
    incoming_status = incoming.get('status')
    if existing_status in _FINAL_FALL and incoming_status == 'POSSIBLE_FALL':
        return 'stale POSSIBLE_FALL cannot overwrite a resolved fall'
    if existing_status in _FINAL_FALL and incoming_status in _FINAL_FALL:
        return 'conflicting final fall resolution'
    if existing_status == 'POSSIBLE_FALL' and incoming_status == 'POSSIBLE_FALL':
        return 'conflicting immutable pending fall fields'
    if existing_status == 'POSSIBLE_FALL' and incoming_status in _FINAL_FALL:
        for key in (
            'schemaVersion',
            'patientId',
            'sourceNamespace',
            'sourceRecordKey',
            'runtimeEventId',
            'startedAt',
            'peakFallProbability',
            'positiveWindowCount',
        ):
            if key in existing or key in incoming:
                if existing.get(key) != incoming.get(key):
                    return f'fall resolution changes immutable field {key}'
        return 'update'
    return 'conflicting fall event document'


class PatientRecordPublisher:
    def __init__(
        self,
        storage: RecordStorage,
        *,
        patient_id: str,
        profile_lookup: ProfileLookup | None = None,
        allow_missing_profile_lookup: bool = False,
    ):
        """Create a publisher.

        ``allow_missing_profile_lookup`` is a **test-harness escape hatch** only.
        Executable emulator publication must pass a real ``profile_lookup``.
        """
        self.storage = storage
        self.patient_id = require_safe_patient_id(patient_id)
        self.profile_lookup = profile_lookup
        self.allow_missing_profile_lookup = bool(allow_missing_profile_lookup)
        if self.profile_lookup is None and not self.allow_missing_profile_lookup:
            raise PublicationValidationError(
                'profile_lookup is required for publication '
                '(active Patient check cannot be silently disabled).'
            )

    def _ensure_active_patient(self) -> None:
        if self.profile_lookup is None:
            # Explicit test-harness bypass only.
            return
        profile = self.profile_lookup(self.patient_id)
        validate_active_patient_profile(profile)

    def publish_document(self, doc: ProjectedDocument) -> PublishResult:
        self._ensure_active_patient()
        validated = validate_projected_document(
            doc, expected_patient_id=self.patient_id
        )
        if validated.collection in _WINDOW_COLLECTIONS:
            raise PublicationValidationError(
                f'publish_document cannot publish {validated.collection}; '
                'use publish_window for activity window/segment records.'
            )
        return self._publish_validated_document(validated)

    def _publish_validated_document(self, doc: ProjectedDocument) -> PublishResult:
        path = patient_doc_path(self.patient_id, doc.collection, doc.document_id)
        existing = self.storage.get(path)
        result = PublishResult()
        if existing is None:
            try:
                self.storage.commit(
                    [
                        WriteOp(
                            path=path,
                            data=deepcopy(doc.data),
                            require_absent=True,
                        )
                    ]
                )
            except PreconditionFailed:
                # Lost-response / concurrent create: re-read and treat identical as noop.
                raced = self.storage.get(path)
                if raced is not None and _documents_equal(raced.data, doc.data):
                    result.noop.append(path)
                    return result
                raise PublicationConflictError(
                    f'{path}: concurrent create precondition failed'
                ) from None
            result.written.append(path)
            return result

        if doc.collection == 'fallEvents':
            decision = _fall_transition_or_conflict(existing.data, doc.data)
            if decision == 'noop':
                result.noop.append(path)
                return result
            if decision == 'update':
                try:
                    self.storage.commit(
                        [
                            WriteOp(
                                path=path,
                                data=deepcopy(doc.data),
                                expected_version=existing.version,
                            )
                        ]
                    )
                except PreconditionFailed:
                    raced = self.storage.get(path)
                    if raced is not None and _documents_equal(raced.data, doc.data):
                        result.noop.append(path)
                        return result
                    raise PublicationConflictError(
                        f'{path}: concurrent fall update precondition failed'
                    ) from None
                result.updated.append(path)
                return result
            raise PublicationConflictError(f'{path}: {decision}')

        if _documents_equal(existing.data, doc.data):
            result.noop.append(path)
            return result
        raise PublicationConflictError(
            f'{path}: conflicting immutable {doc.collection} document'
        )

    def publish_window(self, bundle: WindowBundle) -> PublishResult:
        """Publish a finalized window and all member segments atomically."""
        self._ensure_active_patient()
        validated = validate_window_bundle(
            bundle, expected_patient_id=self.patient_id
        )
        result = PublishResult()

        ops: list[WriteOp] = []
        for segment in validated.segments:
            path = patient_doc_path(
                self.patient_id, segment.collection, segment.document_id
            )
            existing = self.storage.get(path)
            if existing is None:
                ops.append(
                    WriteOp(
                        path=path,
                        data=deepcopy(segment.data),
                        require_absent=True,
                    )
                )
                result.written.append(path)
            elif _documents_equal(existing.data, segment.data):
                result.noop.append(path)
            else:
                raise PublicationConflictError(
                    f'{path}: conflicting immutable activitySegments document'
                )

        window_path = patient_doc_path(
            self.patient_id,
            validated.window.collection,
            validated.window.document_id,
        )
        existing_window = self.storage.get(window_path)
        if existing_window is None:
            ops.append(
                WriteOp(
                    path=window_path,
                    data=deepcopy(validated.window.data),
                    require_absent=True,
                )
            )
            result.written.append(window_path)
        elif _documents_equal(existing_window.data, validated.window.data):
            result.noop.append(window_path)
        else:
            raise PublicationConflictError(
                f'{window_path}: conflicting immutable activityWindows document'
            )

        if ops:
            try:
                self.storage.commit(ops)
            except PreconditionFailed:
                # If the full atomic set is already present identically, treat as noop.
                all_identical = True
                for segment in validated.segments:
                    path = patient_doc_path(
                        self.patient_id, segment.collection, segment.document_id
                    )
                    stored = self.storage.get(path)
                    if stored is None or not _documents_equal(stored.data, segment.data):
                        all_identical = False
                        break
                stored_window = self.storage.get(window_path)
                if (
                    all_identical
                    and stored_window is not None
                    and _documents_equal(stored_window.data, validated.window.data)
                ):
                    return PublishResult(
                        noop=[
                            *[
                                patient_doc_path(
                                    self.patient_id, s.collection, s.document_id
                                )
                                for s in validated.segments
                            ],
                            window_path,
                        ]
                    )
                raise PublicationConflictError(
                    f'{window_path}: concurrent window publication precondition failed'
                ) from None
        return result

    def publish_many(self, docs: list[ProjectedDocument]) -> PublishResult:
        """Publish independent fall/risk documents.

        Every item is validated **before** the first write so a later invalid
        document cannot leave a partial successful publication from this call.
        """
        self._ensure_active_patient()
        validated_docs: list[ProjectedDocument] = []
        for doc in docs:
            validated = validate_projected_document(
                doc, expected_patient_id=self.patient_id
            )
            if validated.collection in _WINDOW_COLLECTIONS:
                raise PublicationValidationError(
                    'Use publish_window for activity window/segment bundles.'
                )
            validated_docs.append(validated)

        merged = PublishResult()
        for doc in validated_docs:
            part = self._publish_validated_document(doc)
            merged.written.extend(part.written)
            merged.noop.extend(part.noop)
            merged.updated.extend(part.updated)
        return merged


def create_test_harness_publisher(
    storage: RecordStorage,
    *,
    patient_id: str,
    profile_lookup: ProfileLookup | None = None,
) -> PatientRecordPublisher:
    """Explicitly identified test helper.

    Allows omitting ``profile_lookup`` only for in-process harness tests.
    """
    return PatientRecordPublisher(
        storage,
        patient_id=patient_id,
        profile_lookup=profile_lookup,
        allow_missing_profile_lookup=profile_lookup is None,
    )
