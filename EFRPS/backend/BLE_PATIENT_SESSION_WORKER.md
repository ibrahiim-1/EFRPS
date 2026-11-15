# Gated BLE Patient session worker

Software milestone, 2026-11-15: optional BLE source connects to the existing
app-prepared Patient session/real-model/shared-incident path. Delivery is FAKE
only; storage local emulator only. Current physical mount is proposed_unverified:
operator command refuses before job/backend access, Bluetooth scan, code prompt,
model load or sender factory. Wireless preview success is not model readiness.

## Implementation

- `ai.verification.ble_patient_session_worker` selects `ble_sensor` and reuses
  USB worker account/link/approval, binding/lease, stale-version cleanup and
  publication checks. USB defaults/collections remain compatible; BLE uses
  `patientBLEMonitoringRuns/{run}` and `patientBLEInputEvidence/{run}`.
- Preparation reserves no fall/alert. First valid packet permits readiness;
  app must arm monitoring with location before model input can release an event.
  Revocation, stale worker, changed binding, disconnect, timing/range error or
  bad STOP refuses. Failed run needs explicit Prepare/new session; no auto resume.
- `BLEModelReader` owns one persistent asyncio runner for selected-device
  discovery, connection, polling, STOP and disconnect. Bleak imported only behind
  gate. Model warmed before opening heartbeat-bound BLE. Short worker ticks drive
  GATT; queue/heartbeat/timeout guards refuse stalls. This is not an independent
  background BLE service; physical worker scheduling is not yet verified.
- Preview values are discarded. Strict BLE raw-chip parser uses actual device
  time, fixed gyro bias and axis mapping once for model frames, rejecting bad
  timing/range BEFORE preprocessing. No fitting, fabricated clock or reuse after
  failure/completion. Hashes cover exact little-endian 20-byte packets, labelled
  `hashEncoding=ble_v1_little_endian_20_byte_packets`, unlike USB text hashing.
- Genuine model event and quality-checked STOP required for publication. Reserved
  deterministic incident ID joins fake push/email, approved closest hospital and
  saved response/history. Response remains **scripted Call for Help demo**.
- Patient API accepts pending/released BLE with fake delivery, exact approved
  link and fresh worker. Patient page accepts/labels BLE separately. No APK built
  because physical source is still mount-blocked; firmware unchanged.

## Current operator gate check

No firmware upload or emulator/backend restart needed for this checkpoint.
Do not edit mount status/add bypass flags. Existing preview still works.

Windows CMD, using existing Python/address/calibration variables:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"%EFRPS_PYTHON%" -m ai.verification.ble_patient_session_worker --fake-delivery --patient-uid "z85trbZrttQTJX1PVNjvM556r2m1" --address "%EFRPS_BLE_ADDRESS%" --calibration "%EFRPS_IMU_CALIBRATION%" --check-setup
```

Expected NOW: `FAIL physical_mount_not_verified_preview_only`. Agent ran this
against existing external calibration/proposed mount and observed the expected
refusal. No service/device/code prompt/model/provider access followed. BLE must
not show Patient monitoring ready on this mounting.

After a separately implemented/verified physical mount policy, removing
`--check-setup` starts the operator-bound fake-only worker. It asks once for the
current private BLE code BEFORE claiming a job/lease, retains only process RAM,
then listens for that Patient's queued session. Scan/connect occur only after
approved job and mount checks. `listening ... not_patient_ready` is not readiness.
Board reset requires restarting CLI with new code plus explicit new run. This
future physical BLE/model/phone flow has NOT been tested.

## Focused evidence — 2026-11-15

ONE integrated offline test passed in **4.712 seconds**:

```cmd
"%EFRPS_PYTHON%" -B -m ai.verification.verify_ble_patient_worker
```

Reuses catalogued SisFall, inverse-mapped into synthetic signed i16 BLE registers
without clipping/fitting. Real BLE reader/strict adapter, frozen TFLite and shared
worker code; internal test-only recorded mount object cannot be loaded from
operator JSON/CLI. Real Mount gate tested separately with untouched profile.

Verified: 417 captured packets, exact binary SHA256 and checked STOP; real TFLite
PFE_0001; one shared incident; fake FCM/email once; closest approved hospital
access/acknowledge/preparing/dispatch; matching Patient/Caretaker history; no
duplicate sends after restart; exact approval/link, stale-lease CAS, disconnect,
graceful shutdown, explicit renewal/no resume, repeated Prepare/run reuse and
first-packet readiness. No fall just to reserve a session. Live delivery rejected.
Strict pre-model timing/STOP refusal also checked. USB default source/path asserted.

Storage in-memory, auth fake, GATT fake, recording synthetic on this transport,
actual model/processor. No emulator mutation, OAuth, credential read, BLE scan/
connect, physical fall or FCM/SMTP sends. Windows internal asyncio wakeup pairs
preinitialized before type-preserving all-new-socket denial; zero loop exceptions
asserted. Earlier failed/noisy harness runs corrected, not counted as clean passes.
Physical BLE backend/long-duration worker scheduling remain untested.

Affected Patient Dart format unchanged; single-file `flutter analyze --no-pub`
passed (no issues, 26.9 s). No APK/firmware rebuild or unchanged full suites.
Earlier real 20-second BLE/reset evidence is separate from this fake model test.

## Next boundary

Rigid/final lower-back mounting, body axes/signs and physical timing/range in
that fixed orientation must be validated BEFORE an approved mount policy exists.
Until then use standalone BLE PREVIEW only. This adds a gated connection, not
physical model readiness, worn-device reliability, daily-use deployment or live
emergency delivery authorization. Raw captures/credentials remain outside Git.
