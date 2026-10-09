"""Bounded, restart-safe local replay publication.

Persists the allocated projection bundle (including risk sequences already
minted) **before** publication so resume reuses the same logical records,
namespaces, keys, and document IDs after process restart or an uncertain commit.

This is a local emulator replay helper — not a production ingestion service.
"""

from __future__ import annotations

import json
import math
from copy import deepcopy
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Mapping, Optional

from .allocation import AllocationState, AllocationStore, NamespaceBinding
from .errors import PublicationValidationError, RecordProjectionError
from .identity import format_namespace
from .projection import PatientRecordProjector, ProjectedDocument, WindowBundle
from .publisher import PatientRecordPublisher, PublishResult
from .storage import RecordStorage
from .validation import (
    require_safe_patient_id,
    validate_projected_document,
    validate_window_bundle,
)


def _reject_nonfinite(value: Any, *, path: str = 'root') -> None:
    if isinstance(value, float) and not math.isfinite(value):
        raise PublicationValidationError(
            f'Non-finite float at {path} is not allowed in replay JSON.'
        )
    if isinstance(value, dict):
        for key, nested in value.items():
            _reject_nonfinite(nested, path=f'{path}.{key}')
    elif isinstance(value, list):
        for index, nested in enumerate(value):
            _reject_nonfinite(nested, path=f'{path}[{index}]')


@dataclass
class ReplayBundle:
    """Durable mapping of projected records for one replay session."""

    patient_id: str
    install_id: str
    allocation_epoch: str
    risk_sequence: int
    windows: list[dict]
    falls: list[dict]
    risks: list[dict]

    def to_dict(self) -> dict:
        return {
            'patient_id': self.patient_id,
            'install_id': self.install_id,
            'allocation_epoch': self.allocation_epoch,
            'risk_sequence': self.risk_sequence,
            'windows': self.windows,
            'falls': self.falls,
            'risks': self.risks,
        }

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> 'ReplayBundle':
        return cls(
            patient_id=require_safe_patient_id(str(data['patient_id'])),
            install_id=str(data['install_id']),
            allocation_epoch=str(data['allocation_epoch']),
            risk_sequence=int(data['risk_sequence']),
            windows=list(deepcopy(data.get('windows') or [])),
            falls=list(deepcopy(data.get('falls') or [])),
            risks=list(deepcopy(data.get('risks') or [])),
        )

    def binding(self) -> NamespaceBinding:
        return NamespaceBinding(
            patient_id=self.patient_id,
            install_id=self.install_id,
            allocation_epoch=self.allocation_epoch,
        )

    @property
    def source_namespace(self) -> str:
        return format_namespace(self.install_id, self.allocation_epoch)


def _doc_to_entry(doc: ProjectedDocument) -> dict:
    return {
        'collection': doc.collection,
        'documentId': doc.document_id,
        'data': deepcopy(doc.data),
    }


def _entry_to_doc(entry: Mapping[str, Any]) -> ProjectedDocument:
    return ProjectedDocument(
        collection=str(entry['collection']),
        document_id=str(entry['documentId']),
        data=deepcopy(entry['data']),
    )


def _window_to_entry(bundle: WindowBundle) -> dict:
    return {
        'window': _doc_to_entry(bundle.window),
        'segments': [_doc_to_entry(s) for s in bundle.segments],
    }


def _entry_to_window(entry: Mapping[str, Any]) -> WindowBundle:
    return WindowBundle(
        window=_entry_to_doc(entry['window']),
        segments=tuple(_entry_to_doc(s) for s in entry.get('segments') or []),
    )


def _assert_record_namespace(doc: ProjectedDocument, expected_namespace: str) -> None:
    ns = doc.data.get('sourceNamespace')
    if ns != expected_namespace:
        raise PublicationValidationError(
            f'Record namespace {ns!r} does not match bundle namespace '
            f'{expected_namespace!r}.'
        )


def validate_replay_bundle(bundle: ReplayBundle) -> tuple[
    list[WindowBundle], list[ProjectedDocument], list[ProjectedDocument]
]:
    """Deserialize/deep-copy and validate every entry with zero side effects."""
    expected_ns = bundle.source_namespace
    windows: list[WindowBundle] = []
    for raw in bundle.windows:
        window = validate_window_bundle(
            _entry_to_window(raw), expected_patient_id=bundle.patient_id
        )
        _assert_record_namespace(window.window, expected_ns)
        for segment in window.segments:
            _assert_record_namespace(segment, expected_ns)
        windows.append(window)

    falls: list[ProjectedDocument] = []
    for raw in bundle.falls:
        doc = validate_projected_document(
            _entry_to_doc(raw), expected_patient_id=bundle.patient_id
        )
        if doc.collection != 'fallEvents':
            raise PublicationValidationError(
                f'Fall slot contains collection {doc.collection!r}'
            )
        _assert_record_namespace(doc, expected_ns)
        falls.append(doc)

    risks: list[ProjectedDocument] = []
    for raw in bundle.risks:
        doc = validate_projected_document(
            _entry_to_doc(raw), expected_patient_id=bundle.patient_id
        )
        if doc.collection != 'riskSnapshots':
            raise PublicationValidationError(
                f'Risk slot contains collection {doc.collection!r}'
            )
        _assert_record_namespace(doc, expected_ns)
        risks.append(doc)

    return windows, falls, risks


def assert_replay_state_consistent(
    *,
    bundle: ReplayBundle,
    allocation: AllocationState | None,
    requested_patient_id: str,
    requested_install_id: str | None = None,
) -> None:
    """Reject incompatible allocation/bundle/request bindings clearly."""
    requested_patient_id = require_safe_patient_id(requested_patient_id)
    if bundle.patient_id != requested_patient_id:
        raise PublicationValidationError(
            f'Bundle patient {bundle.patient_id!r} does not match requested '
            f'{requested_patient_id!r}.'
        )
    if requested_install_id is not None and bundle.install_id != requested_install_id:
        raise PublicationValidationError(
            f'Requested install_id {requested_install_id!r} conflicts with '
            f'persisted bundle install {bundle.install_id!r}.'
        )
    if allocation is None:
        raise PublicationValidationError(
            'Replay bundle exists but allocation state is missing; refusing '
            'automatic recovery.'
        )
    if allocation.patient_id != bundle.patient_id:
        raise PublicationValidationError(
            f'Allocation patient {allocation.patient_id!r} does not match '
            f'bundle patient {bundle.patient_id!r}.'
        )
    if allocation.install_id != bundle.install_id:
        raise PublicationValidationError(
            f'Allocation install {allocation.install_id!r} does not match '
            f'bundle install {bundle.install_id!r}.'
        )
    if allocation.allocation_epoch != bundle.allocation_epoch:
        raise PublicationValidationError(
            f'Allocation epoch {allocation.allocation_epoch!r} does not match '
            f'bundle epoch {bundle.allocation_epoch!r}.'
        )
    # Validate record namespaces without publishing.
    validate_replay_bundle(bundle)


class ReplayBundleStore:
    def __init__(self, path: str | Path):
        self.path = Path(path)

    def load(self) -> Optional[ReplayBundle]:
        if not self.path.exists():
            return None
        with self.path.open(encoding='utf-8') as handle:
            return ReplayBundle.from_dict(json.load(handle))

    def save(self, bundle: ReplayBundle) -> None:
        # Reject non-finite numbers at the persistence boundary.
        payload = bundle.to_dict()
        _reject_nonfinite(payload)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(self.path.suffix + '.tmp')
        with tmp.open('w', encoding='utf-8') as handle:
            json.dump(
                payload,
                handle,
                indent=2,
                sort_keys=True,
                allow_nan=False,
            )
            handle.write('\n')
        tmp.replace(self.path)


def build_replay_bundle(
    *,
    projector: PatientRecordProjector,
    allocation: AllocationState,
    windows: list[WindowBundle] | None = None,
    falls: list[ProjectedDocument] | None = None,
    risks: list[ProjectedDocument] | None = None,
) -> ReplayBundle:
    if projector.patient_id != allocation.patient_id:
        raise RecordProjectionError('projector/allocation patient mismatch')
    if projector.source_namespace != allocation.binding().source_namespace:
        raise RecordProjectionError('projector/allocation namespace mismatch')
    bundle = ReplayBundle(
        patient_id=allocation.patient_id,
        install_id=allocation.install_id,
        allocation_epoch=allocation.allocation_epoch,
        risk_sequence=allocation.risk_sequence,
        windows=[_window_to_entry(w) for w in (windows or [])],
        falls=[_doc_to_entry(f) for f in (falls or [])],
        risks=[_doc_to_entry(r) for r in (risks or [])],
    )
    validate_replay_bundle(bundle)
    return bundle


def publish_replay_bundle(
    bundle: ReplayBundle,
    *,
    storage: RecordStorage,
    profile_lookup: Callable[[str], Optional[Mapping]],
) -> PublishResult:
    """Publish a previously persisted bundle (idempotent on resume).

    Every window/fall/risk entry is validated before the first write so an
    invalid later entry cannot leave partial window/segment documents.
    """
    windows, falls, risks = validate_replay_bundle(bundle)
    publisher = PatientRecordPublisher(
        storage,
        patient_id=bundle.patient_id,
        profile_lookup=profile_lookup,
    )
    merged = PublishResult()
    for window in windows:
        part = publisher.publish_window(window)
        merged.written.extend(part.written)
        merged.noop.extend(part.noop)
        merged.updated.extend(part.updated)
    docs = [*falls, *risks]
    if docs:
        part = publisher.publish_many(docs)
        merged.written.extend(part.written)
        merged.noop.extend(part.noop)
        merged.updated.extend(part.updated)
    return merged


def prepare_and_persist_replay(
    *,
    allocation_store: AllocationStore,
    bundle_store: ReplayBundleStore,
    patient_id: str,
    install_id: str | None = None,
    fresh_allocation: bool = False,
    build_projections: Callable[[PatientRecordProjector, AllocationState], tuple],
) -> ReplayBundle:
    """Allocate (or resume), project, persist bundle, then return it.

    Resume validates requested binding, allocation store, bundle metadata, and
    record namespaces together. Incompatible state is rejected — never silently
    continued.

    Persistence order for a replacement session: write the new bundle first,
    then the matching allocation. A crash between those steps leaves a
    detectable mismatch that resume refuses.
    """
    patient_id = require_safe_patient_id(patient_id)
    existing_bundle = bundle_store.load()
    existing_allocation = allocation_store.load()

    if existing_bundle is not None and not fresh_allocation:
        assert_replay_state_consistent(
            bundle=existing_bundle,
            allocation=existing_allocation,
            requested_patient_id=patient_id,
            requested_install_id=install_id,
        )
        return existing_bundle

    if existing_bundle is None and existing_allocation is not None and not fresh_allocation:
        raise PublicationValidationError(
            'Allocation state exists without a replay bundle; refusing '
            'automatic recovery.'
        )

    state = allocation_store.open_session(
        patient_id=patient_id,
        install_id=install_id,
        fresh_allocation=True if fresh_allocation or existing_bundle is None else False,
        persist=False,
    )
    projector = PatientRecordProjector(state.binding(), allocation=state)
    windows, falls, risks = build_projections(projector, state)
    bundle = build_replay_bundle(
        projector=projector,
        allocation=state,
        windows=list(windows),
        falls=list(falls),
        risks=list(risks),
    )
    # Bundle first, then allocation — a crash between leaves a detectable mismatch.
    bundle_store.save(bundle)
    allocation_store.save(state)
    return bundle
