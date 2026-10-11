# Recorded-sensor replay

Bounded milestone on the canonical `ai/` pipeline:

recorded SisFall IMU → `StreamPreprocessor` → real TFLite (`TFLiteRunner`) →
`ModelOutputBridge` / `EFRPSPatientDecisionEngine` → `PatientRecordPublisher`
→ isolated Firestore emulator.

This is **not** the synthetic `--scenario demo` helper, not a mock-interpreter
result, and not model-accuracy, clinical, or device validation. It is
**integration evidence on a training recording**.

`--seed-profile` writes a **harness-only Firestore `users` document**. It does
not provision a Firebase Auth account. The disposable Firestore emulator is
**not** a login-ready UI environment.

## UCI HAR Y/Z audit (unchanged contract)

Live UCI and paired activity stay **withheld**.

- Final-wearable static poses can establish chip/housing-to-body orientation,
  but **cannot alone** establish an undocumented UCI phone/body frame.
- Locking the complete transform requires evidence for **both** frames,
  including Y/Z permutation and signs.
- The contract status remains `PARTIALLY_LOCKED`. Replay-fixture
  `replay_uci_signs` are **not** copied into live configuration.

No `replay_uci_signs` override is applied on this path.

## Catalogued samples

Recordings are chosen from dataset metadata (split, activity code, binary
label, trial) **before** any model output is inspected.

| Field | Walking ADL (preserved) | Training fall (this extension) |
|---|---|---|
| Catalog | `walking_adl` | `fall_train` |
| Sample id | `sisfall_D01_SE06_R01_prefix_800` | `sisfall_F01_SE06_R01_complete` |
| File | `datasets/Raw/SisFall_dataset/SE06/D01_SE06_R01.txt` | `datasets/Raw/SisFall_dataset/SE06/F01_SE06_R01.txt` |
| Provenance | Public SisFall dataset (Sucerquia et al., 2017) | Same |
| Subject | `SE06` elderly (`SE`) | `SE06` elderly (`SE`) |
| Activity | `D01` walking slowly, trial `R01` | `F01` fall forward while walking caused by a slip, trial `R01` |
| Split | Training (`recording_split_manifest.csv`) | Training; first `SE06`/`F01`/`R01` row with `binary_label=1` |
| Slice | First 800 samples (independently justified ADL prefix) | **Complete** 3000-sample trial |
| Assigned timestamps | naive `2026-03-01T10:00:00` + 5 ms · n | naive `2026-03-02T10:00:00` + 5 ms · n |
| Nominal duration | **4.000 s** | **15.000 s** |
| First-to-last span | **3.995 s** | **14.995 s** |
| Dataset binary label | 0 (ADL) | 1 (fall) |
| Patient / install / state | `emu_patient_sensor_replay_001` / `install_sensor_replay_1` / `replay_state` | `emu_patient_sensor_replay_fall_001` / `install_sensor_replay_fall_1` / `replay_state_fall` |

Raw handling is the same for both: 9 ADC columns; first 6 kept (ADXL345 +
ITG3200); MMA8451Q discarded; acc `g` (`raw/256`); gyro `rad/s`
(`raw/14.375` °/s × π/180); 200 Hz. SisFall files have no wall clock.

If a raw file is missing, replay stops. Synthetic predictions are not
substituted. Different catalogs must not share allocation or evidence
identity; incompatible resume fails **before** publication writes.

## Command

From `EFRPS/`, against an **isolated** emulator (port **8210**, not the reserved
manual-test ports 8080/9099/8200/9200):

```bash
python -m ai.runtime.records sensor-replay \
  --catalog walking_adl \
  --patient-id emu_patient_sensor_replay_001 \
  --project-id demo-efrps-accounts \
  --emulator-host 127.0.0.1:8210 \
  --state-dir ai/evaluation/SensorReplay/replay_state \
  --install-id install_sensor_replay_1 \
  --seed-profile \
  --manifest-path ai/evaluation/SensorReplay/replay_state/run_manifest.json
```

Training-fall catalog (distinct identities; `--catalog fall_train` remaps the
walking defaults when they are left unchanged):

```bash
python -m ai.runtime.records sensor-replay \
  --catalog fall_train \
  --emulator-host 127.0.0.1:8210 \
  --seed-profile \
  --manifest-path ai/evaluation/SensorReplay/replay_state_fall/run_manifest.json
```

The command rejects reserved ports before seeding or publication. User
`replay_state` / `replay_state_fall` and exported manifests stay on disk until
you replace them; isolated suite runs use a fresh temporary directory and do
not touch them.

Disposable Firestore-only suites:

```bash
cd backend
npm run test:sensor-replay-emulator
npm run test:sensor-replay-fall-emulator
```

The walking suite runs two independent invocations (each first-publish +
resume). The fall suite runs **one** invocation: first publish, then resume.

Rerun without `--fresh-allocation` reuses the persisted allocation epoch,
document IDs, and **bound evidence**. A real-model request cannot resume a
mocked bundle (or the reverse); incompatible source/slice/clock, catalog,
model, or contract fingerprints are rejected before publication.

Harness `users` documents are created only when missing. An existing inactive
or non-patient profile is left unchanged and the run fails.

## Expected pipeline products

Thresholds and risk scoring are not adjusted. Report whatever the existing
live path emits. Compare the dataset binary label with runtime fall events
honestly:

| Dataset label | Runtime fall events | Comparison |
|---|---|---|
| 0 (ADL) | none | `no_fall_required` |
| 0 (ADL) | one or more | `unexpected_fall` |
| 1 (fall) | one or more | `detected` |
| 1 (fall) | none | `missed_detection` |

A missed detection is reported. Additional recordings are not searched, and
no fall event is forced. Patient responses, emergency outcomes, and
notification delivery are **not** invented. Time semantics are the assigned
naive 5 ms acquisition clock already used by the runtime.

Typical walking (`walking_adl`) products:

- SisFall windows inferred (typically 7 on the 800-sample slice)
- HAR70+ tensors prepared (typically 2) but not paired for activity decisions
- UCI windows: 0 in live mode
- Activity segments: typically none
- One finalized activity window covering the **3.995 s** first-to-last span
- Risk snapshot from `calculate_risk` at the last sample time

Typical training-fall (`fall_train`) products on the complete 3000-sample
trial: more SisFall windows (stride 100 after the first 200-sample window),
still 0 live UCI windows, and whatever events the locked 0.323 threshold
produces.

A dataset-label comparison of `detected` means a positive runtime fall event
existed on a fall-labeled training recording. It does **not** claim temporal
detection accuracy or alignment with the actual fall onset.

Latest isolated fall evidence (`npm run test:sensor-replay-fall-emulator` on
`:8210`, reused here because implementation did not change afterward):

- `verify_sensor_replay`: 22/22
- Complete trial: 3000 samples, 29 SisFall inferences, one `POSSIBLE_FALL`
  (`PFE_0001`); all 29 windows were positive. Onset alignment was not evaluated
- Published one activity window, one fall event, and one risk snapshot
- Resume reused the same allocation with three no-ops and no writes or updates
- Risk snapshot `LOW` / `final_score=0` is the existing engine result for an
  unresolved event with unavailable activity/mobility inputs
- Walking replay is preserved; its emulator E2E was not rerun

## Evidence classes

| Kind | What it is |
|---|---|
| `real_model_recorded_sensor_replay` | Recorded ADC → existing preprocess → on-disk TFLite → engine → publisher |
| `mocked_interpreter_wiring` | Same stages with a fake interpreter (unit tests only) |
| Synthetic `--scenario demo` | Hand-built engine fixtures; not this milestone |
| Model accuracy / clinical / device validation | Out of scope |
| Firebase Auth / login-ready UI | Out of scope; not provisioned here |

Persisted `sensor_replay_evidence.json` is bound to the allocation/bundle.
Resume never labels previously mocked or different outputs as the current
real-model result.

Populated UI on this isolated emulator is **not** claimed until a user inspects
it, and that emulator is not a login-ready Auth environment.

## Checks

```bash
python -m ai.verification.verify_sensor_replay
cd backend && npm run test:sensor-replay-emulator
cd backend && npm run test:sensor-replay-fall-emulator
```

An authenticated Flutter demonstration that publishes this same training-fall
recording under a real Auth-emulator Patient UID is documented in
`backend/RECORDED_FALL_AUTH_DEMO.md`. That path reuses this replay; it does
not add a second records implementation. Isolated Auth `9210` / Firestore
`8210` / web `5210` — it does not take over the reserved manual-test stacks.
