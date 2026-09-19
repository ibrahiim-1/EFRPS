"""Synthetic integration checks: python -m ai.verification.verify_model_bridge."""
import copy
import json
from datetime import datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import numpy as np

from ai.runtime import EFRPSPatientDecisionEngine, load_runtime_contract
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.output_decisions import ActivitySmoother, HAR70_LABELS
from ai.runtime.tflite_runner import TFLiteRunner, PreparedWindowPipeline


def vector(size, chosen):
    result = np.full(size, 0.1 / (size - 1))
    result[chosen] = 0.9
    return result


class BridgeChecks(unittest.TestCase):
    def setUp(self):
        self.contract = load_runtime_contract()
        self.bridge = ModelOutputBridge(EFRPSPatientDecisionEngine('BRIDGE_VERIFY'), contract=self.contract, mode='replay')
        self.start = datetime(2026, 9, 6, 10)

    def activity(self, index, har=6, uci=0):
        return self.bridge.process_activity(self.start + timedelta(seconds=1.28 * index), vector(7, har), vector(6, uci))

    def test_fall_boundary_merge_and_confirmation(self):
        b = self.bridge
        self.assertFalse(b.process_fall(self.start, 0.3229)['positive'])
        event = b.process_fall(self.start + timedelta(seconds=0.5), 0.323)
        self.assertEqual(event['action'], 'NEW_POSSIBLE_FALL_EVENT')
        self.assertEqual(len(b.patient.events), 1)
        b.patient.resolve_fall_event(event['event_id'], 'NO_RESPONSE', self.start + timedelta(seconds=1))
        merged = b.process_fall(self.start + timedelta(seconds=2.5), 0.8)
        self.assertEqual(merged['action'], 'MERGED_WITH_EXISTING_EVENT')
        self.assertEqual(b.patient.events[0].positive_window_count, 2)
        self.assertEqual(merged['snapshot']['risk']['final_score'], 60)
        b.process_fall(self.start + timedelta(seconds=4.500001), 0.9)
        self.assertEqual(len(b.patient.events), 2)
        self.assertEqual(b.patient.events[0].status, 'EMERGENCY_NO_RESPONSE')

    def test_activity_warmup_duration_and_gap(self):
        for i in range(5):
            result = self.activity(i)
        self.assertIsNone(result['activity']['stable_activity'])
        self.assertTrue(result['shuffling']['persistent_shuffling'])
        self.assertEqual(self.activity(5)['activity']['stable_activity'], 'SHUFFLING')
        self.activity(6)
        self.activity(7)
        seconds = sum(s.duration_seconds for s in self.bridge.patient.activity_history.segments)
        self.assertAlmostEqual(seconds, 2.56)
        before = self.bridge.patient.export_state()
        self.bridge.stream_gap()
        self.activity(8)
        self.assertEqual(self.bridge.patient.export_state(), before)
        self.assertEqual(len(self.bridge.har.buffer), 1)

    def test_static_context_and_missed_output(self):
        for i in range(7):
            result = self.activity(i, uci=5)
        self.assertFalse(result['shuffling']['persistent_shuffling'])
        before = len(self.bridge.patient.activity_history.segments)
        self.activity(10)
        self.assertEqual(len(self.bridge.patient.activity_history.segments), before)
        self.assertEqual(len(self.bridge.har.buffer), 1)

    def test_invalid_input_does_not_mutate(self):
        self.activity(0)
        before = json.dumps(self.bridge.export_state(), sort_keys=True)
        for bad in ([float('nan')] * 6, [-1, 2, 0, 0, 0, 0], [0] * 6):
            with self.assertRaises(ValueError):
                self.bridge.process_activity(self.start + timedelta(seconds=1.28), vector(7, 0), bad)
            self.assertEqual(json.dumps(self.bridge.export_state(), sort_keys=True), before)
        with self.assertRaises(ValueError):
            self.activity(0)

    def test_restart_mid_smoothing_and_fall_merge(self):
        for i in range(4):
            self.activity(i)
        self.bridge.process_fall(self.start, 0.7)
        restored = ModelOutputBridge.from_state(json.loads(json.dumps(self.bridge.export_state())), contract=self.contract)
        for i in range(4, 9):
            expected = self.activity(i)
            actual = restored.process_activity(self.start + timedelta(seconds=1.28 * i), vector(7, 6), vector(6, 0))
            self.assertEqual(actual, expected)
        when = self.start + timedelta(seconds=1)
        self.assertEqual(self.bridge.process_fall(when, 0.9), restored.process_fall(when, 0.9))
        self.assertEqual(self.bridge.export_state(), restored.export_state())

    def test_live_calibration_gate_and_gap_emergency(self):
        live = ModelOutputBridge(EFRPSPatientDecisionEngine('LIVE'), contract=self.contract)
        with self.assertRaises(RuntimeError):
            live.process_activity(self.start, vector(7, 0), vector(6, 0))
        result = live.process_fall(self.start, 0.9)
        live.patient.resolve_fall_event(result['event_id'], 'CALL_FOR_HELP', self.start)
        live.stream_gap()
        self.assertEqual(live.patient.events[0].status, 'EMERGENCY_USER_REQUESTED')

    def test_tie_break(self):
        smoother = ActivitySmoother(HAR70_LABELS)
        for chosen, confidence in [(0, .6), (1, .95), (0, .6), (1, .95), (2, .6)]:
            values = np.full(7, (1-confidence)/6)
            values[chosen] = confidence
            result = smoother.process(values)
        self.assertTrue(result['tie_break_used'])
        self.assertEqual(result['smoothed_class_id'], 1)

    def test_interpreter_wiring(self):
        # Fake interpreter tests the integration interface, not model accuracy.
        class Interpreter:
            def __init__(self, model_path):
                self.key = next(k for k in ('sisfall','har70plus','uci_har') if k in model_path.lower())
            def allocate_tensors(self): pass
            def get_input_details(self):
                return [{'index': 0, 'shape': np.array(self_contract[self.key]['input_shape']), 'dtype': np.float32}]
            def get_output_details(self):
                return [{'index': 1, 'shape': np.array([1, 1 if self.key == 'sisfall' else len(self_contract[self.key]['labels'])]), 'dtype': np.float32}]
            def set_tensor(self, index, tensor): self.tensor = tensor
            def invoke(self): pass
            def get_tensor(self, index):
                return np.array([[.9]], dtype=np.float32) if self.key == 'sisfall' else vector(len(self_contract[self.key]['labels']), 0)[None].astype(np.float32)
        self_contract = self.contract
        with TemporaryDirectory() as folder:
            for key in ('sisfall','har70plus','uci_har'):
                path = Path(folder) / self.contract[key]['model_file']
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            pipeline = PreparedWindowPipeline(self.bridge, project_root=folder, interpreter_factory=Interpreter)
            result = pipeline.process_fall_window(self.start, np.zeros((1,200,6), dtype=np.float32))
            self.assertTrue(result['positive'])
            for i in range(7):
                pipeline.process_activity_window(self.start + timedelta(seconds=1.28*i), np.zeros((1,128,3),dtype=np.float32), np.zeros((1,128,6),dtype=np.float32))
            self.assertEqual(self.bridge.patient.activity_history.segments[0].activity, 'WALKING')
            with self.assertRaises(ValueError):
                pipeline._runner('sisfall').predict(np.zeros((1,200,6), dtype=np.float64))


if __name__ == '__main__':
    unittest.main(verbosity=2)
