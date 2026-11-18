# BLE sensor preview — easy Windows steps

## Operator saved-code / charger rehearsal — 2026-11-18

User reported revision 4 ready with pairing=persistent, then supplied successful
20-second preview summaries for both commands:

- Initial `--save-pair-code`: encrypted save/board_auth_pending, followed by
  preview_completed; capture stem `mpu6500-ble-20261118-182349-99781060`.
- After instructions to disconnect laptop USB and power from the Samsung charger,
  `--use-saved-pair-code` printed loaded/windows_user_protected with no code prompt,
  followed by preview_completed; stem `mpu6500-ble-20261118-182622-bc528059`.

Both pasted summaries report 4,010 samples, 200.0698872212683 Hz, timing_ok=True,
zero abnormal intervals and zero near-range samples, model_ready=False. This is
user-reported physical preview evidence. The agent has not independently observed
the power-source switch, inspected these external files or read the saved code.
Matching statistics alone do not establish independently measured charger power
or full wearable/model readiness. Existing automated evidence is reused below;
this documentation checkpoint does not rerun suites or rebuild firmware/APK.

Next boundary: start CMD 4 with the same scoped mount evidence, --fake-delivery
and --use-saved-pair-code; prepare a fresh Patient session. Listening alone is not
Patient readiness. Charger-powered Patient streaming/model publication and fresh
locked-phone incident location/Hospital dispatch remain unverified manual steps.

## Persistent charger pairing — 2026-11-18

Revision 4 replaces per-boot RAM codes with one random per-device code in NVS
(`efrps-ble` / `pair-v1`). It loads without rewriting on subsequent cold boots;
failed/corrupt storage refuses BLE startup instead of silently changing identity.
No code is printed automatically. USB-only `SHOW_PAIR` reveals it locally when
disconnected and acquisition is idle. `ROTATE_PAIR` explicitly replaces it in
that same idle state and requires saving the new code on the laptop. These
commands use the Serial Monitor at 460800 baud / New Line. No source-code secret.

Both preview and Patient worker accept mutually exclusive `--save-pair-code`
and `--use-saved-pair-code`. Save prompts privately, validates format, and
atomically saves/replaces only a Windows current-user DPAPI-encrypted,
address-bound record at `%LOCALAPPDATA%\EFRPS\ble-pairing\<address-without-colons>.dpapi`.
Save is explicit and reports board_auth_pending: correct board authorization is
only established by subsequent successful BLE capture. Load never prompts or
falls back to a code on missing/corrupt/mismatched records. Default without flags
still prompts for a RAM-only laptop code. Check-setup and the model mount gate run
before any saved-code access. No pairing data enters reports/proofs or Git.

This retains the existing application token over trusted-proximity GATT; it is
NOT encrypted BLE bonding or a production anti-replay security upgrade. NVS here
is not encrypted flash. Anyone able to read firmware flash/local serial or sniff
the existing unencrypted link is outside this bench security boundary. Do not
reuse the code for any account. Current-user DPAPI protects the laptop copy at
rest, not from processes already running as that user. Charger removes only the
power cable to the laptop; model/backend still run there. Fresh session required
after loss of power/connection; no automatic monitoring resume is added.

Operator sequence (one step at a time):

1. Stop phone monitoring and CMD 4 worker. Keep emulator/backend state. In Arduino
   open the repository BLE sketch below, COM13 / ESP32C3 Dev Module / USB CDC On
   Boot Enabled / Core Debug Level None. Upload revision 4 with normal NVS-preserving
   settings (Erase All Flash disabled). No new APK is required for pairing.
2. Serial Monitor 460800 / New Line: expect `BLE_READY revision=4 ... pairing=persistent`.
   Send `SHOW_PAIR`, privately copy the code. Do not post it or a screenshot.
3. From CMD in EFRPS, run this ONE initial still preview and enter that code at
   the hidden prompt (actual code never goes in the command):

   ```cmd
   "C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.stream_mpu6500_ble --address "14:63:93:93:D2:5E" --calibration "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json" --seconds 20 --save-pair-code
   ```

4. Only after preview_completed/timing_ok=True, disconnect ESP32 from laptop and
   power its USB-C port from the genuine 5V-capable charger. Keep the enclosure
   supported safely. Normal power cycling preserves NVS. A full flash erase,
   rotation, different board/address or Windows user requires reprovisioning.
5. Start the existing CMD 4 fake worker with the same patient/calibration/mount
   evidence arguments and append `--use-saved-pair-code`. Expected
   `ble_pairing=loaded windows_user_protected` then the fake-only listening line,
   without a prompt. Prepare a fresh Patient session to establish the actual
   charger-powered BLE connection. Missing file => reconnect USB, SHOW_PAIR,
   and explicitly save again. Do not bypass mount evidence or change delivery.

Automated milestone evidence: ONE integrated check passed in 16.884 s. Actual
production C++ persistence policy executed with synthetic NVS via installed
NDK/Node WASM (create, cold reload without rewrite, corruption/refusal, rotation,
open/write/read failures). Actual Windows current-user DPAPI protected synthetic
codes in a temporary test directory (save/load with no prompt, address binding,
tamper refusal, failed-save preservation, explicit replacement). Each fresh
reader in the existing synthetic GATT/real frozen TFLite/shared-flow rehearsal
loaded that saved code: 408 packets, PFE_0001, fake push/email once, matching
Hospital/history, disconnect/renewal and mount/device/bias/scope refusal passed.
In-memory backend/fake auth and synthetic transport: no actual board, code,
BLE radio, phone UI, live emulator mutation or real provider sends were used.
Physical NVS cold boot, charger compatibility and radio capture remain manual.
No unchanged suites or APK rebuild. Revision 4 firmware compiled successfully
with the already installed ESP32 core 3.3.12 / ESP32C3 Dev Module / CDC enabled:
662,815 program bytes, 19,808 global bytes. Initial sandbox compile saw a
redirected empty Arduino directory and failed before compiling; using the
installed environment passed without installing dependencies or uploading.

References: [Espressif Preferences/NVS](https://docs.espressif.com/projects/arduino-esp32/en/latest/api/preferences.html),
[Microsoft current-user DPAPI](https://learn.microsoft.com/en-us/windows/win32/seccrypto/example-c-program-using-cryptprotectdata).

## Evidence-bound BLE bench model policy implemented — 2026-11-16

The physical combined result below now has a separate reviewed BLE bench policy
(`hardware/mounts/lower_back_belt_v1.ble-bench-policy.json`). It pins the exact
combined report/raw/body-preview hashes, original stationary calibration/raw,
unchanged mount bytes and explicit device selection. Original proposed profile
and generic Mount/USB operator refusal are unchanged. No arbitrary verified
status/override flag: --mount-evidence verifies the repository policy, reparses
raw acquisition/STOP, recomputes fixed-bias body values and every combined check
before authorizing only BLE + emulator + fake-delivery model input. Raw/private
files remain external. Physical remounting cannot be detected by file hashes and
requires operator disclosure/new validation; this is a bench policy, not proof
of worn reliability, clinical fall accuracy or authenticated silicon identity.

ONE final integrated test passed in 5.596 s: synthetic valid stationary/combined
files through the actual verifier, then fake BLE/real frozen TFLite and shared
Patient/session/incident/fake push/email/hospital/history flow (417 packets,
real PFE_0001, one incident, saved dispatch/history). Tests reject changes to all
seven bound artifacts, wrong device/bias/source/scope/protocol/delivery/digest,
status-only profile edits, relocated report-path substitution and publication
after evidence mutation. Existing first-frame readiness/link/lease/disconnect/
renewal/restart/fake-only checks retained. Original proposed gate still refuses.
In-memory storage/auth, synthetic GATT/evidence only; no physical board or UI.
Final guards were added after an earlier 13.794 s pass; final evidence is 5.596 s.

Actual external reviewed capture also passed read-only --check-setup with
scope=bench_ble_fake_only, no device/backend/model/pair-code prompt. This actual
artifact preflight is separate from the synthetic model rehearsal, not a
physical BLE-to-model pass. Bound file hashes rechecked at job claim/reader open
and before publication; active frames use immutable mapping/bias. Proof config
records scoped bench authorization and evidence/policy hashes. Standalone
preview still reports model_ready=False.

No APK/firmware build, unchanged suites, agent BLE operation, credential read,
provider send or emulator mutation. Next boundary: BLE-capable presentation APK
and operator physical BLE/Patient-worker rehearsal with fake senders, current
location and safe bench motion, no person fall. Setup/limitations:
[BLE_PATIENT_SESSION_WORKER.md](BLE_PATIENT_SESSION_WORKER.md#evidence-bound-bench-policy--2026-11-16).

## Physical combined enclosure pose/turn capture passed — 2026-11-16

User performed ONE guided lower_back_combined_v1 capture in the reported fixed
lower-back enclosure. Operator output: preview_completed, combined_mount_check
passed, 10030 samples, 200.05046641539843 Hz, no abnormal intervals/near-range
samples, model_ready=False and bias_refit_on_movement=False. Each positive body
turn and initial/final pose passed. Integrated gyro vectors (rad):

- X: [1.5101,-0.1338,0.0420].
- Y: [0.0912,1.6436,-0.1157].
- Z: [0.1496,0.0205,1.6006].

Agent read ONLY supplied external `mpu6500-ble-20261116-173307-5d50569b`
report/raw/body-preview and the existing fixed-bias calibration source read-only.
Reparsed all 10030 raw rows through the strict preview parser with the current
mount/fixed bias: contiguous sequence, exact session/count STOP, 50.132350 device
seconds, intervals 3.857..5.985 ms, identical rate, zero abnormal/near-range
samples. Every saved body-preview timestamp/value matches recomputation (1e-12
absolute tolerance). Re-running the combined checker in memory reproduced the
entire saved result, including poses/angles and all 12 recorded cues; maximum
reported host/device cue drift 0.066 s, prompt_timing_ok=True. Cue times are
captured host metadata, not independently observed physical operator actions.

Evidence: user-performed physical capture plus read-only artifact reanalysis;
prior photo/upright, fake-GATT and fake-model worker evidence remain separate.
This closes the controlled bench body-axis/sign/turn check for this fixing/map;
not worn/belt reliability, fall accuracy, precision calibration or physical
model-worker verification. No source/policy change, unchanged suite/rebuild,
agent radio/device/provider/emulator operation or credential read. Captures and
private material remain outside Git. Mount.require_model_ready is STILL closed.

Next: implement an explicit bench-verified mount policy bound to this mounting,
mapping/calibration and evidence, retaining rejection of unverified/changed input.
Then separately run the physical BLE-to-Patient worker with fake senders; this
capture alone does not enable inference or authorize live emergency delivery.

## One guided combined mount capture implemented — 2026-11-16

Optional --combined-mount-check now runs ONE 50-second BLE capture with live
device-time cues for positive body X/Y/Z turns, return-to-upright intervals and
static endpoint holds. Existing [+x,-y,-z] guide only; other mappings refuse
before radio/prompt. Already-saved gyro bias is applied once; integration does
not fit/subtract a new baseline. Exact sequence/clock/range/STOP checks remain;
delayed/missing cues, wrong signs/cross-axis totals or moving/incorrect hold
poses refuse the combined result. Valid transport files remain valid even if
the physical check refuses; interrupted captures remain partial. Reports and
CLI keep model_ready=False; Mount.require_model_ready is unchanged/closed.

ONE integrated synthetic fake-GATT test passed in 10.060 s, using the actual
reader/capture/files with 10001 acquisition packets for the clean run, u32
rollover, nonzero synthetic saved bias, three signed turns and endpoint poses.
Wrong sign, cross-axis movement, moving hold, late cues and disconnect all
refuse; interrupted raw CSV has no STOP and stays partial; ordinary preview
mode still completes without adding a combined result. Synthetic private-code
fixture is absent from report/output. Initial slow Windows debug test runner
was stopped without a pass claim; final bounded non-debug runner completed.
CLI help and diff whitespace check passed. No unchanged suites, firmware/APK
build, physical board/radio/credential access or emulator/provider operation.

Physical combined capture is PENDING; prior user upright capture/photo evidence
remains separate. No gate/policy approval follows from this software milestone.
Operator command and movement sequence:
[BLE_COMBINED_MOUNT_CHECK.md](BLE_COMBINED_MOUNT_CHECK.md). Next: operator runs
this one combined capture in the fixed enclosure and supplies summary/report;
inspect measured results before implementing any verified physical mount policy.

## Fixed enclosure upright alignment — 2026-11-16

User supplied a close-up of perfboard fixed in a plastic housing. The sensor's
printed X arrow points image-right and Y image-up; user says it will retain this
orientation on the lower-back belt, with the component face pointing away from
the wearer. Intended chip +X=wearer-right, +Y=head, +Z=backward matches the
existing proper rotation body_from_chip=[+x,-y,-z]. This is photo-supported
layout plus operator-reported placement, not worn-device/mechanical approval.

User then performed the requested upright/still BLE preview. External capture
`mpu6500-ble-20261116-171458-f6f079da` reports preview_completed, 4010 samples,
200.04736466913045 Hz, timing_ok=True, no abnormal/near-range samples. Read-only
agent review confirms contiguous raw sequence 0..4009, matching raw/body-preview
sequence/timestamps and exact session/count STOP footer. Applying the existing
check_capture in memory to saved body-preview values with pose=y-down passes
physical_ok, gyro_rest_ok and timing_ok: mean acceleration [0.0186,-1.0500,0.0458]
g, device duration 20.040254 s, intervals 4.000..5.987 ms. No refitting or capture
changes. This validates one upright pose under existing bench tolerances; it is
not a precision accelerometer calibration or full signed-axis/gyro validation.

Model_ready remains False and the mount gate stays closed. No source/firmware/
APK/policy change, new suite/build, agent device/provider/emulator operation or
raw artifact/pairing-code commit. Prior integrated fake-worker evidence remains
separate. Next: a controlled multi-pose/turn capture of this same fixed housing
to verify remaining body axes/signs, followed by an explicit verified-mount
policy implementation and separately authorized physical worker rehearsal.

## Latest physical checkpoint — perfboard preview, 2026-11-16

User reports moving the ESP32-C3 and existing sensor from breadboard to
perfboard, then manually obtaining `BLE_READY revision=3` and completing one
20-second BLE preview. Operator output: preview_completed, 4023 samples,
200.02986025064507 Hz, timing_ok=True, abnormal_intervals=0,
near_range_samples=0, model_ready=False. Assembly/solder quality, continuity
and its exact physical pose were not independently inspected.

Agent read the supplied external `mpu6500-ble-20261116-154721-66b90cd2.ble.json`
and `.chip.csv` read-only. Independent CSV verification confirms 4023 finite
rows, exact sequence 0..4022, matching session/count STOP footer, 20.106998
device seconds and matching rate. Acquisition intervals are 3.970..5.999 ms,
with zero intervals outside 2.5..7.5 ms. The saved report retains fixed bias,
no movement refit/no automatic reconnect, and proposed_unverified mount.
This is operator-performed physical capture plus saved-artifact verification,
not an agent BLE test, model test, emulator test or worn-device validation.

No code, firmware, APK or policy changed; no unchanged suites/builds rerun.
Captures/private pairing material remain outside Git; no board, credential,
provider or emulator operations performed by the agent. Prior automated worker
and physical reset evidence remain separate. Next: rigid insulated enclosure
with a repeatable lower-back orientation, then body-axis/sign validation before
any approved mount policy or physical BLE-to-model worker rehearsal. Perfboard
alone does not open the mount gate; do not wear exposed solder/pins.

Scope: MPU6500-compatible IMU -> ESP32-C3 BLE -> laptop CSV/quality report.
Wi-Fi/router/IP ki zaroorat nahi. USB abhi power ke liye lagi rehni hai.
No model/Patient worker/emulator/FCM/email operation; mount gate CLOSED.
Breadboard table par rakho, exposed assembly belt par mat pehno.

## 1. Separate firmware upload

Arduino IDE -> File -> Open:

`D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\hardware\EFRPS_MPU6500_BLE\EFRPS_MPU6500_BLE.ino`

Wi-Fi ya USB sketch edit nahi karna. Existing wiring same: 3.3V/GND,
SDA GPIO4, SCL GPIO5, AD0 low, NCS high. Board ESP32C3 Dev Module,
current COM13, USB CDC On Boot Enabled, Core Debug Level None rakho.
Upload arrow dabao. Firmware source mein password/code paste nahi karna.

Upload ke baad Serial Monitor: 460800 baud, New Line. Agar output na aaye,
RST ek baar dabao. Expected:

```text
BLE_READY revision=4 name=EFRPS-IMU preview_only model_ready=False pairing=persistent
BLE_PAIRING stored usb_SHOW_PAIR_to_provision
```

`SHOW_PAIR` send karke code privately copy karo; screenshot/chat mein share mat
karo. Wi-Fi wala purana code nahi chalega. Pehli provisioning USB par karo;
saved-code/charger sequence upar hai. Readings BLE se aayengi, COM13 sample
reader use nahi karta.
Koi SSID/PASS/CONNECT command ya router setting required nahi.

## 2. Laptop Bluetooth aur Python package

Windows Settings -> Bluetooth & devices mein Bluetooth ON karo. Windows
Bluetooth menu se pair/add device karna required nahi; script GATT connect
karti hai. ESP32-C3 BLE use karta hai, Classic Bluetooth serial/COM nahi.
Laptop mein working BLE adapter/driver required hai; agent ne verify nahi kiya.

Ek CMD kholo (emulator/backend windows preserve karo):

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "EFRPS_PYTHON=C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
set "EFRPS_IMU_CALIBRATION=%LOCALAPPDATA%\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json"
"%EFRPS_PYTHON%" -m pip install -r "ai\runtime\requirements-ble.txt"
"%EFRPS_PYTHON%" -m ai.verification.stream_mpu6500_ble --scan
```

Package install sirf pehli dafa. Main runtime ko BLE dependency lazmi nahi;
optional requirements pins Bleak 3.0.1. No account/billing subscription.
Explicit scan 8 seconds mein sirf EFRPS service UUID matches print karegi:

```text
ble_matching_devices=1
EFRPS-IMU address=<Windows BLE address>
```

Address command mein use karne ke liye note karo. Zero matches par board
power/advertising, laptop Bluetooth/driver, proximity aur kisi aur client ka
connection check karo. Multiple matches par apna exact board select karo;
script automatically first/nearest device choose nahi karti. No background scan.

## 3. Preflight and 20-second capture

Same CMD mein (set /p prompt par scan wala ADDRESS type karo, Enter):

```cmd
set /p "EFRPS_BLE_ADDRESS=Scan wala board address: "
"%EFRPS_PYTHON%" -m ai.verification.stream_mpu6500_ble --calibration "%EFRPS_IMU_CALIBRATION%" --check-setup
"%EFRPS_PYTHON%" -m ai.verification.stream_mpu6500_ble --address "%EFRPS_BLE_ADDRESS%" --calibration "%EFRPS_IMU_CALIBRATION%" --seconds 20
```

Preflight no radio/file writes; original calibration sibling CSV must remain
beside its report. Capture explicitly scans for selected service/address, then
connects one board. Hidden prompt par current BLE PAIR_CODE paste karo, Enter.
It is not an OS pairing PIN. Code command line/source/files mein save nahi hota.
Keep board still, monitor open, USB powered; no phone/app/login required.

Expected ONLY if physical capture passes:

```text
status=preview_completed
samples=<approximately 4000>
sample_rate_hz=<approximately 200>
timing_ok=True
abnormal_intervals=0
near_range_samples=0
model_ready=False
```

Serial prints BLE_STOPPED samples=... queue_high_water=.... If refused,
share CMD summary and BLE_STREAM_ABORT code/count/high-water, never PAIR_CODE.
Codes: 1 identity/configuration, 2 status read, 3 sample read, 4 bounded sensor
queue full, 5 notify failure/not subscribed, 6 host heartbeat, 7 no data ready,
8 invalid/auth/session/control command; 9 bounded BLE resource-stall deadline.
Timing/range failures also refuse.
Revision 2 adds numeric notify_status and notify_code to the Serial abort line.
These are the installed BLE library status and native stack error; code=5 alone
only says notification failure, not its cause. No callback payload/secret is logged.
Reader queries session-bound firmware status during a notification pause (at most
once per 0.5 s on empty reads) before reporting a generic idle timeout. A firmware
refusal now prints firmware_state, firmware_code and firmware_samples; received
samples remains the independently verified CSV row count. Reports use allowlisted
reasons/stages, never third-party exception text. Upload revision 2 to obtain
native notify diagnostics; reader improvements also work with revision 1.

Revision 3 handles the measured native code 6 (NimBLE BLE_HS_ENOMEM) as bounded
backpressure. The same queue head is kept until the native notify API accepts it;
retry is paced at 5 ms, limited to 500 ms without acceptance. Other native errors,
late asynchronous errors, disconnect, unsubscribed client or 128-sample queue
overflow refuse. Accepted packets are never resent. Acquisition stays at 200 Hz;
there is no rate reduction, data repair or capture resume. Fresh native mbuf on
each attempt; API consumes it on success/failure, never reused/double-freed.

Firmware uses the installed ESP32-C3/core 3.3.12 NimBLE stack explicitly. It
requests 7.5..15 ms connection interval / zero latency once per connection,
but Windows can decline. BLE_LINK_PARAMS prints request submission only;
BLE_LINK prints actual interval/latency/MTU at START. No negotiated-rate success
claim from request=true. BLE_STOPPED now includes retries and max_retry_stall_ms.
If retry fails, share BLE_LINK + BLE_STREAM_ABORT numeric lines and CMD summary.

Files outside repo under `%LOCALAPPDATA%\EFRPS\imu-captures`:
unique `.chip.csv`, `.body-preview.csv`, `.ble.json` only after complete,
count-verified STOP and good quality. Failed/cancelled files keep `.partial.csv`.
Chip CSV contains raw register values converted to g/rad/s without bias refit;
body preview applies existing fixed measured gyro bias/proposed mount mapping.
Calibration/mount hashes and timing-source provenance included. Preserve older
Wi-Fi/USB captures and saved emulator state; don't stage capture outputs.

## 4. Same rehearsal: disconnect phase

After a successful 20-second capture, run the SAME capture command again.
Once ble_stream_started appears, press board RST once. Expected refused/partial,
model_ready=False and no automatic reconnect/resume. New boot requires new code,
explicit new capture; scan again if board address changes. CTRL+C preserves
refused partial output but is not a substitute for the physical disconnect test.

## Contract and remaining boundary

Each notification is exactly 20 little-endian bytes: u32 sequence, actual u32
acquisition microseconds, six signed i16 accel/gyro registers (temperature
excluded). Fits ATT MTU 23 without truncation or large-MTU dependency. Scaling
8192 LSB/g and 65.5 LSB/(deg/s); gyro converted to rad/s on laptop. Actual u32
timestamp wrap is unwrapped explicitly; clock resets/sequence gaps abort.
Normal 2.5..7.5 ms timing criteria unchanged; arrival bursts don't define rate.

Acquisition owns Wire in a separate task; bounded 128-sample queue, no blocking
on BLE send, sample interpolation or silent loss. Host queue max 512 packets.
One capture per connection, fresh host UUID, verified metadata/start readiness,
1-second host heartbeat/3-second firmware timeout, STOP/session/exact count
and notification drain verification. Disconnect/overflow refuse; no auto resume.
Per-boot access code gates START; it is NOT encrypted transport or BLE bonding.
Only trusted-proximity bench use; production BLE security/provisioning deferred.

Separate [gated Patient worker software](BLE_PATIENT_SESSION_WORKER.md) now exists;
current mount.require_model_ready still refuses physical inference/readiness.
Standalone preview remains available and model stays on laptop. The first 20-second
physical BLE bench capture and operator-reset refusal passed (recorded below).
Longer/moving captures and final mount validation remain pending. This does not
establish a root cause for the earlier Wi-Fi failures or general radio reliability.

Sources: [Espressif C3 BLE overview](https://docs.espressif.com/projects/esp-idf/en/latest/esp32c3/api-guides/ble/overview.html),
[Bleak client API](https://bleak.readthedocs.io/en/stable/api/client.html),
[Bleak Windows backend](https://bleak.readthedocs.io/en/stable/backends/windows.html).

## Software checkpoint evidence — 2026-11-15

- User's latest revision-4 Wi-Fi attempt: samples=0, tcp_connect TimeoutError.
  User requests stopping Wi-Fi troubleshooting and switching to BLE. No further
  agent Wi-Fi/device probes; original firmware, captures and services preserved.
- ONE integrated automated fake-GATT rehearsal passed in 12.025 seconds:
  1001 synthetic samples/5 device seconds, scale/sign and real u32 rollover,
  START auth/stale-session refusal, heartbeat, packet size, missing sequence,
  disconnect, wrong STOP count, timing-gap quality refusal, host queue bound,
  no secret exception text, CLI clean promotion vs partial files, mount refusal
  and single-use reader. Accelerated synthetic producer, no measured radio rate.
  Sandbox Windows asyncio startup hung; task-owned test processes stopped and
  test passed outside sandbox (loopback wakeup permitted), fake clients only.
- Final firmware compiled using installed ESP32 core 3.3.12/C3 CDC:
  659,605 bytes program, 19,728 bytes globals. No upload, scan, adapter/driver
  check, actual Bleak installation/backend call, credentials or provider sends
  by agent. No unchanged model/Flutter suites or APK rebuild.
- Next boundary: user upload -> optional Bleak install/Bluetooth on -> explicit
  EFRPS scan -> 20-second still capture -> explicit disconnect phase. Then
  consider a separately gated Patient worker BLE source; mount gate stays closed.

## First physical BLE attempt / diagnostic checkpoint — 2026-11-15

User performed service scan: one EFRPS device. Capture connected/authenticated,
then refused after 215 notifications with ble_idle_timeout_no_automatic_reconnect.
Serial user evidence: BLE_STREAM_ABORT code=5 samples=216 queue_high_water=1,
followed by BLE_DISCONNECTED fresh_capture_required. Agent read-only inspection
of the supplied external partial CSV/report: 215 contiguous rows, 1.07 device
seconds / 200.0 Hz, intervals 4731..5269 us, zero abnormal intervals. No complete
STOP or 20-second pass; duration below the quality gate's two-second minimum.
Queue high-water 1 is not acquisition overflow; native notify cause is unknown.

Confirmed diagnostic gap fixed: firmware callback discarded notify status/code,
and reader never checked firmware refusal while streaming, masking it as idle.
Revision 2 retains numeric status/code in atomic fields, prints from loop only;
reader refuses on session-matched firmware status and preserves numeric code /
produced count separately from received count. Mount/bias/timing/security gates,
packet layout, notify throughput policy and no-resume behavior unchanged. This
is diagnostic accuracy, NOT a verified remedy for the native notify failure.

ONE affected integrated fake-GATT test passed in 17.531 s, retaining prior guards
and adding the 215-received/216-produced connected-but-refused scenario plus CLI
numeric error/partial-file verification. Final core 3.3.12/C3 CDC compile passed:
659,875 program bytes / 19,736 globals. No agent board/radio/provider access,
upload, actual backend test or unchanged suites. External partial data preserved.
Next: operator uploads revision 2, keeps monitor open/current private code, runs
the same capture and shares summary + abort notify_status/notify_code. Targeted
transport correction follows measured native error; full physical pass pending.

## Native ENOMEM recovery checkpoint — 2026-11-15

User's next physical capture received 271 rows and reported firmware_state=5,
firmware_code=5, firmware_samples=272. User Serial evidence: queue_high_water=1,
notify_status=4, notify_code=6, then disconnect. Installed headers confirm
status 4=ERROR_GATT and NimBLE code 6=BLE_HS_ENOMEM; C3 build uses NimBLE.
This is native resource exhaustion at send, not proof of total heap exhaustion,
bad sensor, bad password or measured RF root cause. No full physical pass.

Confirmed handling defect fixed: revision 2 discarded the FIFO head before
notify acceptance and aborted even on an immediate resource refusal. Revision 3
peeks/retains the head, uses native synchronous return for ownership, and retries
ONLY immediate ENOMEM within the fixed bound. Callback attempt-events inside the
native call on the sender task are diagnostic; errors from another task or
outside that call still abort. Missing host
packets remain protected by exact sequence and STOP count. Best-effort connection
parameter request targets scheduling pressure without assuming negotiation succeeded.

ONE integrated test passed in 19.861 seconds: actual production C++ packet encoder
and send policy compiled to WASM, synthetic bounded 128-packet FIFO, 1001 samples
at 200 Hz and a 300 ms ENOMEM window at sample 271. 60 retries recovered identical
ordered bytes, high water 61, all 1001 packets; real Python reader accepted those
bytes with timing/sign/rollover checks. Continuous ENOMEM refused after 500 ms,
high water 101, only 271 accepted packets; other native failure refused without
retry. Existing fake GATT/partial/disconnect/auth/session/mount guards retained.
No radio, actual NimBLE execution or negotiated-link measurement in that test.
Test uses existing NDK clang/Node; no auto-install or capture dependency change.
Final firmware compile passed installed core 3.3.12/C3 CDC: 659,529 program bytes,
19,784 globals, including sender-task identity and STOP failure guards. No agent upload, radio/backend execution or package changes;
no unchanged suites or APK rebuild.

Next boundary: upload revision 3, keep USB/monitor open, use new private code for
same 20-second capture. Physical 200 Hz delivery and disconnect phase pending;
mount gate remains closed, no model/Patient worker/cloud/provider operations.
All previous captures/services/unrelated local work preserved.

References: [NimBLE return codes](https://mynewt.apache.org/latest/network/ble_hs/ble_hs_return_codes.html),
[NimBLE notification API](https://mynewt.apache.org/latest/network/ble_hs/ble_gatts.html).

## First complete physical BLE bench capture — 2026-11-15

User manually uploaded/ran the revision-3 workflow and reported preview_completed:
4009 samples, 200.04088660037502 Hz, timing_ok=True, abnormal_intervals=0,
near_range_samples=0, model_ready=False. No agent board/radio operations.

Agent read ONLY the user-specified external .ble.json and .chip.csv read-only.
Saved report records 20.035904 device seconds, min/max interval 3.831/5.990 ms,
proposed_unverified mount, fixed bias/no movement refit, device acquisition
timestamp source and no automatic reconnect. Independent CSV cross-check found
4009 rows, exact sequence 0..4008, exact session/count STOP footer, 20.035904
seconds and matching rate with zero abnormal acquisition intervals. Report and
CSV remain outside Git. Body-frame preview is not physically verified model input.

Evidence classification: physical manual/operator result plus read-only saved
artifact verification, NOT an agent-executed BLE test or emulator test. Earlier
synthetic C++/GATT evidence remains separate and unchanged; no test suites,
firmware compile or APK rebuild repeated for this documentation checkpoint.
BLE_LINK parameters/retry counters were not supplied, so do not claim a specific
negotiated interval or that this capture exercised ENOMEM recovery. This verifies
one successful bench capture, not long-duration/worn-device reliability.

Next immediate boundary: repeat the capture and press board RST once AFTER
ble_stream_started. Expect refused/partial, model_ready=False, no automatic
resume. This physical disconnect phase is still pending. After that, consider
BLE reader -> Patient session worker with mount gate preserved; no model-ready
or live emergency/provider publication is authorized by this preview result.

## Physical reset/disconnect refusal passed — 2026-11-15

User explicitly confirms pressing ESP32 RST during capture, estimating 10–12 s
after stream start. User CMD result: refused, 3318 samples, TimeoutError at
ble_status_check, model_ready=False, .chip.partial.csv and .ble.json. The actual
Windows GATT operation timed out; no claim of a specific disconnect callback or
exact button-press time. Reset refusal is expected, not another successful capture.

Agent read ONLY supplied external report/partial CSV read-only. Independently
verified 3318 contiguous rows (0..3317), 16.581468 device seconds, 200.04260177687524
Hz, zero abnormal intervals before interruption, no STOP footer and no promoted
chip CSV. The device span is an artifact measurement, distinct from the user's
approximate elapsed-time estimate. Report also preserves body-preview partial,
no_automatic_reconnect=True and proposed_unverified mount. Reader returned to CMD;
this single-use path does not automatically resume an interrupted stream.

Evidence: user-performed physical RST workflow plus read-only artifact review;
no agent board/radio actions, emulator/provider writes, new test suite or firmware/
APK build. Earlier 4009-sample full bench pass and automated fake evidence remain
separate. This checkpoint documents both normal completion and fail-closed reset
behavior; long-duration/worn reliability and physical mount remain unverified.

Next planned task: optional BLE reader -> app-prepared Patient session worker,
following the existing USB gate and fake senders. Require the same approved link /
worker-readiness checks and preserve mount.require_model_ready refusal. Until
that work is implemented and verified, BLE is capture/preview only and must not
publish physical fall/model events. RST rotated the private code; a later new
capture must explicitly use the new code, never the interrupted session.
