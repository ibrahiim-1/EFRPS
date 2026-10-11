# Model-output integration

`output_decisions.py` contains the Step 3A fall aggregator, majority-vote smoother,
activity-state confirmation, and persistent-shuffling decision extracted without
changing their executable logic. `model_output_bridge.py` connects these to the
Step 3D patient engine. `tflite_runner.py` runs the three existing models on
**already-preprocessed** tensors and passes their outputs to that bridge.

## Verify in the existing Python environment

From the EFRPS repository root:

```powershell
python -m ai.verification.verify_step3d
python -m ai.verification.verify_model_bridge
python -m ai.verification.smoke_tflite_bridge
```

The first two commands use synthetic inputs. The third requires TensorFlow with
SELECT_TF_OPS/Flex support for SisFall and invokes the actual model files on zero
float32 prepared tensors. It verifies invocation and output wiring only; it is
neither an accuracy evaluation nor a physical-signal preprocessing test. No
dataset Test partition is opened and no model or contract is written.

## Prepared-window usage

```python
from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.tflite_runner import PreparedWindowPipeline

patient = EFRPSPatientDecisionEngine("PATIENT_001")
bridge = ModelOutputBridge(patient)  # live mode, calibration gate enabled
pipeline = PreparedWindowPipeline(bridge)

# timestamp is the window-end datetime, not wall-clock inference completion.
# sisfall_tensor: (1, 200, 6), float32, already preprocessed and normalized.
# result = pipeline.process_fall_window(timestamp, sisfall_tensor)
# patient.resolve_fall_event(result["event_id"], "IM_OK", response_time)

# Paired activity tensors must come from exactly the same 50 Hz window:
# HAR70+: (1, 128, 3); UCI: (1, 128, 6), both prepared float32.
# pipeline.process_activity_window(timestamp, har_tensor, uci_tensor)
```

For offline prepared-output replay, explicitly use `mode="replay"`. This permits
testing UCI output integration while its live physical orientation is unresolved.
Live paired activity and live UCI model invocation remain blocked while the
contract's UCI axis-mapping status is not `LOCKED`. Do not change that status
and do not copy replay-fixture signs into live configuration.

Final-wearable static poses can establish chip/housing-to-body orientation but
cannot alone establish an undocumented UCI phone/body frame. Locking the
complete transform requires evidence for both frames, including Y/Z
permutation and signs.

Upstream still owns BLE acquisition, units, axis mapping, causal filters,
normalization, window strides, and stream-health validation. This layer neither
implements nor alters that preprocessing. Only valid prepared windows should be
submitted. On a stream invalidation, call `bridge.stream_gap()` and reset/rebuild
the upstream buffers and filters as required by the signal contract. The bridge
discards activity smoothing history but preserves possible falls and emergencies.

## Integration conventions

- Use consistent naive datetimes and chronological inputs. Each model-output
  stream rejects duplicate or backward timestamps. Pair HAR70+/UCI outputs from
  the same window; do not substitute stale UCI context.
- HAR70+ confirmed state supplies activity duration. Time starts at confirmation;
  each next valid output credits only elapsed time to the previous stable state.
  No warm-up time, future time, or overlapping window duration is credited.
- A missing activity output resets smoothing and excludes the intervening period.
  The final observed interval ends at the last received output; risk calculation
  does not extrapolate activity beyond that timestamp.
- Each paired output with both smoothers ready contributes a shuffling
  observation. UCI's smoothed locomotion context defines eligibility, matching the
  locked requirement for persistent shuffling. Static context is excluded.
- Fall evidence merges using Step 3A's last-positive-window rule. Merged evidence
  updates peak/count without reopening a dismissed or emergency event. Only an
  explicit response resolves a fall. No response timeout or notification sender
  is introduced here.
- Fall output processing returns an immediate patient snapshot. Schedule routine
  15-minute recalculations in the application; no background scheduler is started.

## Restart continuity

Save `bridge.export_state()` as JSON and reload it using
`ModelOutputBridge.from_state(state)`. This separate versioned envelope includes
the patient state, contract, fall aggregation, smoothing buffers, tracker and
duration cursor. It preserves continuity when replaying subsequent outputs and
rejects a changed contract. The existing Step 3D patient-state schema is unchanged.
For a real acquisition restart with lost sensor/filter continuity, call
`stream_gap()` after restore and rebuild upstream filters/windows before inference.

Use state files produced by this application. Restoring only the old patient JSON
starts fresh output aggregation/smoothing; use the bridge envelope when continuing
an in-flight replay. Existing numerical `PFE_` IDs are skipped to avoid collisions.
