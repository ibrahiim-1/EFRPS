# Streaming preprocessing

`StreamPreprocessor` accepts **canonical** timestamped measurements in this order:
`acc_x, acc_y, acc_z, gyro_x, gyro_y, gyro_z`. Acceleration must already be in g,
gyroscope in rad/s, and the physical frame must match the locked master contract.
Hardware-specific packet decoding and conversion into that frame are upstream.

The module reads the existing contract, uses its saved scaler values and SOS
coefficients, and does not write models, contracts, datasets, or training artifacts.
Requires NumPy and SciPy, as used in the preprocessing notebook.

```python
from ai.runtime.stream_preprocessing import StreamPreprocessor

processor = StreamPreprocessor()  # live: UCI withheld until calibration
# result = processor.process(acquisition_datetime, six_channel_sample)
# for window in result['windows']:
#     print(window.model, window.timestamp, window.tensor.shape)
```

Implemented behavior:

- SisFall: canonical axes, gyro radians/s to degrees/s, frozen z-score,
  float32 `(1,200,6)` tensor, stride 100.
- Activity: notebook's causal first-sample-initialized SOS filter and decimation
  phase `0,4,8,...`; filter state persists across all overlapping windows.
- HAR70+: `[master_y, -master_x, master_z]`, frozen z-score,
  float32 `(1,128,3)` tensor, stride 64.
- UCI: mapped acceleration minus continuous initialized gravity estimate, mapped
  gyro in rad/s, frozen mean/scale, float32 `(1,128,6)`, stride 64. Live UCI
  remains withheld: the contract Y/Z signs are not LOCKED. Final-wearable
  static poses can establish chip/housing-to-body orientation but cannot
  alone establish an undocumented UCI phone/body frame. Locking the complete
  transform requires evidence for both frames, including Y/Z permutation and
  signs. Contract status is unchanged; replay-fixture signs are not copied
  into live configuration. No live UCI tensor is emitted.
- Step 2E timing classification: 2.5–7.5 ms normal; short recoverable gaps up to
  15 ms insert up to two linear samples; larger gaps reset filters and windows.
  The received sample after a large gap is sample one of the rebuilt stream.
- Nonfinite values, wrong channel counts, and duplicate/backward timestamps are
  rejected before state mutation. The caller must handle errors; they are not fall
  decisions. An explicit disconnect must call `disconnect()` or `reset()`.

Acquisition timestamps are retained. Accepted jitter does not trigger blind
uniform-grid resampling; interpolated points are spaced between received endpoints.
Step 2E classifies very short positive intervals as INTERPOLATE with zero missing
samples; this existing behavior is retained, not silently changed.

Readiness uses sample counts: the first SisFall tensor appears at master index 199,
and the first activity tensor at index 508 (the 128th decimated sample). With a first
timestamp of zero these are 0.995 s and 2.540 s. This follows the notebook's emission
phase; nominal window durations remain 1.0 s and 2.56 s.

`repaired_samples` counts repaired input positions represented in the window (for
activity, decimation intervals containing repairs). It is a quality indicator, not
a claim that subsequent IIR outputs are unaffected by interpolation.

## Connecting the existing inference pipeline

```python
from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.tflite_runner import PreparedWindowPipeline
from ai.runtime.stream_preprocessing import StreamingPatientPipeline

bridge = ModelOutputBridge(EFRPSPatientDecisionEngine('PATIENT_001'))
pipeline = StreamingPatientPipeline(PreparedWindowPipeline(bridge))
# result = pipeline.process(acquisition_datetime, six_channel_sample)
# pipeline.disconnect()  # when the sensor disconnects
```

With the current uncalibrated contract, this live path runs SisFall; HAR70+ tensors
are available in `windows`, but the paired activity decision path is withheld until
UCI is available. No stale or fabricated UCI context is supplied.

`continuous_window=True` is an internal integration signal passed only after this
preprocessor proves window continuity. It prevents accepted sample jitter from
being mistaken for missing activity output by the older bridge's 1.28-second
arrival check. Direct probability callers retain the previous default behavior.
Detected gaps explicitly clear bridge smoothing before subsequent inference.

For synthetic verification only, use `mode='replay'` on the bridge and explicitly
provide `replay_uci_signs=(1,1)` to the streaming pipeline. These signs are fixture
inputs, not calibration results. Live mode rejects replay sign overrides. Do not
copy those fixture signs into live configuration. A future physically calibrated
contract must provide evidence for both the wearable/body frame and the
undocumented UCI phone/body frame — including Y/Z permutation and signs — and a
LOCKED status before live UCI preprocessing is enabled.

Signal/filter state is intentionally not added to the existing patient persistence
schema. On process restart, reload patient/bridge state as appropriate, create a
fresh streaming pipeline, and call `disconnect()` to clear old smoothing. Rebuild
from new samples. This avoids assuming continuity across a real acquisition outage.

## Verification

Run from the repository root in your notebook's Python environment:

```powershell
python -m ai.verification.verify_step3d
python -m ai.verification.verify_model_bridge
python -m ai.verification.verify_stream_preprocessing
python -m ai.verification.smoke_streaming_pipeline
```

Numerical tests compare every emitted tensor against independent whole-sequence
SciPy filtering plus saved normalization, including overlap continuity. They also
check gap recovery against a fresh processor, interpolation, warm-up/counts, jitter,
calibration gating, invalid input handling, and emergency preservation.

The final command invokes the actual models using synthetic canonical IMU data.
Expected tensor counts are 20 SisFall, 7 HAR70+, 7 UCI. It is a plumbing smoke test,
not model-accuracy validation, clinical validation, or physical calibration. It
opens no dataset Test data and sends no notifications.
