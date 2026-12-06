# Gated BLE Patient session worker

For the controlled real family email rehearsal, see
[Real test email from a confirmed BLE event](FAMILY_EMAIL_ALERT_DEMO.md#real-test-email-from-a-confirmed-ble-event--2026-11-21).
The ordinary `--fake-delivery` command remains the default rehearsal path.

## Sharp-impact bench rehearsal — 2026-12-06

- The worker reports `ble_model_timing_gap` for a device sample interval outside
  2.5–7.5 ms. The diagnostic includes the sample index and interval. It reports
  `ble_model_sensor_near_range` separately, with acceleration and gyroscope flags.
  Packet loss, clock resets, heartbeat failures and disconnects still refuse the
  run. Operator preparation starts a new run after a refusal.
- In `--fake-delivery` mode, the worker quarantines near-range samples and resets
  both model windows and activity tracking across them. The original packets still
  count towards the STOP check and evidence hash. A near-range acceleration
  sample can open the existing 20-second possible-fall prompt when the mounted,
  armed sensor had a stable pose before it and settles at least 35° away within
  one second. Each stable pose requires 200 ms. Near-range gyro alone or a pulse
  without the change in pose leaves monitoring armed.
- Dismissal continues the same session. Help or timeout can release a fake-delivery
  incident after a quality-checked STOP. Its proof identifies `bench_impact_rule`
  and leaves SisFall metrics empty. It is excluded from the verified fall count
  on the risk dashboard. The live-family-email worker retains strict range
  validation and uses SisFall for its confirmation prompts.
- Automated verification passed 29 Python tests spanning fake GATT, the reviewed
  mount policy, the frozen SisFall model, and the confirmation processor. The
  impact test supplied synthetic samples and used in-memory records. It checked
  that a gyro-only sample and an impact with unchanged pose open no prompt, that a
  corroborated impact opens the prompt, and that dismissal keeps the stream alive.
  A second impact exercised Help, exact packet hashing, STOP and one fake send
  per delivery channel. The reviewed-mount test used mocked SMTP.
- Physical verification uses a fresh fake-delivery run with the enclosure upright
  and still for a second. Tip it quickly onto its side on a padded surface, with
  the power cable secured, then leave it still. Compare the console's diagnostic
  and prompt with a separate run for a power/BLE interruption. This heuristic
  needs valid readings on both sides of the impact. Physical sharp-impact
  detection and its false-alarm rate remain unverified.

## Continuous BLE monitoring and authenticated Stop — 2026-11-21

The updated presentation app requests continuous BLE monitoring when the
Patient starts a prepared BLE run and the phone confirms location. The
10-minute preparation window still applies before arming. The armed
three-minute limit, 13-minute acquisition cap, and Android service timeout
are skipped for the opted-in BLE session. Older app versions, USB, and
recorded demos retain their bounded behavior.

The Patient dashboard and Android notification both send Stop for the
current authenticated run. The backend checks the active Patient, approved
link, run binding, and fake BLE source, then atomically marks the job and
sensor run stopped. An unanswered prompt is cleared. A committed emergency
response retains its publication and location flow. The worker closes the
reader and uses a fresh run for the next explicit preparation. A duplicate
Stop is safe and a stale run cannot stop a newer one. The mount evidence,
fixed bias, packet checks, heartbeat, and fake-only delivery still apply.
A confirmed fall still ends that acquisition for the existing incident
handoff. A BLE disconnect still requires a fresh preparation.

One integrated test passed in 11.8 seconds with synthetic clocks, in-memory
storage, fake auth and GATT, and the frozen TFLite fall model. It checks continued inference past
15 minutes, no inference after Stop, reader disconnect, a concurrent
heartbeat, duplicate and stale Stops, fresh preparation, the legacy
deadline, and a confirmed fall after the old timer with one fake delivery.
Flutter static analysis and the Android debug build passed. The APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-ble-continuous-debug.apk`,
package `com.example.efrps_mobile`, SHA-256
`60f5e756c0854beaec48abf6e9487e8feb8a0a7f3a0e65a2949129fbd7b5daf0`.

For the phone check, install the updated presentation APK and restart the
authenticated backend and fake BLE worker. The worker prints
`preparation_window_seconds=600 armed_monitoring=continuous`. Prepare and
start one fresh BLE session, lock the phone for 15 minutes, and check the
session is still ready before pressing Stop. The existing inspector then
reports `reason=preparation_stopped`. Open **Prepare next demo session** to
check that a new BLE connection can claim a new run.

### Physical locked-phone check — 2026-11-21

The operator reported locking the phone for the 15-minute rehearsal and
posted inspector output showing the same BLE run `772a3468…` was still
streaming and ready with fake delivery. A read-only emulator check confirmed
continuous BLE was enabled and the worker was fresh 1,069 seconds after the
run was armed. The operator then reported `FAIL preparation_stopped` after
pressing Stop. The run and preparation were both stored as stopped, 1,092
seconds after arming, with no published incident.

The operator prepared and armed `520dac0e…`. A read-only emulator check
confirmed it was streaming and ready with a fresh worker, fake delivery,
and the same worker ID as the stopped run. The original run stayed stopped
and neither run had a published incident. The next workflow change is to
launch the worker under the Windows user's saved pairing context and combine
preparation and arming into one Patient action.

## Separate preparation and armed deadlines — 2026-11-17

User reported Ready to start followed by Patient monitoring unavailable before
arming. Selected read-only live-emulator evidence for run
e150d3e5f1d7438281fbfb66a7f22f65 showed ready/streaming at 16:39:01 UTC,
monitoring waiting, then failed at 16:39:28.516805 UTC; no published case.
Preparation was created at 16:36:06.631519 UTC (includes model/discovery startup).
User-provided worker output reported 36,019 received samples, host queue high
water 214, ValueError with the old generic reason. Board reported code 6 at
36,554 samples, queue high water 2, zero notification retries. These counts
match the worker's unconditional 180-second acquisition cutoff (36,000 samples
at 200 Hz); the later board watchdog is consistent with host teardown. The old
log did not preserve the exact ValueError text, so the later watchdog is not
claimed as an independently proven second transport defect.

Fix: the shared USB/BLE worker now allows a bounded 10-minute preparation
acquisition. The existing 3-minute armed monitoring window still starts at the
phone's saved readyAt; waiting no longer consumes it. An absolute 13-minute
device-time acquisition cap remains. Waiting samples never enter the model.
These are demo deadlines, not continuous daily-use monitoring. Worker freshness,
phone/location health, BLE watchdog, bounded queues, strict sample quality,
mount/evidence/fixed-bias gates, explicit renewal and fake-only sends remain.
Startup prints both deadlines. Timeout and model-quality errors now retain
their allowlisted reason in CMD 4, without printing raw exception text or codes.

Validation: ONE offline integrated `verify_ble_mount_policy` test passed in
11.603 s. Synthetic lifecycle clocks/readers stayed ready at preparation 181 s
and 599 s; arming at 599 s stayed ready through armed 179 s and expired at
180 s. Unarmed 600 s and absolute device 780 s refused before model input;
no incident/provider call occurred in those deadline scenarios. The existing
background watchdog/overflow check, real frozen TFLite/PFE_0001 (414 synthetic
GATT packets), same-incident fake push/email/hospital/history, disconnect,
explicit renewal and mount/tamper/device/bias/scope checks also passed. This is
synthetic timing evidence, not a measured 10-minute physical BLE run. Initial
sandbox attempts were interrupted after Windows asyncio's internal loopback
socketpair stalled; the completed run permitted that bootstrap while the
integration fixture still denied new network socket creation.

Physical rerun is pending. No firmware/APK changes, radio operation, credentials/provider access
or emulator writes were made by the agent. Recovery requires restarting only
CMD 4 to load this Python change, entering the current board code privately,
then explicitly preparing a new session on the phone. Do not reset saved state
or resume the failed run. Next boundary remains the physical BLE/model event
and fake shared flow, not a claim of worn-device accuracy.

## User-run physical readiness recovery — 2026-11-16

After ff17a4f, user started monitoring/locked the phone and pasted the read-only
current-session inspector: ble_sensor / fake, workerFresh=True,
sessionState=streaming, monitoringStatus=ready, incidentPublished=False. See
[BLE_PATIENT_PHONE_REHEARSAL.md](BLE_PATIENT_PHONE_REHEARSAL.md) for the exact
reserved run/incident and evidence classification. This is the short physical
readiness checkpoint; it is not a measured long-duration BLE run, physical fall
detection, published emergency or provider-receipt test. Agent did not operate
the phone/radio or write the emulator. No new code/tests/builds required; earlier
focused fake-model evidence remains separate. Next boundary is physical-model
event to the fake shared flow, preserving every mount/link/readiness/quality
gate and avoiding a person fall. User instructed to Stop monitoring after this
snapshot; stop/cleanup outcome is not yet evidenced.

## Host-heartbeat scheduling correction — 2026-11-16

User's first BLE/phone preparation briefly became ready, then failed. Operator
Serial Monitor evidence: revision 3, interval 11.25 ms, latency 0, MTU 23;
`BLE_STREAM_ABORT code=6 samples=1652 queue_high_water=2`, notify status/code 0,
retries 0, followed by disconnect. Code 6 is the firmware's unchanged 3-second
host-heartbeat watchdog. TensorFlow startup/deprecation messages are separate
from this failure. Agent read-only selected emulator state showed failed
ble_sensor/fake preparation, sensor state failed, monitoring waiting and no
published case/input evidence. No emulator data was modified for diagnosis.

Previously synchronous model/backend work stopped the reader's asyncio loop
between polls. The BLE model reader now owns a background thread/asyncio loop
for discovery, GATT receive/PING/STOP/disconnect. Model and authority/storage
work remain on the worker thread. A bounded 2048-packet RAW queue connects them;
overflow refuses rather than dropping data or extending the watchdog. Existing
512-notification transport bound remains. Already queued notifications drain
without an extra asyncio task per packet. The worker drains received bursts
(up to 1024 frames, returning when empty) between authority/lease checks.
Transport/worker errors emit a restricted status summary, never raw exceptions,
pairing code, packets or credentials. Failures still require explicit Prepare;
mount/file/bias/link/fake-only gates, real device timestamps and exact STOP/hash
checks remain. No firmware or APK change is required for this correction.

Focused automated evidence: ONE offline integrated `verify_ble_mount_policy`
test passed in 32.383 s. A real-wall-time 3.4-second blocked consumer with fake
GATT retained PINGs without watchdog expiry; exact packet hash/count/STOP match,
bounded overflow refuses and background threads close. Existing synthetic
evidence policy, real frozen TFLite/PFE_0001 (413 captured synthetic packets),
same-incident fake push/email, hospital response and Patient/Caretaker history
passed. Network socket creation is denied after preinitializing Windows internal
wakeup pairs; no Bluetooth, real Auth, provider sends or emulator writes.
Synthetic sample timing is not physical 200-Hz evidence. Initial fixture runs
failed because Windows asyncio can fire sub-resolution sleep timers early;
the fixture now checks elapsed wall time before producing each batch. Those
failures are not counted as passes.

The recovery procedure was to restart only CMD 4 with the same command/current
hidden code, explicitly prepare a new Patient session, then arm with current
location. The short-check result is now recorded above. Emulator/backend/APK/
firmware and saved state were to be kept. Sustained operation, worn-device
reliability, fall accuracy and real emergency delivery remain unverified.

## First physical phone rehearsal preparation — 2026-11-16

The BLE-capable presentation APK is now built/copied as
`app-presentation-ble-demo-debug.apk` (42.9 s build; package metadata/hash checked).
Prior named APK preserved. Installation and physical worker/phone test pending.
Step-by-step fake-only setup: [BLE_PATIENT_PHONE_REHEARSAL.md](BLE_PATIENT_PHONE_REHEARSAL.md).
Read-only current-run selector now supports BLE/USB reservations and published
cases, retaining exact approved-link/binding/version checks and no writes. ONE
focused fake-storage test passed in 0.007 s. No actual emulator/backend/BLE/
phone/provider operation performed. Earlier policy/model evidence reused.

Software milestone, 2026-11-15: optional BLE source connects to the existing
app-prepared Patient session/real-model/shared-incident path. Delivery is FAKE
only; storage local emulator only. The default physical mount remains
proposed_unverified and refuses before job/backend/device/model access.
After the user's 2026-11-16 combined physical check, an explicit reviewed-evidence
option can authorize BLE bench model input only, as described below. Wireless
preview success alone is not model readiness or production approval.

## Evidence-bound bench policy — 2026-11-16

Committed `hardware/mounts/lower_back_belt_v1.ble-bench-policy.json` binds the
reviewed combined report/raw/body-preview hashes, original calibration report/
raw hashes, unchanged proposed-mount bytes, device selection, source=ble_sensor
and delivery=fake. No raw capture, pairing code or credential is committed.
The original proposed JSON/status and generic Mount refusal remain unchanged.
There is no CLI flag to create a policy or set arbitrary verified status.

`--mount-evidence` loads ONLY the repository-reviewed policy, checks all hashes,
reparses exact raw metadata/sequence/device timing/range/STOP, recomputes fixed-
bias/body values and all combined pose/turn/cue checks. Embedded report paths
must match derived sibling filenames and are never followed for arbitrary reads.
Missing/changed/partial evidence, changed calibration/mapping, wrong board
address or policy source/delivery refuses BEFORE prompt, scan, storage or model.
Address selection is an operator binding, not cryptographic hardware identity.

Authorized mounting is immutable in memory, scope=bench_verified_ble_fake_only.
The reader checks the exact bound bias before construction/input; the wrapper
also refuses a changed bias on each mapped frame. Reviewed files are rehashed
at job claim/reader open and before durable publication, not 200 times/second.
Active input uses fixed in-memory values, never reloads changed files midstream.
Source/delivery/account/link/lease/location/timing/disconnect guards remain.
Original generic USB operator command is still mount-blocked.

Read-only actual setup check (no Bluetooth/backend/model/code prompt):

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.ble_patient_session_worker --fake-delivery --patient-uid "z85trbZrttQTJX1PVNjvM556r2m1" --address "14:63:93:93:D2:5E" --calibration "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json" --mount-evidence "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-ble-20261116-173307-5d50569b.ble.json" --check-setup
```

Observed: `ble_worker_setup=passed scope=bench_ble_fake_only no_device_or_backend_access`.
Without --mount-evidence the original expected refusal below still applies.
Keep reviewed external files in place; a relocated/regenerated report must not
silently replace the pinned evidence. Physical remounting/sensor replacement
requires renewed physical checks/policy review; file hashes cannot detect an
unreported physical move. Standalone previews continue to say model_ready=False;
worker configuration separately records bench_model_input_allowed=True and all
policy/evidence/calibration hashes. This is not daily-use/clinical reliability.

Next manual boundary: prepare the BLE-capable presentation APK and existing
authenticated backends/ports, run the authorized worker without --check-setup,
then prepare/arm one Patient session with current location. No radio/device or
physical BLE/model/phone operation was performed for this policy milestone.
Only fake delivery is available. Do not trigger a person fall to create an event.

## Implementation

- `ai.verification.ble_patient_session_worker` selects `ble_sensor` and reuses
  USB worker account/link/approval, binding/lease, stale-version cleanup and
  publication checks. USB defaults/collections remain compatible; BLE uses
  `patientBLEMonitoringRuns/{run}` and `patientBLEInputEvidence/{run}`.
- Preparation reserves no fall/alert. First valid packet permits readiness;
  app must arm monitoring with location before model input can release an event.
  Revocation, stale worker, changed binding, disconnect, timing error or
  bad STOP refuses. Failed run needs explicit Prepare/new session; no auto resume.
- `BLEModelReader` owns one background asyncio runner for selected-device
  discovery, connection, polling/PING, STOP and disconnect. Bleak imported only
  behind gate. Model warmed before opening heartbeat-bound BLE. Synchronous
  model/backend calls cannot suspend that loop; bounded queues and the original
  heartbeat/timeout guards still refuse unhealthy acquisitions. Physical recovery
  after the scheduling correction has the short-check result above; sustained
  operation remains unverified.
- Preview values are discarded. Strict BLE raw-chip parser uses actual device
  time, fixed gyro bias and axis mapping once for model frames. Bad timing refuses
  the run. Near-range handling is described above. No fitting, fabricated clock or reuse after
  failure/completion. Hashes cover exact little-endian 20-byte packets, labelled
  `hashEncoding=ble_v1_little_endian_20_byte_packets`, unlike USB text hashing.
- A SisFall or eligible fake bench impact event and quality-checked STOP are required for publication. Reserved
  deterministic incident ID joins fake push/email, approved closest hospital and
  saved response/history. Response remains **scripted Call for Help demo**.
- Patient API accepts pending/released BLE with fake delivery, exact approved
  link and fresh worker. Patient page accepts/labels BLE separately. Its earlier
  source change was analyzed but not built into a new APK at that checkpoint;
  the first physical BLE phone rehearsal needs that build. Firmware unchanged.

## Current operator gate check

No firmware upload or emulator/backend restart needed for this checkpoint.
Do not edit mount status/add bypass flags. Existing preview still works. This
legacy command deliberately omits --mount-evidence and remains a refusal check.

Windows CMD, using existing Python/address/calibration variables:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"%EFRPS_PYTHON%" -m ai.verification.ble_patient_session_worker --fake-delivery --patient-uid "z85trbZrttQTJX1PVNjvM556r2m1" --address "%EFRPS_BLE_ADDRESS%" --calibration "%EFRPS_IMU_CALIBRATION%" --check-setup
```

Expected NOW: `FAIL physical_mount_not_verified_preview_only`. Agent ran this
against existing external calibration/proposed mount and observed the expected
refusal. No service/device/code prompt/model/provider access followed. BLE must
not show Patient monitoring ready on this mounting.

With the valid reviewed --mount-evidence option above, removing --check-setup
starts the operator-bound fake-only worker. It asks once for the
current private BLE code BEFORE claiming a job/lease, retains only process RAM,
then listens for that Patient's queued session. Scan/connect occur only after
approved job and mount checks. `listening ... not_patient_ready` is not readiness.
Board reset requires restarting CLI with new code plus explicit new run. This
future physical BLE/model/phone flow has NOT been tested.

## Focused policy evidence — 2026-11-16

ONE integrated test passed in 5.596 s:

```cmd
"%EFRPS_PYTHON%" -B -m ai.verification.verify_ble_mount_policy
```

Synthetic stationary/combined evidence through the real policy verifier and
fake BLE, genuine frozen TFLite/PFE_0001, 417 packets, in-memory auth/storage,
same shared incident/fake push/email/hospital response/history passed. Original
unverified gate and previous lease/link/disconnect/readiness/restart checks
remain. All seven artifact mutations, wrong bias/board/scope/source/delivery/
protocol/digest, status-only approval, report-path substitution and changed-file
publication refuse before inappropriate factories/publication. No physical BLE,
phone UI or live sends. Actual read-only capture preflight above is separate.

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

The controlled fixed-enclosure axes/signs/timing check has passed and the scoped
bench policy above is implemented. Physical BLE/model/Patient-worker scheduling,
worn-device reliability, fall accuracy and live emergency delivery remain
unverified. No new APK/firmware build was needed for this backend-only policy
checkpoint; the earlier BLE-capable Patient UI change must be included in the
presentation APK before the first physical worker/phone rehearsal (the dedicated
BLE build is now prepared above). Raw captures/
credentials remain outside Git.
