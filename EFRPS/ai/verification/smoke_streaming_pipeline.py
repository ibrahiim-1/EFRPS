"""Actual-model offline smoke from synthetic canonical IMU; no accuracy claim."""
from datetime import datetime,timedelta
import numpy as np
from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.tflite_runner import PreparedWindowPipeline
from ai.runtime.stream_preprocessing import StreamingPatientPipeline


def main():
    bridge=ModelOutputBridge(EFRPSPatientDecisionEngine('STREAM_SMOKE'),mode='replay')
    # Synthetic fixture orientation ONLY. This is not physical wearable calibration.
    pipeline=StreamingPatientPipeline(PreparedWindowPipeline(bridge),replay_uci_signs=(1,1))
    start=datetime(2026,9,7,10)
    counts={'sisfall':0,'har70plus':0,'uci_har':0}
    for i in range(2100):
        sample=np.array([.02*np.sin(i*.01),-1,.01*np.cos(i*.01),0,0,0])
        result=pipeline.process(start+timedelta(milliseconds=5*i),sample)
        for window in result['windows']: counts[window.model]+=1
    assert counts=={'sisfall':20,'har70plus':7,'uci_har':7},counts
    pipeline.disconnect()
    assert len(bridge.har.buffer)==0
    print('PASS: synthetic IMU -> streaming preprocessing -> all three real TFLite models -> patient bridge.')
    print('Window counts:',counts)
    print('Offline synthetic signs only; live UCI calibration remains unresolved.')


if __name__=='__main__':
    main()
