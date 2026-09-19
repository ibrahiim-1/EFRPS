"""Synthetic numerical and integration checks; no dataset files are opened."""
import copy
from datetime import datetime, timedelta
import unittest
import numpy as np
from scipy.signal import sosfilt, sosfilt_zi
from ai.runtime import EFRPSPatientDecisionEngine, load_runtime_contract
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.stream_preprocessing import StreamPreprocessor, StreamingPatientPipeline


def batch_filter(samples, sos):
    sos = np.asarray(sos)
    zi = sosfilt_zi(sos)
    return np.column_stack([sosfilt(sos, samples[:,i], zi=zi*samples[0,i])[0]
                            for i in range(samples.shape[1])])


class StreamingChecks(unittest.TestCase):
    def setUp(self):
        self.contract = load_runtime_contract()
        self.start = datetime(2026, 9, 7, 10)
        self.sample = np.array([.1,-1.,.2,.01,.02,.03])

    def at(self, milliseconds):
        return self.start + timedelta(milliseconds=milliseconds)

    def test_window_shapes_counts_phase_and_all_tensor_values(self):
        rng = np.random.default_rng(731)
        samples = rng.normal(0, .1, (1300,6)) + self.sample
        processor = StreamPreprocessor(contract=self.contract, mode='replay', replay_uci_signs=(1,-1))
        windows = []
        for i,sample in enumerate(samples):
            windows.extend(processor.process(self.at(5*i), sample)['windows'])
        by_model = {k:[w for w in windows if w.model==k] for k in ('sisfall','har70plus','uci_har')}
        self.assertEqual([len(by_model[k]) for k in by_model], [12,4,4])
        self.assertEqual(by_model['sisfall'][0].timestamp, self.at(995))
        self.assertEqual(by_model['har70plus'][0].timestamp, self.at(2540))
        sis = samples.copy()
        sis[:,3:] *= 180/np.pi
        filtered = batch_filter(samples,self.contract['activity_resampler_200_to_50']['filter']['sos_coefficients'])[::4]
        har = filtered[:,[1,0,2]] * [1,-1,1]
        acc = filtered[:,[1,0,2]] * [-1,1,-1]
        gyro = filtered[:,[4,3,5]] * [-1,1,-1]
        body = acc-batch_filter(acc,self.contract['uci_har']['gravity_separation']['sos_coefficients'])
        expected = {'sisfall':sis, 'har70plus':har, 'uci_har':np.column_stack([body,gyro])}
        for key, found in by_model.items():
            spec = self.contract[key]
            norm = spec['normalization']
            values = (expected[key]-norm['mean']) / norm.get('std',norm.get('scale'))
            for i,window in enumerate(found):
                first = i*spec['stride_samples']
                target = values[first:first+spec['window_samples']].astype(np.float32)[None]
                self.assertEqual(window.tensor.dtype, np.float32)
                self.assertEqual(list(window.tensor.shape),spec['input_shape'])
                np.testing.assert_allclose(window.tensor,target,rtol=1e-6,atol=1e-7)

    def test_timing_policy_boundaries(self):
        p=StreamPreprocessor(contract=self.contract)
        for ms in [2.5,5,7.5]: self.assertEqual(p.classify_interval(ms),'NORMAL')
        for ms in [1,10,15]: self.assertEqual(p.classify_interval(ms),'INTERPOLATE')
        for ms in [15.001,20,500]: self.assertEqual(p.classify_interval(ms),'RESET_STREAM')
        for ms in [0,-1,float('nan')]: self.assertEqual(p.classify_interval(ms),'INVALID_TIMESTAMP')

    def test_interpolation_equals_explicit_linear_samples(self):
        for interval,missing in [(10,1),(15,2)]:
            p=StreamPreprocessor(contract=self.contract)
            p.process(self.at(0),self.sample)
            result=p.process(self.at(interval),self.sample+3)
            self.assertEqual(result['interpolated_samples'],missing)
            rows=[row for row,flag in p.buffers['sisfall']]
            for i in range(missing+2):
                expected=self.sample+i/(missing+1)*3
                expected[3:] *= 180/np.pi
                np.testing.assert_allclose(rows[i],expected)
            self.assertEqual(sum(flag for row,flag in p.buffers['sisfall']),missing)

    def test_gap_rebuild_matches_fresh_processor(self):
        p=StreamPreprocessor(contract=self.contract,mode='replay',replay_uci_signs=(1,1))
        fresh=StreamPreprocessor(contract=self.contract,mode='replay',replay_uci_signs=(1,1))
        for i in range(600): p.process(self.at(i*5),self.sample)
        for i in range(800):
            sample=self.sample+np.sin(i/50)*.1
            actual=p.process(self.at(4000+i*5),sample)
            expected=fresh.process(self.at(4000+i*5),sample)
            if i==0:
                self.assertTrue(actual['stream_reset'])
                self.assertEqual(actual['windows'],[])
            self.assertEqual(actual['sisfall_ready'],i>=199)
            self.assertEqual(actual['activity_ready'],i>=508)
            self.assertEqual(len(actual['windows']),len(expected['windows']))
            for a,b in zip(actual['windows'],expected['windows']):
                np.testing.assert_array_equal(a.tensor,b.tensor)

    def test_invalid_input_is_atomic(self):
        p=StreamPreprocessor(contract=self.contract)
        p.process(self.at(0),self.sample)
        before=[s.copy() for s in p.resampler.states]
        for timestamp,sample in [(self.at(0),self.sample),(self.at(-1),self.sample),
                                 (self.at(5),[0]*5),(self.at(5),[float('nan')]*6)]:
            with self.assertRaises(ValueError): p.process(timestamp,sample)
            self.assertEqual(p.master_count,1)
            for a,b in zip(before,p.resampler.states): np.testing.assert_array_equal(a,b)

    def test_calibration_gate_and_contract_mapping_validation(self):
        p=StreamPreprocessor(contract=self.contract)
        found=[]
        for i in range(600): found.extend(p.process(self.at(i*5),self.sample)['windows'])
        self.assertTrue(any(w.model=='har70plus' for w in found))
        self.assertFalse(any(w.model=='uci_har' for w in found))
        with self.assertRaises(ValueError): StreamPreprocessor(contract=self.contract,replay_uci_signs=(1,1))
        changed=copy.deepcopy(self.contract)
        changed['har70plus']['axis_mapping']['back_x']='-master.acc_y'
        with self.assertRaises(ValueError): StreamPreprocessor(contract=changed)

    def test_jitter_continuity_and_emergency_preservation(self):
        bridge=ModelOutputBridge(EFRPSPatientDecisionEngine('STREAM_VERIFY'),contract=self.contract,mode='replay')
        class Prepared:
            def __init__(self): self.bridge=bridge
            def process_fall_window(self,timestamp,tensor):
                return bridge.process_fall(timestamp,.1)
            def process_activity_window(self,timestamp,har,uci,*,continuous_window=False):
                return bridge.process_activity(timestamp,np.eye(7)[0],np.eye(6)[0],continuous_window=continuous_window)
        pipeline=StreamingPatientPipeline(Prepared(),replay_uci_signs=(1,1))
        # Every interval is accepted 5.1 ms jitter; output intervals exceed 1.28 s.
        for i in range(2100): pipeline.process(self.at(i*5.1),self.sample)
        self.assertEqual(bridge.tracker.current_state,'WALKING')
        self.assertGreater(len(bridge.patient.activity_history.segments),0)
        event=bridge.patient.create_possible_fall_event(event_id='EMERGENCY',started_at=self.at(0),peak_probability=.9,positive_window_count=1)
        bridge.patient.resolve_fall_event(event.event_id,'CALL_FOR_HELP',self.at(1))
        count=len(bridge.patient.activity_history.segments)
        result=pipeline.process(self.at(12000),self.sample)
        self.assertTrue(result['stream_reset'])
        self.assertEqual(len(bridge.har.buffer),0)
        self.assertEqual(len(bridge.patient.activity_history.segments),count)
        self.assertEqual(event.status,'EMERGENCY_USER_REQUESTED')


if __name__=='__main__':
    unittest.main(verbosity=2)
