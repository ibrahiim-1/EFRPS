"""Recorded-sensor replay: preprocess → real inference → runtime → publisher.

Uses the canonical live path:

    StreamPreprocessor → PreparedWindowPipeline/TFLiteRunner →
    ModelOutputBridge → EFRPSPatientDecisionEngine →
    PatientRecordProjector → prepare_and_persist_replay →
    PatientRecordPublisher

Live UCI HAR and paired activity stay withheld. Final-wearable static poses
can establish chip/housing-to-body orientation but cannot alone establish an
undocumented UCI phone/body frame. Locking the complete transform requires
evidence for both frames, including Y/Z permutation and signs. Contract
status is unchanged; replay-fixture signs are not copied into live mode.

This module does not invent activity labels, fall events, risk scores,
patient responses, emergency outcomes, or notification delivery.

Resume publishes the persisted bundle and its bound evidence only. A newer
inference is never mixed into an older allocation identity.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Callable, Mapping, Optional

from . import EFRPSPatientDecisionEngine
from .model_output_bridge import ModelOutputBridge
from .records.allocation import AllocationState, AllocationStore
from .records.emulator_storage import (
    EmulatorFirestoreStorage,
    require_emulator_destination,
)
from .records.errors import PublicationValidationError
from .records.projection import PatientRecordProjector, ProjectedDocument, WindowBundle
from .records.replay import (
    ReplayBundle,
    ReplayBundleStore,
    prepare_and_persist_replay,
    publish_replay_bundle,
)
from .records.storage import RecordStorage, WriteOp
from .sensor_recordings import (
    CATALOG_FALL_TRAIN,
    CATALOG_WALKING_ADL,
    RecordedSensorSample,
    catalog_entry,
    load_catalogued_sisfall_sample,
    project_root_from,
)
from .stream_preprocessing import StreamingPatientPipeline
from .tflite_runner import PreparedWindowPipeline

DEFAULT_PATIENT_ID = 'emu_patient_sensor_replay_001'
DEFAULT_INSTALL_ID = 'install_sensor_replay_1'
DEFAULT_PROJECT_ID = 'demo-efrps-accounts'
DEFAULT_STATE_DIR = Path('ai') / 'evaluation' / 'SensorReplay' / 'replay_state'
RESERVED_MANUAL_STACK_PORTS = frozenset({8080, 9099, 8200, 9200})
EVIDENCE_VERSION = 1
CONTRACT_RELATIVE_PATH = Path('ai') / 'models' / 'runtime' / 'EFRPS_runtime_signal_contract.json'

SENSOR_REPLAY_PROFILE = {
    'displayName': 'Sensor Replay Patient',
    'email': 'sensor.replay@efrps.local',
    'role': 'patient',
    'status': 'active',
}

_IDENTITY_COMPARE_KEYS = (
    'catalog_id',
    'sample_id',
    'relative_path',
    'source_sha256',
    'start_index',
    'sample_count',
    'assigned_start',
    'sample_interval_ms',
    'first_timestamp',
    'last_timestamp',
    'dataset_binary_label',
    'evidence_kind',
    'runtime_mode',
    'uci_live_status',
)

UCI_AUDIT_CONCLUSION = {
    'live_uci': 'withheld',
    'paired_activity': 'withheld',
    'contract_status': 'unchanged_partially_locked',
    'replay_uci_signs_copied_to_live': False,
    'static_wearable_poses': (
        'Final-wearable static poses can establish chip/housing-to-body '
        'orientation, but cannot alone establish an undocumented UCI '
        'phone/body frame.'
    ),
    'complete_transform_requires': (
        'Evidence for both frames, including Y/Z permutation and signs.'
    ),
}


@dataclass
class SensorReplayInference:
    sample: RecordedSensorSample
    patient_id: str
    mode: str
    evidence_kind: str
    processed_samples: int
    prepared_windows: dict[str, int]
    inferred_windows: dict[str, int]
    fall_windows: list[dict[str, Any]]
    activity_windows: list[dict[str, Any]]
    first_timestamp: datetime
    last_timestamp: datetime
    engine: EFRPSPatientDecisionEngine
    risk_snapshot: dict[str, Any]
    model_files: dict[str, str]


def require_sensor_replay_destination(
    *,
    project_id: str,
    emulator_host: str,
) -> tuple[str, str, int]:
    """Loopback emulator destination, excluding the reserved manual-test ports."""
    project_id, hostname, port = require_emulator_destination(
        project_id=project_id, emulator_host=emulator_host
    )
    if port in RESERVED_MANUAL_STACK_PORTS:
        raise PublicationValidationError(
            f'Emulator port {port} is reserved for the manual-test stack '
            f'({sorted(RESERVED_MANUAL_STACK_PORTS)}). Use an isolated '
            'Firestore emulator (sensor-replay default: 127.0.0.1:8210).'
        )
    return project_id, hostname, port


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def _canonical_json(value: Any) -> str:
    return json.dumps(value, sort_keys=True, separators=(',', ':'), allow_nan=False)


def _output_fingerprint(runtime_outputs: Mapping[str, Any]) -> str:
    return hashlib.sha256(_canonical_json(runtime_outputs).encode('utf-8')).hexdigest()


def evidence_kind_for_interpreter(interpreter_factory) -> str:
    if interpreter_factory is not None:
        return 'mocked_interpreter_wiring'
    return 'real_model_recorded_sensor_replay'


def _model_file_map(project_root: Path, contract: Mapping[str, Any]) -> dict[str, str]:
    files = {}
    for key in ('sisfall', 'har70plus', 'uci_har'):
        relative = contract[key]['model_file']
        files[key] = (project_root / relative).as_posix()
    return files


def replay_identity_from_sample(
    sample: RecordedSensorSample,
    *,
    evidence_kind: str,
    project_root: str | Path | None = None,
    inferred_windows: Mapping[str, int] | None = None,
) -> dict[str, Any]:
    """Source/slice/clock + model/contract fingerprints + real-vs-mock kind."""
    root = project_root_from(project_root)
    contract_path = root / CONTRACT_RELATIVE_PATH
    if not contract_path.is_file():
        raise PublicationValidationError(
            f'Runtime preprocessing contract is missing at {contract_path}.'
        )
    contract = json.loads(contract_path.read_text(encoding='utf-8'))
    inferred = dict(inferred_windows or {'sisfall': 0, 'har70plus': 0, 'uci_har': 0})
    fingerprints = {}
    for key in ('sisfall', 'har70plus', 'uci_har'):
        relative = contract[key]['model_file']
        path = root / relative
        if not path.is_file():
            raise PublicationValidationError(
                f'Relevant model artifact is missing at {path}. '
                'Do not substitute synthetic predictions.'
            )
        fingerprints[key] = {
            'relative_path': Path(relative).as_posix(),
            'sha256': _sha256_file(path),
            'inferred': bool(inferred.get(key)),
        }
    provenance = sample.provenance
    return {
        'catalog_id': provenance.get('catalog_id', CATALOG_WALKING_ADL),
        'sample_id': sample.sample_id,
        'relative_path': sample.relative_path,
        'source_sha256': provenance['source_sha256'],
        'start_index': provenance['start_index'],
        'sample_count': provenance['sample_count'],
        'assigned_start': provenance['assigned_start'],
        'sample_interval_ms': provenance['sample_interval_ms'],
        'first_timestamp': sample.first_timestamp.isoformat(),
        'last_timestamp': sample.last_timestamp.isoformat(),
        'nominal_duration_seconds': provenance['nominal_duration_seconds'],
        'timestamp_span_seconds': provenance['timestamp_span_seconds'],
        'clock_origin': provenance['timestamp_origin'],
        'subject': provenance.get('subject'),
        'activity_code': provenance.get('activity_code'),
        'activity_name': provenance.get('activity_name'),
        'trial': provenance.get('trial'),
        'split': provenance.get('split'),
        'dataset_binary_label': provenance.get('dataset_binary_label'),
        'selection_reason': provenance.get('selection_reason'),
        'evidence_kind': evidence_kind,
        'runtime_mode': 'live',
        'uci_live_status': 'withheld_unresolved_yz_mapping',
        'model_fingerprints': fingerprints,
        'preprocessing_contract': {
            'relative_path': CONTRACT_RELATIVE_PATH.as_posix(),
            'sha256': _sha256_file(contract_path),
        },
    }


def bindings_for_catalog(
    catalog_id: str,
    *,
    patient_id: str | None = None,
    install_id: str | None = None,
    state_dir: str | Path | None = None,
    project_root: str | Path | None = None,
):
    """Resolve distinct patient/install/state identities per catalogued recording."""
    entry = catalog_entry(catalog_id, project_root=project_root)
    use_patient = patient_id
    use_install = install_id
    use_state = state_dir
    if catalog_id != CATALOG_WALKING_ADL:
        if use_patient in (None, DEFAULT_PATIENT_ID):
            use_patient = entry.patient_id
        if use_install in (None, DEFAULT_INSTALL_ID):
            use_install = entry.install_id
        if use_state is None or Path(use_state) == DEFAULT_STATE_DIR:
            use_state = DEFAULT_STATE_DIR.parent / entry.state_subdir
    else:
        use_patient = use_patient or entry.patient_id
        use_install = use_install or entry.install_id
        use_state = use_state or DEFAULT_STATE_DIR
    return entry, str(use_patient), str(use_install), Path(use_state)


def dataset_label_comparison(evidence: Mapping[str, Any]) -> dict[str, Any]:
    """Compare the dataset binary label with actual runtime fall events.

    Does not invent patient responses, emergency outcomes, or notifications.
    A missed detection is reported; additional recordings are not searched.
    """
    identity = dict(evidence.get('identity') or {})
    outputs = dict(evidence.get('runtime_outputs') or {})
    label = identity.get('dataset_binary_label')
    events = list(outputs.get('possible_fall_events') or [])
    window_actions = list(outputs.get('fall_window_actions') or [])
    peaks = [
        float(row['probability'])
        for row in window_actions
        if row.get('probability') is not None
    ]
    event_peaks = [
        float(row['peak_fall_probability'])
        for row in events
        if row.get('peak_fall_probability') is not None
    ]
    peak = max(peaks + event_peaks) if (peaks or event_peaks) else None
    detected = bool(events)
    if label == 1:
        comparison = 'detected' if detected else 'missed_detection'
    elif label == 0:
        comparison = 'unexpected_fall' if detected else 'no_fall_required'
    else:
        comparison = 'unknown_dataset_label'
    return {
        'dataset_binary_label': label,
        'activity_code': identity.get('activity_code'),
        'activity_name': identity.get('activity_name'),
        'runtime_fall_event_count': len(events),
        'runtime_event_statuses': [row.get('status') for row in events],
        'peak_fall_probability': peak,
        'comparison': comparison,
        'patient_response': None,
        'emergency_outcome': None,
        'notification_delivery': None,
        'note': (
            'Compares the dataset binary label with runtime fall events only. '
            'Does not invent patient responses, emergency outcomes, or '
            'notification delivery. A missed detection is reported; additional '
            'recordings are not searched and no fall event is forced.'
        ),
    }


def runtime_outputs_from_inference(inference: SensorReplayInference) -> dict[str, Any]:
    risk = inference.risk_snapshot.get('risk') or {}
    return {
        'fall_window_actions': [
            {
                'probability': row['probability'],
                'positive': row['positive'],
                'action': row['action'],
                'event_id': row['event_id'],
            }
            for row in inference.fall_windows
        ],
        'possible_fall_events': [
            {
                'event_id': event.event_id,
                'status': event.status,
                'started_at': event.started_at.isoformat(),
                'peak_fall_probability': event.peak_fall_probability,
                'positive_window_count': event.positive_window_count,
            }
            for event in inference.engine.events
        ],
        'activity_segments': [
            {
                'activity': segment.activity,
                'start_time': segment.start_time.isoformat(),
                'end_time': segment.end_time.isoformat(),
            }
            for segment in inference.engine.activity_history.segments
        ],
        'activity_decisions': list(inference.activity_windows),
        'risk': {
            'final_score': risk.get('final_score'),
            'risk_level': risk.get('risk_level'),
            'raw_score': risk.get('raw_score'),
            'calculated_at': inference.risk_snapshot.get('calculated_at'),
        },
        'mobility_inputs': inference.risk_snapshot.get('mobility_inputs'),
        'shuffling_inputs': inference.risk_snapshot.get('shuffling_inputs'),
        'total_fall_events': inference.risk_snapshot.get('total_fall_events'),
    }


def run_recorded_inference(
    sample: RecordedSensorSample,
    *,
    patient_id: str,
    project_root: str | Path | None = None,
    interpreter_factory=None,
    mode: str = 'live',
) -> SensorReplayInference:
    """Run existing preprocessing + inference. ``mode='live'`` is the honest default."""
    if mode != 'live':
        raise ValueError(
            'Recorded-sensor replay uses live mode so unresolved UCI Y/Z signs '
            'are not silently overridden.'
        )
    root = project_root_from(project_root)
    engine = EFRPSPatientDecisionEngine(patient_id)
    bridge = ModelOutputBridge(engine, mode='live')
    prepared = PreparedWindowPipeline(
        bridge,
        project_root=root,
        interpreter_factory=interpreter_factory,
    )
    pipeline = StreamingPatientPipeline(prepared)
    prepared_windows = {'sisfall': 0, 'har70plus': 0, 'uci_har': 0}
    inferred_windows = {'sisfall': 0, 'har70plus': 0, 'uci_har': 0}
    fall_windows: list[dict[str, Any]] = []
    activity_windows: list[dict[str, Any]] = []
    processed = 0
    for timestamp, row in zip(sample.timestamps, sample.samples):
        result = pipeline.process(timestamp, row)
        processed += 1
        for window in result['windows']:
            prepared_windows[window.model] += 1
        for decision in result['decisions']:
            if 'probability' in decision:
                inferred_windows['sisfall'] += 1
                fall_windows.append(
                    {
                        'timestamp': timestamp.isoformat(),
                        'probability': float(decision['probability']),
                        'positive': bool(decision['positive']),
                        'action': decision['action'],
                        'event_id': decision.get('event_id'),
                    }
                )
            elif 'har70plus' in decision:
                inferred_windows['har70plus'] += 1
                inferred_windows['uci_har'] += 1
                activity_windows.append(
                    {
                        'timestamp': timestamp.isoformat(),
                        'har70plus': decision['har70plus']['raw_class'],
                        'uci_har': decision['uci_har']['raw_class'],
                        'stable_activity': decision['activity']['stable_activity'],
                    }
                )
    pipeline.disconnect()
    risk = engine.calculate_risk(sample.last_timestamp)
    return SensorReplayInference(
        sample=sample,
        patient_id=patient_id,
        mode='live',
        evidence_kind=evidence_kind_for_interpreter(interpreter_factory),
        processed_samples=processed,
        prepared_windows=prepared_windows,
        inferred_windows=inferred_windows,
        fall_windows=fall_windows,
        activity_windows=activity_windows,
        first_timestamp=sample.first_timestamp,
        last_timestamp=sample.last_timestamp,
        engine=engine,
        risk_snapshot=risk,
        model_files=_model_file_map(root, bridge.contract),
    )


def project_sensor_replay(
    projector: PatientRecordProjector,
    inference: SensorReplayInference,
) -> tuple[list[WindowBundle], list[ProjectedDocument], list[ProjectedDocument]]:
    window = projector.project_activity_window(
        interval_start=inference.first_timestamp,
        interval_end=inference.last_timestamp,
        segments=list(inference.engine.activity_history.segments),
    )
    falls = [projector.project_fall_event(event) for event in inference.engine.events]
    risk = projector.project_risk_snapshot(inference.risk_snapshot)
    return [window], falls, [risk]


def seed_sensor_replay_patient(storage: RecordStorage, patient_id: str) -> None:
    """Create a missing harness Firestore users document only.

    Does not provision Firebase Auth. An existing inactive or non-patient
    profile is rejected without mutation.
    """
    path = f'users/{patient_id}'
    existing = storage.get(path)
    if existing is None:
        storage.commit(
            [WriteOp(path=path, data=dict(SENSOR_REPLAY_PROFILE), require_absent=True)]
        )
        return
    role = existing.data.get('role')
    status = existing.data.get('status')
    if role != 'patient' or status != 'active':
        raise PublicationValidationError(
            f'Existing harness profile {patient_id!r} has role={role!r} '
            f'status={status!r}; refusing to mutate it. Seed only creates a '
            'missing Firestore users document (not a Firebase Auth account).'
        )


def _profile_lookup(storage: RecordStorage, patient_id: str):
    stored = storage.get(f'users/{patient_id}')
    return stored.data if stored is not None else None


def emulator_sensor_replay_profile_lookup(storage: RecordStorage) -> Callable[[str], Optional[Mapping]]:
    """Look up the Firestore users document already stored on the emulator."""
    return lambda uid: _profile_lookup(storage, uid)


def harness_sensor_replay_profile_lookup(patient_id: str) -> Optional[Mapping]:
    """Named test-harness helper. Supplies the canned active Patient profile.

    This is not Firebase Auth and is not a silent default for injected storage.
    """
    if not str(patient_id or '').strip():
        return None
    return dict(SENSOR_REPLAY_PROFILE)


class SensorReplayEvidenceStore:
    def __init__(self, path: str | Path):
        self.path = Path(path)

    def load(self) -> Optional[dict[str, Any]]:
        if not self.path.exists():
            return None
        with self.path.open(encoding='utf-8') as handle:
            return json.load(handle)

    def save(self, evidence: Mapping[str, Any]) -> None:
        payload = json.loads(_canonical_json(dict(evidence)))
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(self.path.suffix + '.tmp')
        with tmp.open('w', encoding='utf-8') as handle:
            json.dump(payload, handle, indent=2, sort_keys=True, allow_nan=False)
            handle.write('\n')
        tmp.replace(self.path)


def _evidence_from_inference(
    inference: SensorReplayInference,
    bundle: ReplayBundle,
    *,
    project_root: str | Path | None = None,
) -> dict[str, Any]:
    identity = replay_identity_from_sample(
        inference.sample,
        evidence_kind=inference.evidence_kind,
        project_root=project_root,
        inferred_windows=inference.inferred_windows,
    )
    outputs = runtime_outputs_from_inference(inference)
    return {
        'version': EVIDENCE_VERSION,
        'patient_id': bundle.patient_id,
        'install_id': bundle.install_id,
        'allocation_epoch': bundle.allocation_epoch,
        'source_namespace': bundle.source_namespace,
        'identity': identity,
        'processed_samples': inference.processed_samples,
        'prepared_windows': dict(inference.prepared_windows),
        'inferred_windows': dict(inference.inferred_windows),
        'runtime_outputs': outputs,
        'output_fingerprint': _output_fingerprint(outputs),
        'model_files': dict(inference.model_files),
    }


def assert_sensor_replay_evidence_compatible(
    evidence: Mapping[str, Any],
    *,
    bundle: ReplayBundle,
    requested_identity: Mapping[str, Any],
    incoming_output_fingerprint: str | None = None,
) -> None:
    """Reject resume that would relabel a different or mocked run."""
    if int(evidence.get('version', 0)) != EVIDENCE_VERSION:
        raise PublicationValidationError(
            'Persisted sensor-replay evidence version is unsupported.'
        )
    if evidence.get('patient_id') != bundle.patient_id:
        raise PublicationValidationError(
            'Persisted sensor-replay evidence patient does not match the bundle.'
        )
    if evidence.get('install_id') != bundle.install_id:
        raise PublicationValidationError(
            'Persisted sensor-replay evidence install does not match the bundle.'
        )
    if evidence.get('allocation_epoch') != bundle.allocation_epoch:
        raise PublicationValidationError(
            'Persisted sensor-replay evidence epoch does not match the bundle.'
        )
    if evidence.get('source_namespace') != bundle.source_namespace:
        raise PublicationValidationError(
            'Persisted sensor-replay evidence namespace does not match the bundle.'
        )
    stored = evidence.get('identity') or {}
    for key in _IDENTITY_COMPARE_KEYS:
        if stored.get(key) != requested_identity.get(key):
            raise PublicationValidationError(
                f'Resume evidence mismatch on {key}: persisted '
                f'{stored.get(key)!r} vs requested {requested_identity.get(key)!r}.'
            )
    stored_models = (stored.get('model_fingerprints') or {})
    requested_models = (requested_identity.get('model_fingerprints') or {})
    for key in ('sisfall', 'har70plus', 'uci_har'):
        stored_hash = (stored_models.get(key) or {}).get('sha256')
        requested_hash = (requested_models.get(key) or {}).get('sha256')
        if stored_hash != requested_hash:
            raise PublicationValidationError(
                f'Resume evidence mismatch on {key} model fingerprint.'
            )
    stored_contract = (stored.get('preprocessing_contract') or {}).get('sha256')
    requested_contract = (requested_identity.get('preprocessing_contract') or {}).get(
        'sha256'
    )
    if stored_contract != requested_contract:
        raise PublicationValidationError(
            'Resume evidence mismatch on preprocessing-contract fingerprint.'
        )
    if (
        incoming_output_fingerprint is not None
        and incoming_output_fingerprint != evidence.get('output_fingerprint')
    ):
        raise PublicationValidationError(
            'Resume evidence mismatch on published runtime outputs; refusing to '
            'relabel a different inference as this allocation.'
        )


def persist_sensor_replay(
    inference: SensorReplayInference | None = None,
    *,
    state_dir: str | Path,
    install_id: str = DEFAULT_INSTALL_ID,
    fresh_allocation: bool = False,
    patient_id: str | None = None,
    requested_identity: Mapping[str, Any] | None = None,
    project_root: str | Path | None = None,
) -> tuple[ReplayBundle, dict[str, Any], bool]:
    """Allocate or resume, persisting evidence bound to the saved bundle.

    Returns ``(bundle, evidence, resumed)``. Compatible resume does not rebuild
    projections. Incompatible evidence is rejected before the caller publishes.
    """
    state_path = Path(state_dir)
    allocation_store = AllocationStore(state_path / 'allocation.json')
    bundle_store = ReplayBundleStore(state_path / 'replay_bundle.json')
    evidence_store = SensorReplayEvidenceStore(
        state_path / 'sensor_replay_evidence.json'
    )
    existing_bundle = bundle_store.load()
    existing_evidence = evidence_store.load()
    bound_patient = (
        inference.patient_id if inference is not None else str(patient_id or '')
    )
    if not bound_patient:
        raise PublicationValidationError('patient_id is required to persist replay.')

    identity = requested_identity
    incoming_fingerprint = None
    if inference is not None:
        identity = identity or replay_identity_from_sample(
            inference.sample,
            evidence_kind=inference.evidence_kind,
            project_root=project_root,
            inferred_windows=inference.inferred_windows,
        )
        incoming_fingerprint = _output_fingerprint(
            runtime_outputs_from_inference(inference)
        )
    if identity is None:
        raise PublicationValidationError(
            'requested_identity is required when inference is not provided.'
        )

    if existing_bundle is None and existing_evidence is not None and not fresh_allocation:
        raise PublicationValidationError(
            'Sensor-replay evidence exists without a replay bundle; refusing '
            'automatic recovery.'
        )
    if existing_bundle is not None and existing_evidence is None and not fresh_allocation:
        raise PublicationValidationError(
            'Replay bundle exists but sensor-replay evidence is missing; refusing '
            'automatic recovery.'
        )

    if existing_bundle is not None and not fresh_allocation:
        def _resume_unused(_projector, _allocation):
            raise PublicationValidationError(
                'Resume must reuse the persisted bundle without reprojecting.'
            )

        bundle = prepare_and_persist_replay(
            allocation_store=allocation_store,
            bundle_store=bundle_store,
            patient_id=bound_patient,
            install_id=install_id,
            fresh_allocation=False,
            build_projections=_resume_unused,
        )
        assert_sensor_replay_evidence_compatible(
            existing_evidence,
            bundle=bundle,
            requested_identity=identity,
            incoming_output_fingerprint=incoming_fingerprint,
        )
        return bundle, existing_evidence, True

    if inference is None:
        raise PublicationValidationError(
            'New sensor-replay persistence requires actual inference evidence.'
        )

    def build_projections(projector: PatientRecordProjector, _allocation: AllocationState):
        return project_sensor_replay(projector, inference)

    bundle = prepare_and_persist_replay(
        allocation_store=allocation_store,
        bundle_store=bundle_store,
        patient_id=inference.patient_id,
        install_id=install_id,
        fresh_allocation=True if fresh_allocation or existing_bundle is None else False,
        build_projections=build_projections,
    )
    evidence = _evidence_from_inference(inference, bundle, project_root=project_root)
    evidence_store.save(evidence)
    return bundle, evidence, False


def publish_sensor_replay_bundle(
    bundle: ReplayBundle,
    *,
    project_id: str,
    emulator_host: str,
    storage: RecordStorage | None = None,
    seed_profile: bool = False,
    profile_lookup: Callable[[str], Optional[Mapping]] | None = None,
    use_harness_profile_lookup: bool = False,
):
    require_sensor_replay_destination(project_id=project_id, emulator_host=emulator_host)
    if use_harness_profile_lookup and profile_lookup is not None:
        raise PublicationValidationError(
            'Pass profile_lookup or use_harness_profile_lookup, not both.'
        )
    if use_harness_profile_lookup:
        profile_lookup = harness_sensor_replay_profile_lookup
    if profile_lookup is None:
        raise PublicationValidationError(
            'profile_lookup is required for sensor-replay publication. '
            'Pass an explicit lookup or use_harness_profile_lookup=True. '
            'An active Patient profile is not implied for injected storage.'
        )
    if storage is None:
        storage = EmulatorFirestoreStorage(
            project_id=project_id, emulator_host=emulator_host
        )
    if seed_profile:
        seed_sensor_replay_patient(storage, bundle.patient_id)
    return publish_replay_bundle(
        bundle, storage=storage, profile_lookup=profile_lookup
    )


def _document_ids(bundle: ReplayBundle) -> dict[str, list[str]]:
    return {
        'activityWindows': [entry['window']['documentId'] for entry in bundle.windows],
        'activitySegments': [
            segment['documentId']
            for entry in bundle.windows
            for segment in entry.get('segments') or []
        ],
        'fallEvents': [entry['documentId'] for entry in bundle.falls],
        'riskSnapshots': [entry['documentId'] for entry in bundle.risks],
    }


def _evidence_is_not(evidence_kind: str) -> list[str]:
    labels = [
        'synthetic IMU fixture',
        'model accuracy evaluation',
        'clinical validation',
        'device or hardware validation',
        'populated UI verification',
        'Firebase Auth login-ready environment',
    ]
    if evidence_kind.startswith('real_'):
        labels.insert(1, 'mocked TFLite interpreter')
    return labels


def _expected_notes(identity: Mapping[str, Any], bundle: ReplayBundle, comparison: Mapping[str, Any]) -> list[str]:
    catalog = identity.get('catalog_id')
    fall_note = (
        'A walking-slowly ADL clip is not required to produce a fall.'
        if catalog != CATALOG_FALL_TRAIN
        else (
            'Dataset label is fall (binary_label=1). Runtime events are reported '
            f"as {comparison.get('comparison')}; a missed detection is not "
            'replaced by searching another recording or forcing a fall event.'
        )
    )
    return [
        (
            'One finalized activity window covering the assigned first-to-last '
            f"timestamp span of {identity.get('timestamp_span_seconds')} s "
            f"(nominal duration {identity.get('nominal_duration_seconds')} s)."
        ),
        'Activity segments appear only if the live paired HAR+UCI path produced them; live UCI is withheld, so zero segments is the expected existing-pipeline result.',
        'Unavailable activity/mobility fields are preserved from the engine; thresholds and risk scoring are unchanged.',
        'Fall events appear only if SisFall probability reached the locked 0.323 threshold. '
        + fall_note,
        'Risk snapshot reflects engine output for this interval (baseline mobility typically unavailable).',
        (
            f'{bundle.patient_id} is a harness Firestore users document only; '
            'Firebase Auth is not provisioned. The disposable Firestore emulator '
            'is not a login-ready UI environment.'
        ),
        'UI population on this isolated emulator is not claimed until a user inspects it.',
        UCI_AUDIT_CONCLUSION['static_wearable_poses']
        + ' '
        + UCI_AUDIT_CONCLUSION['complete_transform_requires']
        + ' Contract status is unchanged; replay-fixture signs are not copied into live configuration.',
        'This is integration evidence on a training recording, not model accuracy, clinical validation, or hardware validation.',
        'Patient responses, emergency outcomes, and notification delivery are not invented.',
    ]


def build_run_manifest(
    evidence: Mapping[str, Any],
    bundle: ReplayBundle,
    publish_result,
    *,
    project_id: str,
    emulator_host: str,
    resumed: bool,
) -> dict[str, Any]:
    identity = dict(evidence.get('identity') or {})
    kind = str(identity.get('evidence_kind') or '')
    comparison = dataset_label_comparison(evidence)
    return {
        'milestone': 'recorded_sensor_replay',
        'milestone_scope': 'integration_evidence_training_recording',
        'catalog_id': identity.get('catalog_id'),
        'evidence_kind': kind,
        'evidence_is_not': _evidence_is_not(kind),
        'uci_audit': dict(UCI_AUDIT_CONCLUSION),
        'input': identity,
        'model_files': evidence.get('model_files'),
        'runtime_mode': identity.get('runtime_mode'),
        'uci_live_status': identity.get('uci_live_status'),
        'patient_id': bundle.patient_id,
        'patient_identity': {
            'id': bundle.patient_id,
            'kind': 'harness_firestore_users_document',
            'firebase_auth_provisioned': False,
            'login_ready_ui': False,
        },
        'install_id': bundle.install_id,
        'allocation_epoch': bundle.allocation_epoch,
        'source_namespace': bundle.source_namespace,
        'processed_samples': evidence.get('processed_samples'),
        'prepared_windows': evidence.get('prepared_windows'),
        'inferred_windows': evidence.get('inferred_windows'),
        'peak_fall_probability': comparison.get('peak_fall_probability'),
        'dataset_label_comparison': comparison,
        'runtime_outputs': evidence.get('runtime_outputs'),
        'published_document_ids': _document_ids(bundle),
        'publication': {
            'project_id': project_id,
            'emulator_host': emulator_host,
            'resumed_existing_bundle': resumed,
            'written': list(publish_result.written),
            'updated': list(publish_result.updated),
            'noop': list(publish_result.noop),
        },
        'expected_ui_observations': {
            'status': 'not_verified_in_this_milestone',
            'isolated_emulator_only': True,
            'do_not_use_manual_8080_stack': True,
            'login_ready_ui': False,
            'patient_identity': bundle.patient_id,
            'patient_identity_kind': 'harness_firestore_users_document',
            'notes': _expected_notes(identity, bundle, comparison),
        },
    }


def run_selected_sensor_replay(
    *,
    catalog_id: str = CATALOG_WALKING_ADL,
    patient_id: str | None = None,
    install_id: str | None = None,
    project_id: str = DEFAULT_PROJECT_ID,
    emulator_host: str,
    state_dir: str | Path | None = None,
    fresh_allocation: bool = False,
    seed_profile: bool = False,
    project_root: str | Path | None = None,
    interpreter_factory=None,
    storage: RecordStorage | None = None,
    profile_lookup: Callable[[str], Optional[Mapping]] | None = None,
    use_harness_profile_lookup: bool = False,
) -> dict[str, Any]:
    """Load one catalogued sample, infer or resume bound evidence, and publish."""
    require_sensor_replay_destination(
        project_id=project_id, emulator_host=emulator_host
    )
    _entry, patient_id, install_id, state_dir = bindings_for_catalog(
        catalog_id,
        patient_id=patient_id,
        install_id=install_id,
        state_dir=state_dir,
        project_root=project_root,
    )
    if seed_profile:
        if storage is None:
            storage = EmulatorFirestoreStorage(
                project_id=project_id, emulator_host=emulator_host
            )
        seed_sensor_replay_patient(storage, patient_id)

    sample = load_catalogued_sisfall_sample(catalog_id, project_root=project_root)
    kind = evidence_kind_for_interpreter(interpreter_factory)
    requested_identity = replay_identity_from_sample(
        sample,
        evidence_kind=kind,
        project_root=project_root,
    )
    evidence_path = Path(state_dir) / 'sensor_replay_evidence.json'
    bundle_path = Path(state_dir) / 'replay_bundle.json'
    if (
        bundle_path.is_file() != evidence_path.is_file()
        and not fresh_allocation
    ):
        persist_sensor_replay(
            None,
            state_dir=state_dir,
            install_id=install_id,
            fresh_allocation=False,
            patient_id=patient_id,
            requested_identity=requested_identity,
            project_root=project_root,
        )
    can_resume = (
        bundle_path.is_file()
        and evidence_path.is_file()
        and not fresh_allocation
    )
    inference = None
    if not can_resume:
        inference = run_recorded_inference(
            sample,
            patient_id=patient_id,
            project_root=project_root,
            interpreter_factory=interpreter_factory,
        )
        requested_identity = replay_identity_from_sample(
            sample,
            evidence_kind=inference.evidence_kind,
            project_root=project_root,
            inferred_windows=inference.inferred_windows,
        )
    bundle, evidence, resumed = persist_sensor_replay(
        inference,
        state_dir=state_dir,
        install_id=install_id,
        fresh_allocation=fresh_allocation,
        patient_id=patient_id,
        requested_identity=requested_identity,
        project_root=project_root,
    )
    if storage is None:
        storage = EmulatorFirestoreStorage(
            project_id=project_id, emulator_host=emulator_host
        )
    if profile_lookup is None and not use_harness_profile_lookup:
        if isinstance(storage, EmulatorFirestoreStorage):
            profile_lookup = emulator_sensor_replay_profile_lookup(storage)
        else:
            raise PublicationValidationError(
                'profile_lookup is required when storage is not the emulator '
                'adapter. Pass an explicit lookup or use_harness_profile_lookup=True.'
            )
    result = publish_sensor_replay_bundle(
        bundle,
        project_id=project_id,
        emulator_host=emulator_host,
        storage=storage,
        seed_profile=False,
        profile_lookup=profile_lookup,
        use_harness_profile_lookup=use_harness_profile_lookup,
    )
    return build_run_manifest(
        evidence,
        bundle,
        result,
        project_id=project_id,
        emulator_host=emulator_host,
        resumed=resumed,
    )
