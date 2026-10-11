"""Focused checks for recorded-sensor replay boundaries.

Run from ``EFRPS/``:

  python -m ai.verification.verify_sensor_replay

Mocks are labeled as wiring tests. The real-model case uses on-disk TFLite
weights and the selected SisFall recording — it is not clinical validation.
"""

from __future__ import annotations

import math
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.replay import ReplayBundleStore
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.runtime.sensor_recordings import (
    ADXL345_DIVISOR,
    ITG3200_DIVISOR,
    SELECTED_SAMPLE_COUNT,
    SELECTED_SAMPLE_ID,
    convert_sisfall_raw_row,
    load_selected_sisfall_sample,
)
from ai.runtime.sensor_replay import (
    DEFAULT_INSTALL_ID,
    DEFAULT_PATIENT_ID,
    persist_sensor_replay,
    publish_sensor_replay_bundle,
    require_sensor_replay_destination,
    run_recorded_inference,
    run_selected_sensor_replay,
    seed_sensor_replay_patient,
)


PATIENT = DEFAULT_PATIENT_ID
HOST = '127.0.0.1:8210'


class FakeInterpreter:
    """Deterministic TFLite stand-in. Not a model-output source of truth."""

    def __init__(self, model_path, **_kwargs):
        self.model_path = str(model_path)
        self._tensor = None
        if 'sisfall' in self.model_path:
            self._in_shape = [1, 200, 6]
            self._out_shape = [1, 1]
            self._output = np.array([[0.05]], dtype=np.float32)
        elif 'har70plus' in self.model_path:
            self._in_shape = [1, 128, 3]
            self._out_shape = [1, 7]
            self._output = np.array([[0.7, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05]], dtype=np.float32)
        else:
            self._in_shape = [1, 128, 6]
            self._out_shape = [1, 6]
            self._output = np.array([[0.7, 0.06, 0.06, 0.06, 0.06, 0.06]], dtype=np.float32)

    def allocate_tensors(self):
        return None

    def get_input_details(self):
        return [{'index': 0, 'shape': self._in_shape, 'dtype': np.float32}]

    def get_output_details(self):
        return [{'index': 1, 'shape': self._out_shape, 'dtype': np.float32}]

    def set_tensor(self, _index, value):
        self._tensor = value

    def invoke(self):
        if self._tensor is None:
            raise RuntimeError('FakeInterpreter invoked before set_tensor.')

    def get_tensor(self, _index):
        return self._output.copy()


class HighFallInterpreter(FakeInterpreter):
    def __init__(self, model_path, **kwargs):
        super().__init__(model_path, **kwargs)
        if 'sisfall' in self.model_path:
            self._output = np.array([[0.91]], dtype=np.float32)


def _mock_inference():
    sample = load_selected_sisfall_sample(project_root=_ROOT)
    return run_recorded_inference(
        sample,
        patient_id=PATIENT,
        project_root=_ROOT,
        interpreter_factory=FakeInterpreter,
    )


class ConversionChecks(unittest.TestCase):
    def test_sisfall_adc_scales_match_notebook(self):
        converted = convert_sisfall_raw_row(
            np.array([ADXL345_DIVISOR, 0.0, -ADXL345_DIVISOR, ITG3200_DIVISOR, 0.0, -ITG3200_DIVISOR])
        )
        self.assertAlmostEqual(converted[0], 1.0)
        self.assertAlmostEqual(converted[1], 0.0)
        self.assertAlmostEqual(converted[2], -1.0)
        self.assertAlmostEqual(converted[3], math.pi / 180.0)
        self.assertAlmostEqual(converted[4], 0.0)
        self.assertAlmostEqual(converted[5], -math.pi / 180.0)

    def test_selected_sample_provenance(self):
        sample = load_selected_sisfall_sample(project_root=_ROOT)
        self.assertEqual(sample.sample_id, SELECTED_SAMPLE_ID)
        self.assertEqual(sample.sample_count, SELECTED_SAMPLE_COUNT)
        self.assertEqual(sample.samples.shape, (SELECTED_SAMPLE_COUNT, 6))
        self.assertTrue(np.isfinite(sample.samples).all())
        self.assertEqual(sample.provenance['sampling_rate_hz'], 200.0)
        self.assertEqual(sample.provenance['split'], 'train')
        self.assertEqual(sample.provenance['activity_code'], 'D01')
        self.assertEqual(sample.provenance['units']['accelerometer'], 'g')
        self.assertEqual(sample.provenance['units']['gyroscope'], 'rad/s')
        self.assertAlmostEqual(sample.provenance['nominal_duration_seconds'], 4.0)
        self.assertAlmostEqual(sample.provenance['timestamp_span_seconds'], 3.995)
        delta = (sample.last_timestamp - sample.first_timestamp).total_seconds()
        self.assertAlmostEqual(delta, 3.995)
        self.assertNotEqual(delta, 4.0)
        self.assertIsNone(sample.first_timestamp.tzinfo)


class DestinationChecks(unittest.TestCase):
    def test_non_loopback_destination_is_rejected(self):
        with self.assertRaises(PublicationValidationError):
            require_sensor_replay_destination(
                project_id='demo-efrps-accounts',
                emulator_host='8.8.8.8:8210',
            )

    def test_manual_stack_port_is_not_implied(self):
        with self.assertRaises(PublicationValidationError):
            require_sensor_replay_destination(
                project_id='demo-efrps-accounts',
                emulator_host='127.0.0.1',
            )

    def test_reserved_manual_stack_ports_are_rejected(self):
        for port in (8080, 9099, 8200, 9200):
            with self.assertRaises(PublicationValidationError):
                require_sensor_replay_destination(
                    project_id='demo-efrps-accounts',
                    emulator_host=f'127.0.0.1:{port}',
                )
            with self.assertRaises(PublicationValidationError):
                run_selected_sensor_replay(
                    emulator_host=f'127.0.0.1:{port}',
                    state_dir='unused-state',
                    use_harness_profile_lookup=True,
                    interpreter_factory=FakeInterpreter,
                )


class WiringChecks(unittest.TestCase):
    def test_live_mode_prepares_har_but_does_not_infer_uci(self):
        inference = _mock_inference()
        self.assertEqual(inference.evidence_kind, 'mocked_interpreter_wiring')
        self.assertEqual(inference.prepared_windows['sisfall'], 7)
        self.assertEqual(inference.prepared_windows['har70plus'], 2)
        self.assertEqual(inference.prepared_windows['uci_har'], 0)
        self.assertEqual(inference.inferred_windows['sisfall'], 7)
        self.assertEqual(inference.inferred_windows['har70plus'], 0)
        self.assertEqual(inference.inferred_windows['uci_har'], 0)
        self.assertEqual(inference.engine.activity_history.segments, [])
        self.assertEqual(inference.engine.events, [])
        self.assertEqual(inference.risk_snapshot['risk']['risk_level'], 'LOW')
        self.assertIn('mobility_inputs', inference.risk_snapshot)
        self.assertFalse(inference.risk_snapshot['mobility_inputs']['baseline_available'])

    def test_interpreter_probability_reaches_runtime(self):
        sample = load_selected_sisfall_sample(project_root=_ROOT)
        inference = run_recorded_inference(
            sample,
            patient_id=PATIENT,
            project_root=_ROOT,
            interpreter_factory=HighFallInterpreter,
        )
        self.assertEqual(len(inference.engine.events), 1)
        self.assertEqual(inference.engine.events[0].status, 'POSSIBLE_FALL')
        self.assertGreaterEqual(inference.engine.events[0].peak_fall_probability, 0.91)
        self.assertTrue(any(row['positive'] for row in inference.fall_windows))

    def test_resume_reuses_allocation_and_persisted_evidence(self):
        inference = _mock_inference()
        storage = InMemoryRecordStorage()
        with TemporaryDirectory() as tmp:
            first, evidence, resumed = persist_sensor_replay(
                inference, state_dir=tmp, install_id=DEFAULT_INSTALL_ID
            )
            self.assertFalse(resumed)
            self.assertEqual(evidence['identity']['evidence_kind'], 'mocked_interpreter_wiring')
            first_ids = (
                [entry['window']['documentId'] for entry in first.windows]
                + [entry['documentId'] for entry in first.risks]
            )
            publish_sensor_replay_bundle(
                first,
                project_id='demo-efrps-accounts',
                emulator_host=HOST,
                storage=storage,
                use_harness_profile_lookup=True,
            )
            second_bundle, second_evidence, second_resumed = persist_sensor_replay(
                inference, state_dir=tmp, install_id=DEFAULT_INSTALL_ID
            )
            self.assertTrue(second_resumed)
            self.assertEqual(second_bundle.allocation_epoch, first.allocation_epoch)
            self.assertEqual(second_evidence['output_fingerprint'], evidence['output_fingerprint'])
            second_ids = (
                [entry['window']['documentId'] for entry in second_bundle.windows]
                + [entry['documentId'] for entry in second_bundle.risks]
            )
            self.assertEqual(second_ids, first_ids)
            retry = publish_sensor_replay_bundle(
                second_bundle,
                project_id='demo-efrps-accounts',
                emulator_host=HOST,
                storage=storage,
                use_harness_profile_lookup=True,
            )
            self.assertEqual(retry.written, [])
            self.assertEqual(retry.updated, [])
            self.assertTrue(retry.noop)
            reloaded = ReplayBundleStore(Path(tmp) / 'replay_bundle.json').load()
            self.assertEqual(reloaded.allocation_epoch, first.allocation_epoch)

    def test_resume_rejects_real_versus_mock_mismatch(self):
        inference = _mock_inference()
        storage = InMemoryRecordStorage()
        with TemporaryDirectory() as tmp:
            persist_sensor_replay(inference, state_dir=tmp, install_id=DEFAULT_INSTALL_ID)
            with self.assertRaises(PublicationValidationError) as ctx:
                run_selected_sensor_replay(
                    patient_id=PATIENT,
                    install_id=DEFAULT_INSTALL_ID,
                    emulator_host=HOST,
                    state_dir=tmp,
                    project_root=_ROOT,
                    storage=storage,
                    use_harness_profile_lookup=True,
                )
            self.assertIn('evidence_kind', str(ctx.exception))
            self.assertEqual(storage.snapshot(), {})

    def test_resume_rejects_different_runtime_outputs(self):
        sample = load_selected_sisfall_sample(project_root=_ROOT)
        mock = run_recorded_inference(
            sample, patient_id=PATIENT, project_root=_ROOT, interpreter_factory=FakeInterpreter
        )
        high = run_recorded_inference(
            sample, patient_id=PATIENT, project_root=_ROOT, interpreter_factory=HighFallInterpreter
        )
        with TemporaryDirectory() as tmp:
            persist_sensor_replay(mock, state_dir=tmp, install_id=DEFAULT_INSTALL_ID)
            with self.assertRaises(PublicationValidationError) as ctx:
                persist_sensor_replay(high, state_dir=tmp, install_id=DEFAULT_INSTALL_ID)
            self.assertIn('runtime outputs', str(ctx.exception))

    def test_injected_storage_requires_explicit_profile_lookup(self):
        inference = _mock_inference()
        storage = InMemoryRecordStorage()
        with TemporaryDirectory() as tmp:
            bundle, _evidence, _resumed = persist_sensor_replay(
                inference, state_dir=tmp, install_id=DEFAULT_INSTALL_ID
            )
            with self.assertRaises(PublicationValidationError) as ctx:
                publish_sensor_replay_bundle(
                    bundle,
                    project_id='demo-efrps-accounts',
                    emulator_host=HOST,
                    storage=storage,
                )
            self.assertIn('profile_lookup is required', str(ctx.exception))
            self.assertEqual(storage.snapshot(), {})

    def test_missing_profile_blocks_publication(self):
        inference = _mock_inference()
        with TemporaryDirectory() as tmp:
            bundle, _evidence, _resumed = persist_sensor_replay(
                inference, state_dir=tmp, install_id=DEFAULT_INSTALL_ID
            )
        storage = InMemoryRecordStorage()
        with self.assertRaises(PublicationValidationError):
            publish_sensor_replay_bundle(
                bundle,
                project_id='demo-efrps-accounts',
                emulator_host=HOST,
                storage=storage,
                profile_lookup=lambda _uid: None,
            )
        self.assertEqual(storage.snapshot(), {})

    def test_conflicting_profile_fails_with_zero_writes(self):
        for payload in (
            {'displayName': 'Other', 'email': 'x@y.z', 'role': 'caretaker', 'status': 'active'},
            {'displayName': 'Inactive', 'email': 'x@y.z', 'role': 'patient', 'status': 'inactive'},
        ):
            storage = InMemoryRecordStorage()
            storage.commit(
                [WriteOp(path=f'users/{PATIENT}', data=payload, require_absent=True)]
            )
            before = storage.snapshot()
            commits = storage.commit_count
            with self.assertRaises(PublicationValidationError):
                seed_sensor_replay_patient(storage, PATIENT)
            self.assertEqual(storage.snapshot(), before)
            self.assertEqual(storage.commit_count, commits)
            with TemporaryDirectory() as tmp:
                with self.assertRaises(PublicationValidationError):
                    run_selected_sensor_replay(
                        patient_id=PATIENT,
                        install_id=DEFAULT_INSTALL_ID,
                        emulator_host=HOST,
                        state_dir=tmp,
                        seed_profile=True,
                        project_root=_ROOT,
                        interpreter_factory=FakeInterpreter,
                        storage=storage,
                        use_harness_profile_lookup=True,
                    )
            self.assertEqual(storage.snapshot(), before)
            self.assertFalse(any(path.startswith('patients/') for path in storage.snapshot()))

    def test_seed_creates_missing_profile_only(self):
        storage = InMemoryRecordStorage()
        seed_sensor_replay_patient(storage, PATIENT)
        first = storage.get(f'users/{PATIENT}')
        self.assertEqual(first.data['role'], 'patient')
        self.assertEqual(first.data['status'], 'active')
        commits = storage.commit_count
        seed_sensor_replay_patient(storage, PATIENT)
        self.assertEqual(storage.commit_count, commits)

    def test_repeated_isolated_runs_use_fresh_state(self):
        def one_invocation():
            storage = InMemoryRecordStorage()
            with TemporaryDirectory() as tmp:
                first = run_selected_sensor_replay(
                    patient_id=PATIENT,
                    install_id=DEFAULT_INSTALL_ID,
                    emulator_host=HOST,
                    state_dir=tmp,
                    project_root=_ROOT,
                    interpreter_factory=FakeInterpreter,
                    storage=storage,
                    use_harness_profile_lookup=True,
                )
                second = run_selected_sensor_replay(
                    patient_id=PATIENT,
                    install_id=DEFAULT_INSTALL_ID,
                    emulator_host=HOST,
                    state_dir=tmp,
                    project_root=_ROOT,
                    interpreter_factory=FakeInterpreter,
                    storage=storage,
                    use_harness_profile_lookup=True,
                )
                self.assertTrue(first['publication']['written'])
                self.assertFalse(first['publication']['resumed_existing_bundle'])
                self.assertEqual(first['evidence_kind'], 'mocked_interpreter_wiring')
                self.assertTrue(second['publication']['resumed_existing_bundle'])
                self.assertEqual(second['publication']['written'], [])
                self.assertEqual(second['publication']['updated'], [])
                self.assertTrue(second['publication']['noop'])
                self.assertEqual(
                    first['published_document_ids'], second['published_document_ids']
                )
                self.assertEqual(first['allocation_epoch'], second['allocation_epoch'])
                self.assertEqual(first['runtime_outputs'], second['runtime_outputs'])
                self.assertAlmostEqual(first['input']['nominal_duration_seconds'], 4.0)
                self.assertAlmostEqual(first['input']['timestamp_span_seconds'], 3.995)
                return first['allocation_epoch'], first['published_document_ids']

        epoch_a, ids_a = one_invocation()
        epoch_b, ids_b = one_invocation()
        self.assertNotEqual(epoch_a, epoch_b)
        self.assertNotEqual(ids_a, ids_b)


class RealModelChecks(unittest.TestCase):
    def test_selected_recording_uses_real_tflite(self):
        sample = load_selected_sisfall_sample(project_root=_ROOT)
        inference = run_recorded_inference(
            sample,
            patient_id=PATIENT,
            project_root=_ROOT,
        )
        self.assertEqual(inference.evidence_kind, 'real_model_recorded_sensor_replay')
        self.assertEqual(inference.prepared_windows['sisfall'], 7)
        self.assertEqual(inference.inferred_windows['sisfall'], 7)
        self.assertEqual(inference.inferred_windows['uci_har'], 0)
        self.assertEqual(len(inference.fall_windows), 7)
        for row in inference.fall_windows:
            self.assertGreaterEqual(row['probability'], 0.0)
            self.assertLessEqual(row['probability'], 1.0)
        self.assertIn(inference.risk_snapshot['risk']['risk_level'], {'LOW', 'MODERATE', 'HIGH'})
        self.assertFalse(inference.risk_snapshot['mobility_inputs']['baseline_available'])
        self.assertIsInstance(inference.engine.events, list)


if __name__ == '__main__':
    unittest.main(verbosity=2)
