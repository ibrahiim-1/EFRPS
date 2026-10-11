# Recorded-sensor replay

Bounded milestone on the canonical `ai/` pipeline:

recorded SisFall IMU → `StreamPreprocessor` → real TFLite (`TFLiteRunner`) →
`ModelOutputBridge` / `EFRPSPatientDecisionEngine` → `PatientRecordPublisher`
→ isolated Firestore emulator.

This is **not** the synthetic `--scenario demo` helper, not a mock-interpreter
result, and not clinical or device validation. Live UCI HAR stays withheld
because the contract Y/Z signs are unresolved; no `replay_uci_signs` override
is applied.

`--seed-profile` writes a **harness-only Firestore `users` document**. It does
not provision a Firebase Auth account. The disposable Firestore emulator is
**not** a login-ready UI environment.

## Selected sample

| Field | Value |
|---|---|
| Sample id | `sisfall_D01_SE06_R01_prefix_800` |
| File | `datasets/Raw/SisFall_dataset/SE06/D01_SE06_R01.txt` |
| Provenance | Public SisFall dataset (Sucerquia et al., 2017) |
| Subject | `SE06` elderly (`SE`) |
| Activity | `D01` walking slowly, trial `R01` |
| Split | Training (`recording_split_manifest.csv`); not Test |
| Raw channels | 9 ADC columns; first 6 kept (ADXL345 + ITG3200); MMA8451Q discarded |
| Units after conversion | acc `g` (`raw/256`); gyro `rad/s` (`raw/14.375` °/s × π/180) |
| Sampling rate | 200 Hz (5 ms). SisFall files have no wall clock |
| Assigned timestamps | naive `2026-03-01T10:00:00` + 5 ms · n |
| Nominal duration | **4.000 s** (800 samples / 200 Hz) |
| First-to-last span | **3.995 s** (799 intervals) |
| Compatibility | SisFall 1×200×6 locked; HAR70+ windows form at 50 Hz; live UCI withheld |

If that raw file is missing, replay stops. Synthetic predictions are not substituted.

## Command

From `EFRPS/`, against an **isolated** emulator (port **8210**, not the reserved
manual-test ports 8080/9099/8200/9200):

```bash
python -m ai.runtime.records sensor-replay \
  --patient-id emu_patient_sensor_replay_001 \
  --project-id demo-efrps-accounts \
  --emulator-host 127.0.0.1:8210 \
  --state-dir ai/evaluation/SensorReplay/replay_state \
  --install-id install_sensor_replay_1 \
  --seed-profile \
  --manifest-path ai/evaluation/SensorReplay/replay_state/run_manifest.json
```

The command rejects those reserved ports before seeding or publication. User
`replay_state` and exported manifests stay on disk until you replace them;
isolated suite runs use a fresh temporary directory and do not touch them.

Disposable Firestore-only suite (two independent invocations, each with first
publish + resume):

```bash
cd backend
npm run test:sensor-replay-emulator
```

Rerun without `--fresh-allocation` reuses the persisted allocation epoch,
document IDs, and **bound evidence**. The manifest describes those published
records. A real-model request cannot resume a mocked bundle (or the reverse);
incompatible source/slice/clock, model, or contract fingerprints are rejected
before publication.

`emu_patient_sensor_replay_001` is a harness Firestore users document. Seed
creates it only when missing. An existing inactive or non-patient profile is
left unchanged and the run fails.

## Expected pipeline products

A walking-slowly ADL clip is **not** required to produce a fall or elevated risk.
Report whatever the existing live path emits:

- SisFall windows inferred (typically 7 on the 800-sample slice)
- HAR70+ tensors prepared (typically 2) but not paired for activity decisions
- UCI windows: 0 in live mode
- Activity segments: typically none
- One finalized activity window covering the **3.995 s** first-to-last span
  (nominal slice length 4.000 s). Zero segments is a valid unrecorded interval
- Risk snapshot from `calculate_risk` at the last sample time, including
  unavailable mobility/activity inputs as the engine produced them
- Fall events only if a SisFall probability reaches the locked 0.323 threshold

Thresholds and risk scoring are not adjusted for this milestone.

## Evidence classes

| Kind | What it is |
|---|---|
| `real_model_recorded_sensor_replay` | Recorded ADC → existing preprocess → on-disk TFLite → engine → publisher |
| `mocked_interpreter_wiring` | Same stages with a fake interpreter (unit tests only) |
| Synthetic `--scenario demo` | Hand-built engine fixtures; not this milestone |
| Clinical / device validation | Out of scope |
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
```
