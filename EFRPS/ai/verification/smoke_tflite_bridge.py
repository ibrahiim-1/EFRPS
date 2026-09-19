"""Offline real-model smoke test; requires the project's TensorFlow environment.

Uses synthetic prepared tensors, never dataset Test data. This does not measure
accuracy or certify preprocessing/physical orientation.
"""
from datetime import datetime, timedelta
import numpy as np
from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.tflite_runner import PreparedWindowPipeline


def main():
    bridge = ModelOutputBridge(EFRPSPatientDecisionEngine('TFLITE_SMOKE'), mode='replay')
    pipeline = PreparedWindowPipeline(bridge)
    start = datetime(2026, 9, 6, 10)
    result = pipeline.process_fall_window(start, np.zeros((1,200,6), dtype=np.float32))
    print('SisFall real-model output accepted:', result['probability'])
    for i in range(7):
        result = pipeline.process_activity_window(start + timedelta(seconds=1.28*i),
            np.zeros((1,128,3), dtype=np.float32), np.zeros((1,128,6), dtype=np.float32))
    print('HAR70+ / UCI real-model outputs accepted:', result['har70plus']['raw_class'], result['uci_har']['raw_class'])
    print('PASS: all three TFLite models connected to the patient bridge (offline synthetic smoke only).')


if __name__ == '__main__':
    main()
