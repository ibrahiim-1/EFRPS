"""Patient-record projection and emulator-only publication.

Converts canonical decision-engine outputs into schemaVersion 1 Firestore
document projections and publishes them through an explicit storage interface.

This package is **not** a deployed ingestion service. The executable publication
path requires a local Firestore emulator endpoint and an allowed demo project.
Account authorization does not prove model authenticity.
"""

from .allocation import AllocationState, AllocationStore, NamespaceBinding
from .emulator_storage import EmulatorFirestoreStorage, require_emulator_destination
from .errors import (
    PublicationConflictError,
    PublicationError,
    PublicationValidationError,
    RecordProjectionError,
)
from .identity import document_id_for, format_namespace
from .projection import PatientRecordProjector, ProjectedDocument, WindowBundle
from .publisher import (
    PatientRecordPublisher,
    PublishResult,
    create_test_harness_publisher,
)
from .replay import (
    ReplayBundle,
    ReplayBundleStore,
    build_replay_bundle,
    prepare_and_persist_replay,
    publish_replay_bundle,
)
from .storage import InMemoryRecordStorage, PreconditionFailed, RecordStorage, StoredDocument, WriteOp

__all__ = [
    'AllocationState',
    'AllocationStore',
    'NamespaceBinding',
    'document_id_for',
    'format_namespace',
    'PatientRecordProjector',
    'ProjectedDocument',
    'WindowBundle',
    'PatientRecordPublisher',
    'PublishResult',
    'create_test_harness_publisher',
    'InMemoryRecordStorage',
    'RecordStorage',
    'StoredDocument',
    'WriteOp',
    'PreconditionFailed',
    'EmulatorFirestoreStorage',
    'require_emulator_destination',
    'ReplayBundle',
    'ReplayBundleStore',
    'build_replay_bundle',
    'prepare_and_persist_replay',
    'publish_replay_bundle',
    'PublicationError',
    'PublicationConflictError',
    'PublicationValidationError',
    'RecordProjectionError',
]
