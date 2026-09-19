"""Timestamped canonical IMU -> locked model tensors. No model fitting or tuning."""
from collections import deque
from dataclasses import dataclass
from datetime import datetime, timedelta
import copy
import re
import numpy as np
from scipy.signal import sosfilt, sosfilt_zi
from .runtime_contract import load_runtime_contract


class StatefulSOS:
    """Notebook's causal first-sample initialization, continuous across windows."""
    def __init__(self, coefficients, channels):
        self.sos = np.asarray(coefficients, dtype=np.float64)
        self.channels = channels
        self.template = sosfilt_zi(self.sos)
        self.states = None

    def process(self, sample):
        if self.states is None:
            self.states = [self.template * value for value in sample]
        output = np.empty(self.channels, dtype=np.float64)
        for channel in range(self.channels):
            values, self.states[channel] = sosfilt(
                self.sos, np.asarray([sample[channel]], dtype=np.float64), zi=self.states[channel])
            output[channel] = values[0]
        return output


@dataclass
class PreparedWindow:
    model: str
    timestamp: datetime
    tensor: np.ndarray
    repaired_samples: int


class StreamPreprocessor:
    """Input order: acc x/y/z in g, gyro x/y/z in rad/s, canonical body frame.

    No UCI tensor is emitted with unresolved live orientation. Offline verification
    may explicitly provide replay_uci_signs=(y_sign,z_sign) with mode='replay'.
    """
    def __init__(self, *, contract=None, mode='live', replay_uci_signs=None):
        self.contract = copy.deepcopy(contract if contract is not None else load_runtime_contract())
        if mode not in ('live', 'replay'):
            raise ValueError('mode must be live or replay.')
        self.mode = mode
        c = self.contract
        master = c['master_imu_stream']
        if (master['sampling_rate_hz'] != 200 or master['acceleration_unit'] != 'g' or
                master['gyroscope_unit'] != 'rad/s' or
                master['channels'] != ['acc_x','acc_y','acc_z','gyro_x','gyro_y','gyro_z']):
            raise ValueError('Unsupported canonical master-stream contract.')
        r = c['activity_resampler_200_to_50']
        expected_har = {'back_x': '+master.acc_y', 'back_y': '-master.acc_x', 'back_z': '+master.acc_z'}
        if any(c['har70plus']['axis_mapping'].get(k) != v for k,v in expected_har.items()):
            raise ValueError('HAR70+ axis mapping differs from the locked canonical mapping.')
        for channel in master['channels']:
            if c['sisfall']['axis_mapping'].get(channel) != '+master.'+channel:
                raise ValueError('Unsupported SisFall axis mapping.')
        if c['sisfall']['unit_conversion']['gyroscope'] != 'rad_per_second_to_degrees_per_second':
            raise ValueError('Unsupported SisFall gyro conversion.')
        gravity = c['uci_har']['gravity_separation']
        if gravity['implementation'] != 'causal_stateful_sos' or gravity['state_reset_each_window'] is not False:
            raise ValueError('Unsupported UCI gravity filter contract.')
        if (r['decimation_factor'] != 4 or r['source_sampling_rate_hz'] != 200 or
                r['target_sampling_rate_hz'] != 50 or r['filter']['implementation'] != 'causal_stateful_sos'):
            raise ValueError('Unsupported resampling contract.')
        for key, shape, stride in [('sisfall',[1,200,6],100), ('har70plus',[1,128,3],64), ('uci_har',[1,128,6],64)]:
            spec = c[key]
            if spec['input_shape'] != shape or spec['window_samples'] != shape[1] or spec['stride_samples'] != stride:
                raise ValueError(f'Unsupported {key} window contract.')
            if spec['input_dtype'] != 'float32':
                raise ValueError('Only locked float32 models are supported.')
            norm = spec['normalization']
            scale = np.asarray(norm.get('std', norm.get('scale')), dtype=np.float64)
            mean = np.asarray(norm['mean'], dtype=np.float64)
            if mean.shape != (shape[2],) or scale.shape != mean.shape or not np.isfinite(mean).all() or not np.isfinite(scale).all() or (scale <= 0).any():
                raise ValueError(f'Invalid {key} frozen scaler.')
        self.uci_axes = None
        if replay_uci_signs is not None:
            if mode != 'replay' or len(replay_uci_signs) != 2 or any(s not in (-1,1) for s in replay_uci_signs):
                raise ValueError('Explicit +/-1 synthetic UCI signs are allowed only in replay mode.')
            self.uci_axes = [(1,-1), (0,replay_uci_signs[0]), (2,replay_uci_signs[1])]
        elif c['uci_har']['axis_mapping']['status'] == 'LOCKED':
            mapping = c['uci_har']['axis_mapping']
            self.uci_axes = [self._axis(mapping[f'uci_{axis}']) for axis in 'xyz']
            if self.uci_axes[0] != (1,-1) or {i for i,s in self.uci_axes} != {0,1,2}:
                raise ValueError('UCI mapping conflicts with the locked X-axis or repeats an axis.')
        self.last_timestamp = None
        self.last_sample = None
        self._reset_filters()

    @staticmethod
    def _axis(expression):
        match = re.fullmatch(r'([+-])master[._](?:acc_)?([xyz])', expression)
        if not match:
            raise ValueError(f'Unresolved/unsupported physical axis mapping: {expression}')
        return 'xyz'.index(match[2]), 1 if match[1] == '+' else -1

    def _reset_filters(self):
        c = self.contract
        self.resampler = StatefulSOS(c['activity_resampler_200_to_50']['filter']['sos_coefficients'], 6)
        self.gravity = StatefulSOS(c['uci_har']['gravity_separation']['sos_coefficients'], 3)
        self.master_count = self.activity_count = 0
        self.buffers = {key: deque(maxlen=c[key]['window_samples']) for key in ('sisfall','har70plus','uci_har')}
        self.repaired_since_activity = False

    def reset(self):
        """Explicit disconnect/restart: preserve no stale signal/filter history."""
        self._reset_filters()
        self.last_timestamp = self.last_sample = None

    def classify_interval(self, interval_ms):
        """Step 2E classifier, including its zero-missing short-interval behavior."""
        h = self.contract['stream_health']
        if not np.isfinite(interval_ms) or interval_ms <= 0:
            return 'INVALID_TIMESTAMP'
        if h['normal_interval_ms']['min'] <= interval_ms <= h['normal_interval_ms']['max']:
            return 'NORMAL'
        missing = max(0, int(round(interval_ms / h['expected_sample_interval_ms'])) - 1)
        if missing <= h['missing_sample_policy']['maximum_missing_samples'] and interval_ms <= h['missing_sample_policy']['maximum_gap_ms']:
            return 'INTERPOLATE'
        return 'RESET_STREAM'

    def _window(self, key, sample, timestamp, repaired, count):
        spec = self.contract[key]
        self.buffers[key].append((sample.copy(), repaired))
        n = spec['window_samples']
        if count < n or (count - n) % spec['stride_samples']:
            return None
        values = np.stack([row for row, flag in self.buffers[key]])
        norm = spec['normalization']
        tensor = ((values - np.asarray(norm['mean'])) / np.asarray(norm.get('std',norm.get('scale')))).astype(np.float32)[None]
        return PreparedWindow(key, timestamp, tensor, sum(int(flag) for row,flag in self.buffers[key]))

    def _accept(self, timestamp, sample, repaired):
        c = self.contract
        output = []
        self.master_count += 1
        sis = sample.copy()
        sis[3:] *= 180.0 / np.pi
        window = self._window('sisfall', sis, timestamp, repaired, self.master_count)
        if window is not None:
            output.append(window)
        filtered = self.resampler.process(sample)
        self.repaired_since_activity |= repaired
        # Preserve the tested notebook's phase: 0,4,8,... (not 3,7,11,...).
        if (self.master_count - 1) % c['activity_resampler_200_to_50']['decimation_factor'] == 0:
            self.activity_count += 1
            har = np.array([filtered[1], -filtered[0], filtered[2]])
            window = self._window('har70plus', har, timestamp, self.repaired_since_activity, self.activity_count)
            if window is not None:
                output.append(window)
            if self.uci_axes is not None:
                acc = np.array([filtered[i]*sign for i,sign in self.uci_axes])
                gyro = np.array([filtered[i+3]*sign for i,sign in self.uci_axes])
                body = acc - self.gravity.process(acc)
                window = self._window('uci_har', np.concatenate([body,gyro]), timestamp, self.repaired_since_activity, self.activity_count)
                if window is not None:
                    output.append(window)
            self.repaired_since_activity = False
        return output

    def process(self, timestamp, sample):
        if not isinstance(timestamp, datetime) or timestamp.tzinfo is not None:
            raise ValueError('Use consistent naive datetime acquisition timestamps.')
        sample = np.asarray(sample, dtype=np.float64)
        if sample.shape != (6,) or not np.isfinite(sample).all():
            raise ValueError('Expected six finite canonical IMU channels.')
        policy = 'START'
        missing = 0
        if self.last_timestamp is not None:
            interval_ms = (timestamp-self.last_timestamp).total_seconds()*1000
            policy = self.classify_interval(interval_ms)
            if policy == 'INVALID_TIMESTAMP':
                raise ValueError('Acquisition timestamps must strictly increase.')
            if policy == 'INTERPOLATE':
                missing = max(0, int(round(interval_ms / self.contract['stream_health']['expected_sample_interval_ms']))-1)
        if policy == 'RESET_STREAM':
            self._reset_filters()
        windows = []
        for i in range(1, missing+1):
            fraction = i / (missing+1)
            filled = self.last_sample + fraction*(sample-self.last_sample)
            filled_time = self.last_timestamp + (timestamp-self.last_timestamp)*fraction
            windows.extend(self._accept(filled_time, filled, True))
        windows.extend(self._accept(timestamp, sample, False))
        self.last_timestamp, self.last_sample = timestamp, sample.copy()
        return {
            'timing_policy': policy, 'stream_reset': policy == 'RESET_STREAM',
            'interpolated_samples': missing, 'windows': windows,
            'sisfall_ready': self.master_count >= self.contract['sisfall']['window_samples'],
            'activity_ready': self.activity_count >= self.contract['har70plus']['window_samples'],
            'uci_available': self.uci_axes is not None,
        }


class StreamingPatientPipeline:
    """Connect validated signal windows to the prepared-window inference pipeline."""
    def __init__(self, prepared_pipeline, *, replay_uci_signs=None):
        self.prepared = prepared_pipeline
        bridge = prepared_pipeline.bridge
        self.preprocessor = StreamPreprocessor(contract=bridge.contract, mode=bridge.mode,
                                               replay_uci_signs=replay_uci_signs)

    def disconnect(self):
        self.preprocessor.reset()
        self.prepared.bridge.stream_gap()

    def process(self, timestamp, sample):
        result = self.preprocessor.process(timestamp, sample)
        if result['stream_reset']:
            self.prepared.bridge.stream_gap()
        decisions = []
        har = {}
        for window in result['windows']:
            if window.model == 'sisfall':
                decisions.append(self.prepared.process_fall_window(window.timestamp, window.tensor))
            elif window.model == 'har70plus':
                har[window.timestamp] = window.tensor
            elif window.model == 'uci_har':
                decisions.append(self.prepared.process_activity_window(window.timestamp,
                    har[window.timestamp], window.tensor, continuous_window=True))
        return {**result, 'decisions': decisions}
