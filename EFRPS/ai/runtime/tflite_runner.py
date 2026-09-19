"""Inference on already-prepared float32 tensors; no preprocessing or fitting."""
from pathlib import Path
import numpy as np
from .runtime_contract import load_runtime_contract
from .model_output_bridge import probabilities


class TFLiteRunner:
    def __init__(self, model_key, *, project_root=None, contract=None, mode='live', interpreter_factory=None):
        if model_key not in ('sisfall', 'har70plus', 'uci_har'):
            raise ValueError('Unknown model key.')
        if mode not in ('live', 'replay'):
            raise ValueError('mode must be live or replay.')
        contract = contract if contract is not None else load_runtime_contract()
        self.spec = contract[model_key]
        if model_key == 'uci_har' and mode == 'live' and self.spec['axis_mapping']['status'] != 'LOCKED':
            raise RuntimeError('Live UCI HAR requires confirmed physical Y/Z mapping in the contract.')
        root = Path(project_root) if project_root is not None else Path(__file__).resolve().parents[2]
        model_path = root / self.spec['model_file']
        if not model_path.is_file():
            raise FileNotFoundError(model_path)
        if interpreter_factory is None:
            try:
                import tensorflow as tf
            except ImportError as error:
                raise RuntimeError('Use the project TensorFlow environment; SisFall requires SELECT_TF_OPS/Flex support.') from error
            interpreter_factory = tf.lite.Interpreter
        self.interpreter = interpreter_factory(model_path=str(model_path))
        self.interpreter.allocate_tensors()
        inputs = self.interpreter.get_input_details()
        outputs = self.interpreter.get_output_details()
        self.output_size = 1 if model_key == 'sisfall' else len(self.spec['labels'])
        if len(inputs) != 1 or len(outputs) != 1:
            raise ValueError('Expected one input tensor and one output tensor.')
        self.input, self.output = inputs[0], outputs[0]
        if list(self.input['shape']) != self.spec['input_shape'] or self.input['dtype'] != np.float32:
            raise ValueError('Model input differs from the locked float32 tensor contract.')
        if list(self.output['shape']) != [1, self.output_size] or self.output['dtype'] != np.float32:
            raise ValueError('Model output differs from the expected float32 probability tensor.')

    def predict(self, prepared_tensor):
        tensor = np.asarray(prepared_tensor)
        if tensor.dtype != np.float32 or list(tensor.shape) != self.spec['input_shape']:
            raise ValueError('Provide an already-preprocessed float32 tensor with the locked input shape.')
        if not np.isfinite(tensor).all():
            raise ValueError('Input contains NaN/Inf.')
        self.interpreter.set_tensor(self.input['index'], tensor)
        self.interpreter.invoke()
        return probabilities(self.interpreter.get_tensor(self.output['index']), self.output_size)


class PreparedWindowPipeline:
    """Wire runners to a bridge; upstream owns signal preprocessing and window validity."""
    def __init__(self, bridge, *, project_root=None, interpreter_factory=None):
        self.bridge = bridge
        self.project_root = project_root
        self.interpreter_factory = interpreter_factory
        self.runners = {}

    def _runner(self, key):
        if key not in self.runners:
            self.runners[key] = TFLiteRunner(key, project_root=self.project_root,
                contract=self.bridge.contract, mode=self.bridge.mode,
                interpreter_factory=self.interpreter_factory)
        return self.runners[key]

    def process_fall_window(self, timestamp, prepared_tensor):
        return self.bridge.process_fall(timestamp, self._runner('sisfall').predict(prepared_tensor))

    def process_activity_window(self, timestamp, har70_tensor, uci_tensor, *, continuous_window=False):
        # Check calibration before running either activity model.
        uci = self._runner('uci_har').predict(uci_tensor)
        har = self._runner('har70plus').predict(har70_tensor)
        return self.bridge.process_activity(timestamp, har, uci, continuous_window=continuous_window)
