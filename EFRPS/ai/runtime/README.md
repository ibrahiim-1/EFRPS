# EFRPS decision runtime

Extracted from `ai/Notebooks/05_EFRPS_Decision_Engine.ipynb`, Step 3D.
Requires Python 3.10+ and NumPy. From the repository root:

```python
from ai.runtime import EFRPSPatientDecisionEngine, load_runtime_contract
from ai.runtime import save_patient_state, load_patient_state

contract = load_runtime_contract()
patient = EFRPSPatientDecisionEngine("patient-id")
```

Feed chronologically ordered, non-overlapping stable activity segments through
`add_activity_segment`, confirmed locomotion/shuffling observations through
`add_shuffling_observation`, and already aggregated possible falls through
`create_possible_fall_event`. Resolve events with `IM_OK`, `CALL_FOR_HELP`, or
`NO_RESPONSE`, then call `calculate_risk(now)`.

Use consistent naive datetimes as in the notebook. Daily mobility uses all stored
segments for that calendar day; callers must not insert future segments for live
snapshots. The synthetic verification intentionally reproduces the notebook's
complete-day fixtures. No inference, timeout scheduler, or Step 3A aggregator is
included in this extraction.

`save_patient_state(patient, path)` and `load_patient_state(path)` retain the
notebook JSON schema. The destination parent directory must exist. Existing state
files remain loadable. The original reload behavior reconstructs default segment
sources and default coverage settings; custom source/coverage extensions are not
introduced here.

Run `python -m ai.verification.verify_step3d` from the repository root. Verification
uses synthetic inputs and temporary state files, reproducing 0/34/74/80 and checking
full default-state and snapshot equality after reload.

Patient-record **projection** and **emulator-only publication** live in
`ai/runtime/records/` (see `RECORDS_PUBLICATION.md`):

```bash
python -m ai.verification.verify_record_projection
python -m ai.verification.verify_record_publication
```

These paths do not change scoring, models, or client write denial.

Recorded-sensor replay (SisFall file → live preprocess → real TFLite → publisher)
is documented in `SENSOR_REPLAY.md`:

```bash
python -m ai.verification.verify_sensor_replay
python -m ai.runtime.records sensor-replay --catalog walking_adl --emulator-host 127.0.0.1:8210 --seed-profile
python -m ai.runtime.records sensor-replay --catalog fall_train --emulator-host 127.0.0.1:8210 --seed-profile
# Isolated Firestore :8210 only. --seed-profile is a harness users document, not Auth.
```

Contract loading is explicit and read-only: as in Step 3D, it requires
`fall_risk_scoring_v1.maximum_score == 100`. Scores remain the tested V1 constants;
this loader does not interpret arbitrary contract changes as new thresholds.
Imports have no filesystem side effects. Models, preprocessing, notebook outputs,
contracts, and dataset Test-set methodology are untouched. These remain application
engineering heuristics, not clinically validated risk scores.
