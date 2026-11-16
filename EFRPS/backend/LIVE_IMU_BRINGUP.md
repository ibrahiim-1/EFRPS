# Live IMU bring-up

## Scoped verified BLE mount policy milestone — 2026-11-16

Separate committed bench-only policy binds the previously reviewed physical
combined capture, stationary calibration, mapping/profile bytes and selected
BLE board by hashes. Original proposed Mount/USB gate remains closed. Explicit
--mount-evidence rechecks exact evidence and recomputes raw timing/sequence/
STOP, fixed-bias body values and combined pose/turn checks before any prompt,
device, backend or model. Valid policy only permits the existing BLE/emulator/
fake-delivery worker; no live sender mode, arbitrary status flag or production
approval. Changed bound files are checked again at claim/open and publication.

ONE final synthetic-evidence/fake-GATT/real-model shared-flow test passed in
5.596 s, including tampered artifacts, wrong board/bias/scope/source/delivery/
protocol/digest, status-only approval and report path substitution refusal;
same incident/fake sends/hospital dispatch/history and previous link/lease/
disconnect guards verified. Actual user's reviewed files passed read-only setup
with no board/model/backend/code prompt. These are separate evidence categories;
physical BLE/model/phone rehearsal remains NOT performed. No unchanged suites,
firmware/APK build, credentials/provider/emulator/device operations. Raw captures
remain external; file hashes cannot detect unreported physical remounting.

Next: prepare a BLE-capable presentation APK, then operator bench BLE/Patient
worker test with fake delivery. Do not expect deliberate person falls or assume
clinical reliability. Commands and scope: [BLE_PATIENT_SESSION_WORKER.md](BLE_PATIENT_SESSION_WORKER.md).

## Physical combined fixed-mount BLE check passed — 2026-11-16

User ran the one guided 50 s protocol in the fixed enclosure: 10030 samples,
200.05046641539843 Hz, timing_ok=True, abnormal_intervals=0,
near_range_samples=0, combined_mount_check=passed. Positive body-axis integrals
were X=[1.5101,-0.1338,0.0420], Y=[0.0912,1.6436,-0.1157],
Z=[0.1496,0.0205,1.6006] rad, with start/end pose and gyro-rest checks passed.

Read-only reanalysis of user-supplied external report/raw/body-preview
`mpu6500-ble-20261116-173307-5d50569b` with the existing saved calibration and
current [+x,-y,-z] mount reproduced every body value/timestamp and the entire
combined result. Strict raw parser confirmed contiguous 0..10029 sequence,
exact STOP session/count, 50.132350 device seconds, 3.857..5.985 ms intervals
and matching rate. Recorded prompt_timing_ok=True; max reported host/device
cue drift 0.066 s. Operator actions are user-reported, cue times host metadata.

This is physical manual capture plus artifact review, separate from fake-GATT/
real-model test evidence. Controlled bench mapping/sign validation passed; worn
reliability, physical model scheduling and fall accuracy remain unverified.
model_ready=False, fixed bias/no refit and closed mount gate preserved. Docs-only
checkpoint: no suites/builds repeated or agent board/provider/emulator/credential
operations; raw captures remain external. Next boundary is implementing an
evidence-bound bench-verified mount policy, then physical BLE/Patient worker
rehearsal with fake senders. Details: [BLE_IMU_SETUP.md](BLE_IMU_SETUP.md).

## Guided combined BLE mounting capture software — 2026-11-16

Added optional --combined-mount-check to existing standalone BLE preview: one
50 s acquisition with device-time X/Y/Z positive body turns, upright resets,
still endpoints and delayed-cue refusal. Fixed bias and mapping applied once;
gyro integration does not refit bias. Mount gate remains closed. Completed
transport and physical combined-check status are separate; model_ready=False
for every outcome. No firmware, APK, model pipeline or worker behavior changed.

ONE integrated fake-GATT test passed (10.060 s): clean 10001-packet/200 Hz
capture with u32 rollover, three body turns/static endpoints, actual CSV/STOP
and report orchestration; wrong sign, extra-axis movement, moving hold, delayed
cues and disconnect refuse; partials and plain preview behavior preserved.
First slow Windows debug harness was stopped; final bounded non-debug test is
the passed evidence. CLI help/whitespace checks clean. No unchanged suites or
builds, agent radio/device/credential/provider/emulator operations. Prior physical
upright/photo/normal/reset and fake-model worker evidence remain separate.

Next manual boundary is the ONE actual combined capture in this fixed enclosure;
its physical result is not yet known and no mount policy is approved. Easy CMD
and directions: [BLE_COMBINED_MOUNT_CHECK.md](BLE_COMBINED_MOUNT_CHECK.md).

## Enclosed upright BLE alignment passed — 2026-11-16

User photo shows fixed perfboard/sensor layout with printed X to image-right
and Y up; wearer-right/head/backward placement is operator-reported. This agrees
with unchanged proposed lower-back rotation [+x,-y,-z]. User's upright BLE run
`mpu6500-ble-20261116-171458-f6f079da` completed 4010 samples at 200.04736466913045
Hz with zero abnormal intervals/near-range samples and model_ready=False.

Read-only saved report/raw/body-preview verification: contiguous sequence
0..4009, matching raw/preview timestamps, exact STOP session/count, 20.040254
device seconds and 4.000..5.987 ms intervals. Existing check_capture, applied in
memory with pose=y-down to preview values, returns physical_ok=True,
gyro_rest_ok=True, timing_ok=True, mean_acc_g=[0.0186,-1.0500,0.0458]. This is
operator-performed physical evidence plus artifact/bench-check verification;
photo alone does not verify actual worn placement or secure closed enclosure.

Only upright gravity alignment is newly passed. Remaining signed body axes/
turns, verified-mount policy and physical BLE/model/Patient-worker scheduling
remain pending. No mount-gate relaxation, precision calibration claim, automatic
fall/real send, agent radio/device operation, unchanged suite or rebuild. Raw
files/private pairing material stay outside Git. Next: controlled combined
pose/turn validation in this fixed housing before opening any physical model
input path. Setup/evidence: [BLE_IMU_SETUP.md](BLE_IMU_SETUP.md).

## Perfboard physical BLE preview checkpoint — 2026-11-16

User reports transferring the same ESP32-C3/sensor to perfboard and manually
running revision-3 BLE preview: 4023 samples, preview_completed,
200.02986025064507 Hz, timing_ok=True, abnormal_intervals=0,
near_range_samples=0, model_ready=False. This is one bench capture; final
mounting, wiring/solder inspection and long-duration reliability are unverified.

Read-only agent review of the user-specified external report/CSV independently
confirmed contiguous sequence 0..4022, finite values, exact session/count STOP,
20.106998 device seconds, matching rate and 3.970..5.999 ms intervals with no
abnormal intervals. Saved report still says proposed_unverified mount, fixed
bias/no movement refit and no automatic reconnect. No model/body-frame approval
is inferred from successful transport or the stationary chip-frame pose.

Evidence is user-performed physical capture plus saved-artifact verification;
prior fake-worker/TFLite and physical disconnect evidence remains separate.
Documentation only: no new test suites, rebuild, agent radio/device operation,
credential access, emulator/provider operation or capture file committed.
Next boundary: rigid insulated lower-back enclosure and physically verified
body-axis/sign orientation, then approved mount policy and a separate physical
BLE-to-Patient-worker rehearsal. Mount gate remains closed. Details:
[BLE_IMU_SETUP.md](BLE_IMU_SETUP.md#latest-physical-checkpoint--perfboard-preview-2026-11-16).

## Physical identity checkpoint — 2026-11-13

Hardware work is resumed by the user; cloud migration is deferred. The user
reports soldered headers, breadboard/jumper assembly, selected COM13 and USB
CDC On Boot enabled on the ESP32C3 Dev Module. Their repeated Serial Monitor
output is `Sensor responds at 0x68` and `WHO_AM_I = 0x70`. This is user-reported
physical I2C/identity evidence, not an agent-observed measurement or silicon
authenticity verification. It matches the MPU-6500 documented identity; the
earlier module silkscreen `MPU-92.65` does not establish an MPU-9250 or an
available magnetometer. No sensor replacement is justified by identity alone.

Reference: InvenSense RM-MPU-6500A-00 revision 2.1, sections 4.6, 4.7,
4.22, 4.24 and 4.38, manufacturer-authored
[register map (distributor-hosted copy)](https://www.ic-components.jp/files/5b/MPU-6500.pdf).

`hardware/EFRPS_MPU6500_Bench/EFRPS_MPU6500_Bench.ino` is the next bench
diagnostic. It requires identity 0x70 at address 0x68, SDA GPIO4/SCL GPIO5,
3.3 V wiring, and prints at 115200 baud. It verifies configuration readbacks
before interpreting a 14-byte six-axis burst, skips the temperature word,
and reports acquisition failures instead of substituting samples. Ranges are
explicitly +/-4 g and +/-500 degrees/second. Output is chip-frame acceleration
including gravity in g, gyro in degrees/second and acceleration magnitude,
approximately twice/second, without calibration. It does not emit the capture
contract below: no 200 Hz timing, body-frame transform, rad/s stream, model,
network, alert, or emergency integration is claimed.

Manual next boundary: open this separate sketch in Arduino IDE, upload,
then collect 5-10 stationary lines on a nonconductive surface, followed by
gentle tilts. Expected magnitude is approximately 1 g at rest (not a precise
calibration acceptance gate), with low, potentially biased gyro values.
Which acceleration component carries gravity depends on the actual pose.
Do not drop the assembly or attempt a person-fall test. Physical six-axis
readings, calibration, body-axis mapping and timed 200 Hz captures remain
pending. Existing emulator data/services and app/provider flows are untouched.

Focused automated evidence: Arduino CLI compile succeeded with the already
installed Espressif core 3.3.12, FQBN `esp32:esp32:esp32c3:CDCOnBoot=cdc`.
Build reports 323486 bytes program / 15172 bytes global memory. The sandbox
toolchain launch initially failed with a Windows DLL relocation error; the
same local compile outside the sandbox passed. No board access/upload, package
installation, physical six-axis check, Python/Flutter suite or APK build was
performed. Only the source and this note belong to the checkpoint; generated
firmware/build outputs remain outside the repository.

## First six-axis bench output — 2026-11-13

After the stationary-check instructions, the user supplied a Serial Monitor
screenshot for ESP32C3 Dev Module on COM13. Visible lines show approximately
acceleration X=0.086..0.091 g, Y=0.057..0.061 g, Z=0.980..0.984 g and
total_g=0.986..0.990. Gyro values are approximately X=0.43..0.58,
Y=1.39..1.57, Z=0.85..1.02 degrees/second. These are visually transcribed
ranges, not statistics calculated from a raw capture. The screenshot supports
stable six-channel output and plausible near-1 g magnitude with gravity
predominantly on chip Z for this pose. It does not independently show the
physical pose/stationarity, mounting direction or firmware identity banner.
If stationary as instructed, nonzero gyro indicates a bias to measure during
calibration, not demonstrated rotation or evidence of a defective sensor.

This closes first readable physical six-axis output only. No new automated
test/build is needed for this documentation-only result; the prior compile
evidence is reused. No agent board/emulator/provider operations occurred.
Next manual boundary: gentle tilts in two directions, hold each pose still
and observe gravity redistribute across axes; return to the original pose.
Gyro motion response may be missed by the approximately 2 Hz diagnostic.
Do not hardcode offsets from these screenshot values or subtract gravity as
accelerometer bias. Calibration, all-axis/sign checks, measured 200 Hz timing,
body-frame mapping and live model integration remain pending. Cloud work is
deferred and unrelated local changes/saved data remain preserved.

## One-direction tilt and return — 2026-11-13

The user supplied one Serial Monitor screenshot and reports that it covers
one direction of tilt; obtaining further screenshots is difficult because
output autoscrolls. The visible tilted segment is approximately X=-0.69..-0.72 g,
Y=0.04 g, Z=0.62..0.66 g, total_g=0.949..0.954. Later lines return near the
earlier baseline (X=0.09, Y=0.06, Z=0.98 g, total_g about 0.99). Gyro Y changes
during the transition, including values around -17 degrees/second. These are
visual observations from displayed diagnostic output, not a timed raw capture.
They are consistent with the reported tilt/return and gravity redistributing
between chip X/Z. They do not establish the exact angle, a pure-axis turn,
gyro integration accuracy, all-axis signs or clinical/model accuracy.

The lower tilted magnitude (~0.95 g versus ~0.99 g near flat) remains a
calibration/pose measurement question; motion, offsets and scale have not
been separated. Do not declare precision calibration passed or derive an
offset correction from this screenshot. Only one direction is evidenced;
the second tilt and full orientation checks remain unperformed.

This documentation-only checkpoint reuses the prior bench-sketch compile,
with no new tests/build, device, service or provider operation. Next planned
work is measured gyro bias and file-based USB sample capture, with an explicit
chip-to-body axis mapping before the existing body-frame checker/model path.
This replaces screenshot collection for quantitative checks. The existing
CSV capture helper requires a matching CSV firmware header; it cannot capture
the current human-readable bench output as the model contract. Keep current
firmware until that next implementation is supplied. Hardware connection is
resumed; cloud migration stays deferred and existing state is preserved.

## USB gyro-bias calibration and automatic capture — 2026-11-13

Implemented a separate bounded acquisition sketch:
`hardware/EFRPS_MPU6500_USB/EFRPS_MPU6500_USB.ino`. The existing human-readable
bench sketch and old canonical/body-frame capture tool are preserved.
SDA=GPIO4/SCL=GPIO5, I2C=400 kHz, serial=460800 baud, required WHO_AM_I=0x70,
acceleration range +/-4 g and gyro range +/-500 degrees/second. Each explicit
`CAPTURE` command rechecks identity/configuration readback and requests 2400
new data-ready acquisitions at a configured 200 Hz. Data-ready is polled; no
extra INT wire is required. A missing read/data-ready event or failed serial
write aborts without invented replacement samples or automatic resume.

The monotonic 64-bit `esp_timer_get_time` value is taken immediately before
each burst read; it is an acquisition timestamp, not a sensor-internal sample
timestamp, USB-arrival clock or seq-times-period value. Missed/coalesced sensor
events can occur during scheduling/transport stalls; measured timestamp gaps
must pass the host's timing check and are never repaired in this tool.
CSV metadata/header explicitly say chip frame, g (including gravity) and rad/s.
No chip/body transform or canonical model input is implied.

The Windows `ai/verification/capture_mpu6500_usb.ps1` uses built-in .NET serial
support (no pyserial installation). It commands a fresh bounded capture, checks
the exact metadata/header, row sequence/count and completion marker, closes
the port, then runs `ai.verification.calibrate_mpu6500_capture` offline. A
failed capture remains a uniquely named partial file; it is not analyzed as a
complete run. Completed raw files, JSON analysis and corrected holdout CSVs
are saved by default under `%LOCALAPPDATA%\EFRPS\imu-captures`, outside Git.
Existing output files are never replaced. Board errors, timeouts, sequence
resets and wrong headers fail rather than silently selecting an earlier run.

Analysis preserves the raw capture. It checks all 2400 rows for contiguous
sequence and positive acquisition intervals, 200 Hz within 5%, and every
interval within 2.5-7.5 ms. After 400 warm-up rows, 1000 rows estimate each
gyro bias; a separate 1000-row holdout checks the correction. Acceleration
is never offset to zero, axes and timestamps are unchanged, and bias is not
written to the sensor or automatically reused after reset. Stationarity gates
include per-axis acceleration std <=0.02 g/span <=0.10 g, magnitude 0.85-1.15 g,
gyro std <=0.5 deg/s and mean <=5 deg/s; segment mean acceleration must agree
within 0.05 g. Corrected holdout gyro RMS must be <=0.5 deg/s per axis.
These are explicit bench heuristics, not full calibration or validated medical
tolerances. Operator-confirmed stillness is essential: steady rotation can
mimic bias. No acceleration scale calibration, gyro sensitivity/temperature
calibration or model/body orientation validation is established by a pass.

### User steps — easy Roman Urdu

1. Wiring wahi rehne do. Arduino IDE mein File > Open se
   `hardware\EFRPS_MPU6500_USB\EFRPS_MPU6500_USB.ino` kholo. Board ESP32C3 Dev
   Module, COM13 aur USB CDC On Boot Enabled rakho; Upload dabao.
2. Upload complete hone par Serial Monitor/Serial Plotter **close** karo;
   Arduino IDE khula reh sakta hai. Naya firmware command ka wait karta hai,
   is liye Serial Monitor blank hona apne aap mein failure nahi hai.
3. Breadboard non-metal surface par bilkul still rakho. CMD mein:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "ai\verification\capture_mpu6500_usb.ps1" -Port COM13 -Python "C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
```

4. Command ke baad takreeban 15 seconds sensor/wires ko mat chhuo. Capture
   apne aap finish hogi. `capture_rows`, `gyro_calibration`, `sample_rate_hz`,
   `gyro_bias_deg_s` aur `reason` wali output text bhejo; screenshot nahi chahiye.
5. Port busy/access denied ho to Serial Monitor/Plotter aur doosra capture
   close karo. Board disconnect ho to cable/COM check karo. Movement/timing
   refusal par us raw/report ko preserve karo; reason diagnose karke nayi
   capture lo. Purani failed file ko pass relabel mat karo.

No emulator/backend/phone setup is needed for this standalone bench milestone.
Focused verification: four offline Python tests passed for bias/independent
holdout, gravity/clock/sequence preservation, motion/pose/bias instability,
invalid metadata/units/timing, raw preservation and refusal/no overwrite.
A Windows PowerShell syntax/protocol check passed five fake-serial cases:
valid capture, sequence reset, board error, missing completion and wrong header.
No serial device was opened by those tests. Arduino CLI compile passed on the
installed ESP32 core 3.3.12 / `esp32:esp32:esp32c3:CDCOnBoot=cdc`: 323570 bytes
program, 15196 bytes globals. No sensor upload/calibration/measurement, model
suite, Flutter suite, APK build or provider operation was performed by the
agent. No package installation was needed. Generated builds and synthetic
test captures were kept outside Git; unrelated work/state is preserved.

Next manual boundary is upload plus stationary capture; physical calibration
and 200 Hz timing remain pending until its output is reviewed. After that,
file-based six-pose/turn checks and explicit final mounting-to-body mapping
precede model integration. Raw/model ranges may need a separately justified
change before dynamic fall use. Cloud migration remains deferred.

## Physical USB gyro-bias result — 2026-11-13

User-run capture `mpu6500-20261113-103736-975c0e78.csv` reports 2400 rows,
`gyro_calibration=passed frame=chip not_model_ready`, measured rate 200.05 Hz
and `timing_ok=True`. Reported gyro bias (chip X/Y/Z) is
0.5344 / 1.5012 / 0.9796 degrees/second. This is physical acquisition performed
by the user; the agent did not upload firmware or open the serial port.

The agent subsequently read the saved raw CSV/report/corrected file locally
and recomputed calibration in memory without changing them. The existing
offline analyzer returned passed; all recomputed report fields matched the
saved JSON, and all 1000 corrected holdout rows matched the saved corrected
CSV (including original sequences, acquisition timestamps and acceleration).
Raw SHA256: `c160baff97de1640655ab3494629e2f7f74f3cb1b7970a754aaef83e2ec74d16`.
The saved report shows 11.992 device seconds, intervals 4.0-5.0 ms, zero
sequence errors and zero abnormal intervals. Corrected holdout gyro RMS is
approximately 0.0407 / 0.0525 / 0.0494 degrees/second. This is an offline
cross-check of new user-acquired files, not an independent live measurement.
Actual stillness remains operator-established; the generic timing report's
`physical_check=not_run` means no canonical body-pose/turn check was requested,
not that the separate chip-frame stationary bias/holdout check was skipped.

This closes the requested first stationary USB capture and measured gyro-bias
bench check. It does not calibrate acceleration scale, verify every axis/sign,
lock the body mapping, establish thermal drift/gyro scale accuracy or connect
physical input to inference. The correction is in the saved holdout file;
sensor registers/future captures are not permanently bias-corrected.

Documentation-only checkpoint: reuse prior focused tests/firmware compilation;
no suites or builds repeated. Generated captures/reports remain outside Git;
unrelated work, emulator data and services are preserved, cloud remains deferred.
Next planned implementation is file-based pose/turn acquisition using this
explicit stationary calibration without re-fitting gyro bias during turns.
That mode and a verified final mounting-to-body transform are still pending;
keep wiring/current firmware unchanged until the next capture steps are supplied.

## Fixed-bias chip pose/turn mode — 2026-11-13

The existing `capture_mpu6500_usb.ps1` now has mutually exclusive Calibration,
Pose and Turn parameter sets. The unchanged original command still performs
stationary bias estimation. Pose/Turn require an explicit `-CalibrationFile`
and exactly one `-Pose` or `-Turn`; no new firmware/upload is needed. They use
the same 2400-row, chip-frame, 200 Hz acquisition protocol as the successful
physical stationary capture. Firmware and its previous compile are reused.

`ai.runtime.mpu6500_pose_turn.load_fixed_bias` verifies the selected passed
stationary report against its sibling ORIGINAL stationary raw recording. It
does not follow an arbitrary report raw_file path or fit any movement data.
The report must match the recomputed stationary checks, units, frame and bias.
The applied bias is the exact tuple in that verified saved report. SHA256s of
both stationary files are recorded and pinned before serial open; changed
sources during capture refuse analysis. A missing/refused/tampered source
fails preflight before a serial port is constructed/opened. Same physical
sensor and appropriate temperature are operator assumptions, not established
by the common WHO_AM_I value. Stale bias causes rest gates to refuse rather
than adapting it silently. No source report/recording is modified.

Pose names are chip x/y/z-up/down: the positive chip arrow points toward the
ceiling/floor respectively. The first 400 rows allow settling, then the
remaining rows must match the expected signed gravity vector (per-channel
RMS error <=0.2 g), plausible stillness and fixed-bias gyro RMS <=0.5 deg/s.
Acceleration includes gravity and is never zeroed/remapped. Turn names are
chip x/y/z-positive/negative. Positive means the right-hand rule around the
positive chip arrow, not an arbitrary screen clockwise direction.

Turn cues are tied to received sample sequence: HOLD STILL for the first
400 rows (~2 s), TURN NOW for rows 400..1799 (~7 s), STOP/hold final pose for
the final 600 rows (~3 s). Make one slow approximately 90-degree turn without
returning during the recording. Initial/final rest checks use the saved bias
and never estimate/subtract a new baseline. Trapezoidal integration uses all
device acquisition intervals and the fixed-bias gyro values; requested signed
angle must be 1.1..2.1 radians, off-axis angles <=0.45 radians. Near full-scale
acceleration/gyro, invalid timing/sequences, wrong sign/axis, wrong angle or
unstable rests refuse. These are coarse bench gates, not precise scale,
thermal, clinical or model-accuracy validation. A single capture cannot
establish all three axes/signs or the final housing-to-body transform.

Every run preserves its raw data and writes a separate `.pose-turn.json`;
passed runs also write `.pose-turn-corrected.csv`, explicitly chip-frame with
unchanged acquisition timestamps, sequences and acceleration. No existing
outputs are overwritten; partial captures and relabeling the stationary source
as a fresh pose/turn are refused. The checker does not invoke the canonical
auto-baselining turn branch; it has a fixed-bias integrator instead.

### First manual pose — easy Roman Urdu

Wiring/current firmware wahi rakho; upload nahi chahiye. Arduino Serial Monitor
aur Plotter close rakho. Sensor pehle wali flat position mein non-metal surface
par rakho, jis mein Z takreeban +1 g aaya tha. Same physical sensor ki saved
calibration explicitly select karo; CMD mein alag lines par:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "EFRPS_IMU_CALIBRATION=C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "ai\verification\capture_mpu6500_usb.ps1" -Port COM13 -Python "C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -CalibrationFile "%EFRPS_IMU_CALIBRATION%" -Pose z-up
```

Takreeban 15 seconds bilkul still rakho. `pose_turn_check`, `selection`,
`reason`, `timing_ok` aur `mean_acc_g` text bhejo; screenshot nahi chahiye.
Ek pose ka pass baqi directions ko pass nahi karta. Same command mein `-Pose`
ko x-up, x-down, y-up, y-down, z-down se replace karke respective positive chip
arrow ceiling/floor ki taraf rakhna hoga. Wires ko mat kheencho; assembly ko
nonconductive support do, exposed pins ko metal par mat rakho. Mechanical
orientation clear na ho to pose guess karne ke bajaye placement clarify karo.

### First turn after the z-up pose passes

Sensor ka +Z arrow upar rahe. Upar se dekhte hue positive Z turn anti-clockwise
hai. CMD mein `-Pose z-up` ki jagah `-Turn z-positive` use karo:

```cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "ai\verification\capture_mpu6500_usb.ps1" -Port COM13 -Python "C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -CalibrationFile "%EFRPS_IMU_CALIBRATION%" -Turn z-positive
```

HOLD STILL par na hilaao. TURN NOW par sirf ek slow 90-degree turn karo, phir
usi final position mein ruk jao; wapas mat ghumao. STOP ke baad result aane tak
still rakho. `integrated_gyro_rad` mein Z approximately +1.57 expected hai.
X/Y turn directions unke positive chip arrows aur right-hand rule se define
hoti hain; all directions are supported, not yet physically evidenced.

Focused verification: four new offline Python tests passed across six static
poses and six signed turns, fixed-bias preservation without movement refit,
wrong axis/sign/angle, moving rests/range clipping/timing refusal, source
tampering/snapshot changes, output preservation and failed/partial/unit cases.
The Windows PowerShell syntax/fake-serial check passed six protocol/cue cases;
parameter metadata exposes the three expected mutually exclusive modes.
Only the affected Python check was repeated after adding range refusal, and
PowerShell checks after its argument normalization; earlier unchanged suites
and firmware/APK builds were not repeated.

The new read-only preflight also accepted the user's saved stationary source:
report SHA256 `f553bf8b944ab8149e9a04aea695341eb90491a5ad458458b42c57fa1fe78947`,
raw SHA256 `c160baff97de1640655ab3494629e2f7f74f3cb1b7970a754aaef83e2ec74d16`,
bias rad/s `[0.009327555, 0.026200667, 0.0170979]`. This is an offline source
check only: the agent did not open a serial port, upload/reset hardware,
capture a pose/turn or send alerts. Generated measurement files remain out
of Git. No emulator/service/state, unrelated changes or credentials were
changed/accessed; cloud work remains deferred.

Implementation checkpoint closes this new capture/check mode. Next manual
boundary is the first z-up capture, followed by z-positive turn and remaining
pose/turn directions. Physical axis/sign validation, final mounting-to-body
mapping and live model integration remain pending. Current calibration is
bench-only; it does not make the app's sensor input model-ready automatically.

## Pose/Turn parameter-normalization correction — 2026-11-13

The user's first `-Pose z-up` command failed with ValidateSetFailure for the
unused Turn variable. The script normalized BOTH validated variables before
preflight; assigning an empty value to the unused ValidateSet variable causes
PowerShell to reject the assignment. The reciprocal error would affect Turn,
and the default Calibration mode also tried to assign unused selectors.
This is a confirmed script defect, not a sensor/wiring/calibration failure;
the failing statements precede calibration reads, output creation and serial
construction/open. No physical pose result is established by this failed run.

Fix: normalize only the selector belonging to the active parameter set.
Added regression probes execute the production AST's actual parameter block
and normalization statements in isolation for Pose, Turn, Calibration and
mixed-case Pose/Turn inputs, excluding all file/Python/serial/capture code.
The new probe reproduced the exact unused-Turn failure before the fix; all
five cases pass after it. The same focused PowerShell check also passes the
existing six fake-serial protocol/cue cases. Earlier tests covered metadata
and reader functions but missed these validated variable assignments in main.
Python analysis, fixed bias and acquisition firmware are unchanged, so no
Python suite, firmware compile, APK build or hardware operation was repeated.

User next boundary: close Serial Monitor/Plotter, keep the original flat
z-up pose still, and rerun the same documented command with the same explicit
stationary calibration. No upload, rewiring, reset or new calibration is needed.
Physical pose/turn results remain pending. Original measurement files, local
services, emulator state and unrelated changes remain preserved.

## Partial Z-up stream and transport correction — 2026-11-13

The user's retry passed mode setup but timed out. Read-only inspection of
`mpu6500-20261113-105414-10a58332-z-up.partial.csv` found the expected protocol
metadata/header and 1710 contiguous samples (0..1709), spanning 8.543 device
seconds. SHA256 `c79a7ce9c62fdcb22c5991b19d8600648a0b78b62d6834da518ee11213bdd3db`.
This is a received prefix only: no full 2400-row capture or completion marker
was established, so no pose/sign pass is claimed. It shows that the IMU stream
started, not that a particular cable, power, driver or firmware cause is proven.
The original partial file and stationary calibration were left unchanged.

Two transport weaknesses were addressed without changing sample units, frame,
bias or analysis gates. The host now uses a buffered .NET StreamReader over
the serial BaseStream; the former SerialPort.ReadLine path is avoided. Errors
identify complete rows received, distinguish a 3-second idle from a bounded
45-second overall deadline, and handle stream EOF explicitly. The port/reader
are disposed on every exit. Completion still requires all exact rows/sequence
plus the final marker; no partial analysis, resumption, replacement or automatic
retry is introduced. Slow/irregular acquisition still fails timing validation.

Firmware previously returned silently on one false `Serial` boolean. Inspection
of the installed HWCDC source notes transient USB status readings; this is a
concrete silent-abort risk, not an established root cause of this run. The
per-sample instantaneous-flag exit is removed. Checked writes/status/sample
reads remain, with a new explicit 20-second acquisition deadline. A physical
disconnect still cannot pass the host's full-sequence/completion requirements.
Firmware does not replay/restart a capture automatically. Config/ranges/schema
are unchanged, so the explicitly selected stationary bias remains the same.

Focused checks pass: five mode-binding cases, six fake protocol/cue cases,
two actual .NET buffered-memory-stream cases (complete and 1710-row truncation),
and two timeout cases (overall and a .NET TimeoutException idle source).
No serial port is opened in these checks. The initial ScriptMethod-based idle
test used a different exception wrapper and was replaced with a .NET throwing
reader to exercise the actual catch semantics. The revised sketch compiled
on the existing ESP32 core/FQBN: 323654 program bytes, 15196 global bytes.
Python calibration/pose math is unchanged and its suites were not repeated.
No agent upload, device reset, new physical capture or provider/service/emulator
operation occurred; unrelated work/state and generated files are preserved.

Manual next boundary: upload the updated existing USB sketch once, close
Serial Monitor/Plotter and retry the same Z-up command with the original saved
calibration. This new upload is justified by the firmware transport change;
do not recalibrate/refit bias, change wiring, or claim the partial run passed.
If it fails again, the new progress/error text and raw prefix guide the next
diagnosis. A completed physical Z-up/turn result remains pending.

## First completed physical Z-up pose — 2026-11-14

The user supplied a successful retry summary for
`mpu6500-20261114-130436-29a6aff5-z-up.csv`: 2400 rows,
`pose_turn_check=passed frame=chip not_model_ready`, `selection=z-up`,
`bias_refit_on_movement=False`, `reason=pose_with_fixed_bias`, timing passed
and mean acceleration `[0.0996, 0.0583, 0.9831]` g.

The agent read the saved `.pose-turn.json` locally. It matches that summary,
records 200.053 Hz over 11.9918 device seconds, intervals 4.0-5.828 ms, zero
sequence errors and zero abnormal intervals. The separate settled pose_result
has physical_check=z-up / physical_ok=True and gyro_rest_ok=True. The top-level
timing-only physical_check=not_run is distinct from that executed pose check.
The exact earlier stationary bias is retained, with unchanged source hashes
`f553bf8b944ab8149e9a04aea695341eb90491a5ad458458b42c57fa1fe78947` (report)
and `c160baff97de1640655ab3494629e2f7f74f3cb1b7970a754aaef83e2ec74d16` (raw).
The pose report lists new raw SHA256
`2cd57634aa9a198e282f9f2bf682a400f51e46bf74e302bcab85413e33624bab`;
this checkpoint reads the report, not an independent new raw-data reanalysis
or live serial measurement. Acquisition/placement are user-performed evidence.

This closes only the first fixed-bias chip Z-up pose; no turn/other pose/body
mapping or model validation is inferred. This retry completed after the
transport correction instructions, but the preceding timeout's exact cause
remains unproven. The old failed prefix is not relabeled successful.

Documentation-only checkpoint reuses existing tests/firmware compile without
repeating them. The agent did not operate hardware or services, change saved
measurements/calibration, send alerts or stage generated data. Unrelated local
work and emulator state remain preserved; cloud migration stays deferred.
Next manual step: same flat Z-up orientation, one slow positive Z quarter-turn
with the existing -Turn z-positive command and original saved bias. Follow
HOLD STILL / TURN NOW / STOP; do not return during capture. Positive Z with
+Z pointing up is anti-clockwise viewed from above. Remaining chip poses and
X/Y turns, final body mapping and live model integration are still pending.

## First requested Z-positive turn refused — 2026-11-14

The user supplied a complete 2400-row turn summary for
`mpu6500-20261114-130859-840f9099-z-positive.csv`: timing passed, fixed bias
unchanged, but turn_axis_sign_angle_or_rest_mismatch and integrated gyro
approximately `[0.024, -1.4271, 0.032]` radians. The saved report read locally
matches that output, records 200.05 Hz with no sequence/interval errors, and
retains the original stationary calibration hashes. Its raw SHA256 is listed
as `1f6cdfb3e72d62b09f68899ef72bfa23c0060c9d9d6a01ae4664d2c6312e3a59`.

The agent read the raw file offline and computed segment acceleration means.
Initial mean is approximately `[0.1023, 0.0549, 0.9830]` g; final mean is
`[1.0421, 0.0537, 0.0326]` g. Intermediate segments transfer gravity from Z to
X while Y stays near 0.05-0.06 g. Together with the negative Y integral, this
is consistent with sideways tilt around chip Y, rather than the requested
flat chip-Z rotation. This is an inference from user-acquired data; the agent
did not observe the physical motion. No axis permutation is justified by this
run, and it is not relabeled a passed Y-negative test. The initial Z gyro RMS
is also just above the 0.5 deg/s rest gate (~0.513 deg/s), and final Y rest RMS
is ~2.50 deg/s, so rest conditions did not pass either.

No code/calibration change or threshold relaxation is indicated. Repeat the
requested Z-positive test with the sensor board itself kept horizontal and
its original positive-Z-up face preserved. A sheet of paper under the complete
assembly can help rotate it on the table without lifting an edge or pulling
wires. Hold still before TURN NOW; complete one anti-clockwise 90-degree turn
within about 3-4 seconds, then stop immediately and remain still through STOP
and completion. The same explicit stationary bias and firmware are retained.

Documentation-only diagnosis checkpoint: no suites/builds repeated, no files
rewritten outside this note, no device/serial/provider/service operation by
the agent. Failed and earlier passed measurements remain separate outside
Git; unrelated work/state is preserved. A physical Z-positive pass, other
pose/turn directions, body mapping and live inference remain pending.

## Second requested Z-positive turn refused — 2026-11-14

User-run `mpu6500-20261114-131306-56a3daec-z-positive.csv` completed 2400 rows
with timing passed but angle `[1.4944, -0.0282, -0.1860]` radians and the
same turn-axis/sign/angle/rest refusal. The locally read saved report matches,
records 200.05 Hz, zero sequence/interval errors and the unchanged fixed bias.
Its initial gravity mean is `[0.1020, 0.0552, 0.9829]` g; final mean is
`[0.0458, 1.0440, 0.0279]` g. Gravity shifting from Z to Y and the approximately
+86-degree X integral are consistent with a roll/sideways tilt, not the
requested flat Z turn. Final X gyro RMS is also ~0.99 deg/s, above the rest
gate. These are report-supported inferences, not agent-observed physical motion.
The report lists raw SHA256
`4f585277db1e28ba96a52a6f777cc3e197a4fe45dcb92e6180824ec55cf7b402`.

Do not relabel this as a passed X turn, relax gates, or infer swapped sensor
axes. Pause repeat commands and request photos of the CURRENT soldered/wired
assembly from above and the side, showing how the IMU PCB is actually mounted.
Then explain the movement relative to that setup rather than requesting
another blind repeat. Placement confirmation is the next manual boundary;
physical Z turn/all-axis checks and body mapping remain pending. No source,
firmware, bias, captured data, service or emulator change is indicated.

Documentation-only checkpoint; no unchanged tests/builds repeated and no
device/serial/provider operation performed by the agent. Failed runs stay
failed outside Git; unrelated work and saved state are preserved.

## Z-axis quarter-turn magnitude with opposite sign — 2026-11-14

Current-assembly photos and a practice end-position were supplied after the
placement clarification. They support the visible setup/end-position only,
not a measured continuous motion, all wiring, exact chip orientation or sign.
The subsequent user-run `mpu6500-20261114-132905-588ae81a-z-positive.csv`
completed 2400 rows, timing passed and retained fixed bias, but was refused
for the selected positive turn: integral `[-0.2714, -0.0070, -1.5774]` radians.
The saved report read locally matches, lists 200.067 Hz, zero sequence/interval
errors and unchanged calibration source hashes. Listed raw SHA256 is
`42e23b99074fac7f86050a635ae2bf88b5bf2073285d1044a0a9380a229fd94a`.

Unlike the prior two runs, gravity stays predominantly on Z: initial mean
`[0.2427, 0.0622, 0.9649]` g and final `[0.2722, 0.0593, 0.9580]` g. Read-only
offline checks of the raw data with the saved fixed bias confirm both rest
gates pass and off-axis integrals are within the 0.45 rad gate. The measured
dominant Z angle has approximately 90-degree magnitude but negative sign.
For this requested-positive run, the sign mismatch explains refusal; it is
not converted into a passed negative test, an automatic axis/sign inversion
or a new bias estimate. The agent did not observe the actual continuous turn.

Next physical instruction uses the reverse of the user's last measured path,
rather than another ambiguous left/right reference: place the assembly at
that last trial's END orientation before starting, keep the same upward face,
then on TURN NOW make one slow reverse quarter-turn to its previous START
orientation. Stop there through completion. Do not add a return movement
inside this new capture. Use the same z-positive command and stationary bias;
no upload/rewiring/new calibration is indicated. A new positive pass remains
pending; the current valid-quality but wrong-sign run remains refused.

Documentation-only checkpoint with new report/raw inspection; no unchanged
suites/builds or hardware/provider/service operations repeated. Captures stay
outside Git, source data and unrelated work are preserved. Final body mapping
and live inference remain separate pending work.

## Positive Z geometry observed; initial hold disturbed — 2026-11-14

User-run `mpu6500-20261114-133334-47f327ff-z-positive.csv` completed 2400 rows
at 200.067 Hz without sequence/interval errors, retained the original bias,
and recorded integral `[0.3686, 0.0680, 1.5510]` radians. The saved report read
locally agrees. Listed raw SHA256 is
`04870bd6f15aa475c8094f8f787b5b4f99b074602db34d7c6de714282ddb688c`.
Positive Z angle (~88.9 degrees) and off-axis geometry are within their gates.
Offline inspection of the new raw file found initial_rest_ok=False,
final_rest_ok=True and turn_geometry_ok=True using the unchanged saved bias.
Initial Y gyro std is ~0.502 deg/s and RMS ~0.552 deg/s, above the 0.5 deg/s
gate, with a peak around -3.73 deg/s at sequence 184. Final rest passes.

The user explicitly confirmed accidentally moving the assembly during the
still interval and considers the turn successful. Record the supported
partial milestone: positive Z angle/direction and acquisition timing are
verified by this measurement; the entire recorded turn check remains refused
because initial stillness failed. Do not rewrite the raw/report or claim a
clean full-turn pass. A clean combined positive-turn capture remains pending,
but no immediate repeat is imposed while proceeding to remaining axis checks.
Earlier opposite-sign/tilt failures remain separately refused.

To avoid further ambiguous turn feedback, the checker now exposes separate
initial_rest_ok, final_rest_ok and turn_geometry_ok booleans, with specific
initial_hold_not_still / final_hold_not_still / turn_axis_sign_or_angle_mismatch
reasons. Thresholds, pass conjunction, bias source, timing/units and firmware
are unchanged; no refit on movement or automatic retry is introduced. One
focused offline test with four scenarios passed for initial/final/sign failures
and a valid turn. Read-only in-memory evaluation of this actual capture yields
the initial-hold-only failure; the saved original report was not regenerated.
No unchanged suite/build or hardware/provider/service operation was repeated.

Checkpoint scope is diagnostics plus evidence documentation; generated
measurements, credentials, services/emulator state and unrelated work remain
preserved/outside the commit as applicable. Next boundary is remaining static
chip pose checks and X/Y turns, then an explicit final mounting-to-body mapping
before live inference. This partial Z geometry milestone does not make all
axes, the body transform or hardware/model integration complete.

## User-reported remaining axis checks and next boundary — 2026-11-14

The user reports gyroscope X/Y/Z tests have all passed. In response to the
specific follow-up about accelerometer x-up, x-down, y-up, y-down, z-up and
z-down static poses, the user confirms all six passed. Record these as
USER-REPORTED physical check results; new matching capture names/results were
not supplied in this exchange and are not independently verified here. Earlier
saved refused turns remain refused, and the separately report-supported Z-up
and positive Z geometry retain their narrower evidence. Do not request routine
repetition of the user's completed axis checks solely to create a checkpoint.

The next technical boundary is fixed final mounting orientation and a
continuous live USB-to-fall-model bridge. Current USB firmware intentionally
stops after 2400 samples (~12 seconds); its bench capture is not an already
running monitoring/inference service. The canonical contract requires +X
patient-right, +Y down, +Z forward, consistent placement at waist/lower back,
200 Hz acquisition timestamps, acceleration including gravity in g and gyro
rad/s. Chip axes must be mapped to that physical body frame using an explicit
mounting configuration verified against the actual intended orientation;
passing chip-axis tests does not determine the mounting transform by itself.

Plan the next implementation in two bounded steps: define the mounting
transform and live packet/START-STOP/gap handling, then connect that stream to
the existing SisFall preprocessing/TFLite/decision path with fake senders and
local-emulator publication first. Review range/clipping suitability before
dynamic use: present +/-4 g, +/-500 deg/s settings are stationary bench
settings, not established wearable fall ranges. Preserve explicit original
calibration provenance; do not fit bias while moving. Unresolved UCI frame
mapping/activity-risk enablement remains separately gated; chip/body mounting
alone must not silently unlock the UCI branch.

This is documentation/next-step clarification only. No tests/builds repeated,
live bridge implemented, firmware uploaded, hardware/serial/provider operated,
production data changed or generated measurement staged. Services, saved
emulator state and unrelated work remain preserved; cloud migration deferred.
Immediate user decision is intended final wearing location/orientation before
locking its transform; current breadboard wiring/firmware can remain as-is.

## Lower-back mount proposal and continuous USB stream — 2026-11-14

The user selects the waist belt at the lower back as final wearing location.
Implemented `hardware/mounts/lower_back_belt_v1.json` as a PROPOSED,
PHYSICALLY UNVERIFIED profile. Intended positive chip axes: X patient-right,
Y toward the head, Z backward/away from the patient. The corresponding proper
rotation is body X=chip X, body Y=-chip Y, body Z=-chip Z. The same rotation
applies to acceleration and gyro AFTER subtracting the explicitly selected
chip-frame bias. Gravity is preserved. Load validation rejects repeated axes,
reflections, unsupported placement/status and malformed mappings. No profile
is silently promoted to verified, and the model-ready gate refuses this preview.
The intended orientation still requires inspection of the actual final housing/
mount; placement choice and the user's chip-axis checks do not lock it alone.

New separate sketch `hardware/EFRPS_MPU6500_Stream/EFRPS_MPU6500_Stream.ino`
leaves existing bench sketches intact. It uses the verified board/wiring/WHO
and bench range/settings (SDA4/SCL5, 400 kHz I2C, 460800 baud, +/-4 g,
+/-500 deg/s, configured 200 Hz). Unlike CAPTURE, it runs beyond 2400 rows.
Explicit START carries a fresh session ID; duplicate START does not reset an
active stream. Matching PING refreshes a 3-second host watchdog; matching STOP
ends with a session-bound sample count. Disconnect/host disappearance cannot
automatically restart/resume. Checked I2C/data-ready/writes abort on errors;
64-bit sequences/device acquisition timestamps are not generated from arrival
time or nominal rate. No physical connection-flag polling causes silent exit.

`ai/verification/stream_mpu6500_usb.ps1` uses buffered built-in .NET serial.
Preflight validates the explicit original stationary calibration and proposed
mount before opening the port and pins their hashes through the run. It keeps
raw chip data under `%LOCALAPPDATA%\EFRPS\imu-captures`, sends a heartbeat
while receiving, and accepts completion only after its requested STOP and
matching session/count acknowledgement. Reset/drop, stale session/header,
idle/disconnect and missing stop leave a partial file; none is silently reused.
The host waits four seconds before a fresh START to let a killed former
host's watchdog expire; no board reset or automatic START retry is performed.
All output names are unique and existing raw/analysis files are preserved.

`ai.runtime.mounted_imu_stream` parses/processes in constant memory. Preview
timestamps/sequences are preserved; no bias is fitted on movement, no samples
are interpolated, and timing gaps are reported rather than fabricated. Offline
analysis applies the saved bias and proposed rotation into a deliberately
different `preview_body_*` CSV header that the canonical checker rejects as
model input. Completed preview quality checks need at least two device seconds,
200 Hz within 5%, every interval 2.5-7.5 ms, and no near-range samples. Neither
`preview_completed` nor its timing gate verifies physical mounting/model accuracy.
Failed analyses retain their partial preview; reports always say model_ready=False.
No inference, provider alerts, account writes or emulator publication is wired in.

### Mounting instructions — planned physical orientation

Final device lower-back belt par rahegi. Neeli IMU PCB ki +Y arrow sir ki taraf,
+X patient ke right aur +Z peeth se bahar ki taraf hogi; ESP32 USB socket ko
axis reference mat samjho. Yeh proposed orientation hai; final casing/placement
ki photo aur mounted upright reading se verify karni hai. Is orientation mein
upright stationary preview roughly `[0,-1,0]` g expected hai. Ek gravity pose
alone X/Z forward/right direction establish nahi karti. UCI mapping remains
separately gated; no canonical runtime/model contract was edited.

Abhi exposed breadboard ko body par mat pehno. Pehle ordinary safe bench par
20-second USB preview lo; final insulated mounting ka verification agla step hai.
Dynamic fall use/range suitability and any range-specific recalibration remain
separate before inference; current range choice is explicitly bench-only.

### Easy first continuous test

1. Arduino IDE mein File > Open se new
   `hardware\EFRPS_MPU6500_Stream\EFRPS_MPU6500_Stream.ino` kholo. ESP32C3 Dev
   Module, COM13, USB CDC On Boot Enabled select karke Upload karo.
2. Serial Monitor/Plotter close rakho. Wiring wahi; bench par board still rakho.
3. CMD mein alag lines par:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "EFRPS_IMU_CALIBRATION=C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "ai\verification\stream_mpu6500_usb.ps1" -Port COM13 -Python "C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -CalibrationFile "%EFRPS_IMU_CALIBRATION%" -Seconds 20
```

First preview bench par hi hai: flat Z-up mean proposed-body `[0,0,-1]` ke
qareeb ho sakta hai; yeh lower-back upright mount verification nahi hai.
`stream_started`, `stream_stopped`, `stream_status`, `samples`, `sample_rate_hz`,
`timing_ok` aur mean preview text bhejo. Sample count roughly 4000 ho sakta hai,
fixed 2400 nahi. Expected software status is preview_completed with
mount=proposed_unverified model_ready=False. No emulator/backend/phone needed.
For later manual stop, `-Seconds 0` keeps streaming until Enter/Escape in an
interactive CMD. A forced Ctrl+C/kill may leave a partial file; do not rename
that as completed. Manual keyboard stop is implemented, not physically tested.

Focused automated evidence: five offline Python tests passed for proper
rotation/gravity/fixed bias/model gate, invalid mount profiles, stale/reset/
disconnect/no-stop cases, a 12000-sample synthetic continuous stream, unfilled
timing gaps, configuration provenance and file/no-overwrite behavior. Windows
PowerShell syntax plus five fake duplex cases passed (normal heartbeat/STOP,
stale session, sequence reset, wrong stop count, EOF/disconnect); no port was
opened. The separate sketch compiled on installed ESP32 core 3.3.12 with
`esp32:esp32:esp32c3:CDCOnBoot=cdc`: 324820 program bytes, 15292 global bytes.
No unchanged suites/APK builds repeated or dependencies installed.

Read-only preflight on the existing user stationary calibration passed with
its prior hashes; proposed mount SHA256 is
`6bfbb514fd315f5c093e9e127aae59cddbdddce3edbfd2a0d176efd30a78b3c1`.
This is offline setup validation, not a live continuous capture. Agent did not
upload/reset/open hardware, send alerts or access credentials. Generated data/
builds remain out of Git; saved emulator data/services and unrelated changes
are preserved. Cloud migration stays deferred.

This closes software implementation of proposed lower-back configuration and
continuous session transport. Physical upload/20-second stream, clean manual
STOP, mounting inspection/verification and actual fall-model connection remain
pending. Next boundary is that bench stream followed by explicit mounting
verification, then the existing SisFall path with fake senders first.

### Windows PowerShell stream startup correction — 2026-11-14

User-reported first continuous invocation failed at the `MountFile` default:
`Join-Path` received an empty `$PSScriptRoot` during parameter binding. This
failure occurred before serial access; it supplies no physical stream result.
Resolve the default mount path after parameter binding from `$PSCommandPath`
(with invocation-path fallback), and use that directory for Python execution.
Explicit `-MountFile` remains supported. No firmware changes or new upload are
needed for this correction; the separate continuous sketch is still required.

Added `-CheckSetup`: validates configuration without opening serial or creating
capture output. Focused automated evidence: one new Windows regression passed,
launching actual `powershell.exe -File` twice from an unrelated working folder
with synthetic calibration, default/explicit mount paths and paths containing
spaces; neither invocation created its output directory. Existing five fake
duplex protocol cases and PowerShell syntax check also passed without opening
a device. Prior offline/firmware-build evidence above is reused unchanged.

The next manual step is the same 20-second command above, with Serial Monitor
closed. Physical continuous capture, clean manual stop and mounting verification
remain pending; model readiness remains false. No emulator, production or
provider operations were performed for this fix.

### First physical continuous capture: timing refusal — 2026-11-14

User supplied a completed 20-second COM13 capture with a matching clean STOP:
`mpu6500-stream-20261114-143809-ce0144e4.csv`. Read-only agent inspection of
the actual raw file and saved report confirms 4001 contiguous firmware-assigned
sequence numbers over 20.010 device seconds, 199.90005 Hz average, zero
near-range samples, but nine intervals outside the unchanged 2.5–7.5 ms gate.
Minimum/maximum intervals are 1.049/9.998 ms. Thus transport completion passed
for this user-run capture; timing quality did NOT pass. Contiguous firmware sequence
numbers cannot prove no IMU updates were missed. The raw file SHA256 is
`967a9b05d3de4c5ba5d60187a0a5a494e11103758b3d4b34574af590bf3c8c9a`.

Long-gap events begin at relative device times 2.968, 4.969, 8.971, 10.972,
14.974 and 16.975 seconds, several followed by short catch-up intervals.
The installed ESP32 core 3.3.12 `cores/esp32/main.cpp` invokes
`yieldIfNecessary()` between sketch `loop()` calls on single-core targets:
every >2000 ms it inserts `vTaskDelay(5)`. This matches the periodic pattern
and is the strong likely cause, not an instrumented proof of every delay.
Primary source: [Arduino core 3.3.12](https://github.com/espressif/arduino-esp32/blob/3.3.12/cores/esp32/main.cpp).

Changed only the continuous sketch's session loop: an active session remains
inside one `loop()` invocation until STOP/error instead of returning to that
periodic wrapper between acquisitions. Commands, session checks, host heartbeat
and real acquisition timestamps remain active. Each pass retains `delay(1)` so
RTOS/idle/USB tasks run, and feeds Arduino's optional loop watchdog when enabled.
No core/package files, timing thresholds, sample data, calibration, pose mapping,
or old bounded-capture sketch were changed. No synthetic samples or timestamps
are inserted to hide gaps.

Focused offline verification re-parsed the original actual file in memory using
the fixed saved bias and existing parser: expected `quality_refused`, nine bad
intervals, model readiness false; raw hash unchanged. This is offline analysis
of a user-run measurement, separate from automated synthetic tests and physical
validation of the new firmware. Prior host/protocol tests are reused unchanged.
The updated sketch compiled successfully using installed ESP32 core 3.3.12,
`esp32:esp32:esp32c3:CDCOnBoot=cdc`: 324854 program bytes and 15292 global
bytes. Compilation is not physical timing validation; the agent did not open
COM13 or upload firmware. Build artifacts remain outside Git.

Mean proposed-body acceleration `[0.27446,-0.05456,-0.95702]` g is a bench
orientation result, not upright lower-back mounting evidence. Mount remains
`proposed_unverified`, and no model inference or alert sends occurred.
Next: manually upload the updated continuous sketch, close Serial Monitor,
repeat the same 20-second bench command and inspect the NEW timing result.
The old refused capture/report must remain unchanged. Physical validation of
the timing correction, manual stop and final mounting are still pending.

### Physical continuous timing retest passed — 2026-11-14

User reports a new COM13 run after uploading the corrected continuous sketch:
`mpu6500-stream-20261114-144624-f4b4f3a3.csv`, session
`f4b4f3a3776943c78cc212a6b4f8d6f5`. Read-only agent re-parsing of the actual
raw file with the original fixed calibration and proposed mount reproduced all
saved report fields and provenance hashes exactly, with no writes:

- Clean session/count STOP, 4004 contiguous firmware sequence numbers.
- 20.010999 device seconds; 200.039988 Hz average.
- Intervals 4.000–5.000 ms; zero abnormal intervals and zero near-range samples.
- `preview_completed`, `timing_ok=True`, no movement bias refit.
- Raw SHA256 `01b3827a9f55aae6d4635b553b4e88889b3a4ac1786cb2424b987d9e43ecd9f7`.

This is user-run physical USB evidence plus independent offline recomputation,
not an agent-operated hardware test or a synthetic-suite result. It supports
the timing correction for this 20-second bench run; it does not establish
long-duration reliability or prove every internal sensor update was read.
The earlier nine-anomaly capture remains refused and untouched. No unchanged
suites/builds were repeated for this documentation-only checkpoint; previous
compile and fake-protocol evidence is retained separately above.

Mean proposed-body acceleration `[0.09626,-0.05283,-0.98345]` g still describes
the current bench pose, not the intended upright belt pose `[0,-1,0]` g.
`mount=proposed_unverified` and `model_ready=False` correctly remain in force.
No inference, emulator mutation, provider sends or device access by the agent.

Next manual boundary: same script with `-Seconds 0`, keep the board still for
about ten seconds after streaming starts, then press Enter once in that CMD.
Verify a matching clean STOP and timing result. Afterward inspect/verify the
proposed lower-back mounting orientation before connecting to the model; a
single gravity pose alone cannot establish the horizontal axis directions.
No new upload or recalibration is needed for the manual-stop check.

### Physical manual-stop capture passed — 2026-11-14

User ran the continuous script on COM13 with `-Seconds 0` and supplied a
clean manual-mode STOP result. Actual file
`mpu6500-stream-20261114-145052-3e6d924b.csv` and its complete saved report
were independently re-parsed read-only using the existing fixed calibration
and proposed mount. All computed fields and provenance hashes matched:
704 samples, 3.514 device seconds, 200.056915 Hz, 4.000–5.000 ms intervals,
zero abnormal intervals, zero near-range samples and `preview_completed`.
Raw SHA256: `79ba9bfb48f603344554626a7e223ee158f2203a72421b828345d3b6edd82cf3`;
the raw recording was not modified. The stop marker matches the session and
sample count. The run was about 3.5 seconds, not the suggested ten seconds;
it passes the existing two-second minimum and demonstrates short clean manual
stopping, not long-duration reliability. No repetition is required solely to
turn this into a ten-second claim.

Evidence is user-run physical transport plus independent offline verification,
separate from previous synthetic tests/build evidence. No code changed and no
unchanged suite or build was repeated. No device was opened/reset/uploaded by
the agent. Generated measurements remain outside Git; services and unrelated
local changes are preserved.

`model_ready=False` and `mount=proposed_unverified` remain correct: this is
still the bench pose, not proof of final patient-right/down/forward alignment.
Next boundary is physical inspection of the proposed lower-back orientation:
chip +Y toward the head, +X toward the patient's right, +Z backward away from
the patient. First position the whole assembly on the bench and supply a clear
photo of the sensor arrows/directions; do not wear an exposed breadboard or
change live wiring. Verify upright gravity and horizontal directions before
approving a mount profile or connecting it to model inference. Prior six poses
and gyro turns remain separately user-reported; they need not be repeated just
for this checkpoint.

### Upright proposed-mount bench measurement — 2026-11-14

User photo `20261114_195437.jpg` shows the sensor's printed +Y arrow toward
the top of the image and +X toward image-right. This supports the depicted
proposal; a photo cannot establish the final wearer's horizontal directions.
User then supplied `mpu6500-stream-20261114-145558-61ecdbc7.csv` from a new
20-second upright bench run. Independent read-only re-parsing of the actual
raw recording reproduced every saved report field and configuration hash:

- 4004 samples, matching clean STOP, 20.010699 device seconds, 200.042987 Hz.
- Intervals 4.000–5.699 ms; zero abnormal intervals and near-range samples.
- Mean proposed-body acceleration `[0.03177,-1.03819,-0.09204]` g.
- Raw SHA256 `bede06ec8cfb8e6088dc2ba9aea2a473a825cfc02eb2d9978a597fcd9302bc2c`.

The existing `check_capture(..., pose='y-down')` was also applied IN MEMORY
to samples transformed through the proposed mount with the original saved
gyro bias: `timing_ok=True`, `physical_ok=True`, `gyro_rest_ok=True`. No file
was relabeled canonical, no bias refitted and no sample/report overwritten.
This upright bench alignment passes the existing pose tolerances; mean
gravity is about 5.36 degrees from proposed -Y, with magnitude 1.04274 g.
These are measured bench results, not acceleration scale calibration or a
claim of precise final wearing alignment.

Evidence remains distinct: photo-supported printed-arrow layout, user-run
physical capture, and independent offline report/pose verification. Prior
synthetic tests/build evidence is reused; no unchanged suite/build repeated.
No device access, provider send or emulator/production write by the agent.
Only this evidence documentation changed for the checkpoint.

User confirms only the exposed breadboard assembly is currently available;
there is no plastic enclosure/belt pouch yet. Final body mounting and wearer
right/forward direction verification remain pending. Keep the proposed profile
unverified and model readiness false. Next software task is a continuous USB
adapter for the existing model path, tested first with synthetic/recorded
inputs while preserving the mount gate; it has not been implemented by this
measurement checkpoint. An insulated stable mounting arrangement is needed
before a final worn test. Do not repeat the already user-reported chip-axis
bench checks merely to create another checkpoint.

### One integrated USB/model/backend rehearsal — 2026-11-14

User requests one consolidated test rather than multiple small manual tests.
Added canonical runtime `ai/runtime/usb_model_input.py`: a bounded-state input
adapter for one fresh continuous USB session. It requires the mount's existing
model-readiness gate BEFORE accepting input, validates metadata/session/header,
subtracts the fixed chip gyro bias before the proper rotation, and returns
model-compatible naive datetimes anchored to an explicit acquisition origin
using actual device timestamp differences. Sequence/clock faults, intervals
outside 2.5–7.5 ms and near-range samples refuse the session before returning
that sample. Refused, disconnected and completed sessions cannot resume; the
caller must discard model/filter state on failure. Exact STOP session/count
and completion quality are required. The adapter opens no port, fits no bias,
constructs no interpreter and publishes no events. The current on-disk proposed
mount still refuses model readiness; there is no CLI bypass or "verified" JSON
status added. This adapter is not yet a hardware-consuming patient worker.

Added ONE runnable integrated rehearsal:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.verify_usb_model_shared_rehearsal
```

Internally, the existing catalogued complete training recording
`sisfall_F01_SE06_R01_complete` is inverse-rotated into SIMULATED USB chip
packets with a synthetic known bias and six-decimal firmware formatting. The
test-only in-memory mount object is used only for this canonical recording;
it does not verify a physical mount and is not loadable from the profile JSON.
The adapter recovers all 3000 recording timestamps exactly and six channels
within 0.00000051 formatting tolerance. The decoded recording runs through the
existing frozen preprocessing/real TFLite inference once. Its genuinely inferred
engine and explicitly labeled USB simulation provenance are supplied to the
existing complete app-session/backend scenario; probabilities/events are not
fabricated. The existing scenario's recorded-event loader is substituted with
that real decoded-recording inference, not a fake interpreter.

Final consolidated automated run passed (one discovered top-level test,
7.400 s): 29 SisFall model windows, one `PFE_0001` possible-fall event, one
app-prepared run under an approved fixture link, idempotent prepare, worker
readiness, simulated monitoring/location, automatic release, one fake push and
one fake email. Same incident ID matched Hospital assignment, denied access
for the other Hospital, acknowledgement/preparing/ambulance-dispatched actions,
Patient history and Caretaker hospital-response projection; dispatch timestamp
matched saved Hospital data. Final run incident:
`1576b3352d77fb26268cb7172790157a2c30fad700ee268ae04866ea5aa7c3d9`.
Simulated packet SHA256:
`680ffa35f59bbee2c53d2ffdd74cb1052758e4d60aec9359d436e13e389937c7`.
Fresh-session/header/origin checks, sticky refusal after reset/gap/clipping,
disconnect, bad STOP session/count and insufficient duration are exercised
inside this same rehearsal. No unchanged historical suite was run. One initial
run also passed; the final run followed added fault cases/discovery isolation.

The actual upright file `mpu6500-stream-20261114-145558-61ecdbc7.csv` and
original stationary calibration were additionally supplied to the SAME command
via optional paired `--capture` and `--calibration` arguments. Their existing
4004-row timing/report/provenance checks reproduced read-only; raw hash remained
`bede06ec8cfb8e6088dc2ba9aea2a473a825cfc02eb2d9978a597fcd9302bc2c`.
This physical file was NOT used for model inference. Its proposed mount was
refused by the model-input gate as expected.

Evidence limits: real frozen model on a recorded training fall over simulated
USB packets; in-memory storage, fake Auth verifier, injected location, scripted
call-for-help response, fake provider transports. Network connections were
blocked during model/backend rehearsal. No physical fall, live serial access,
real notification/email receipt, phone UI, current Firebase Auth, live emulator
or production write was tested here. Existing physical timing evidence remains
separate; live UCI and paired activity stay withheld. No APK/firmware changes or
builds were needed. Existing services, exports and unrelated local work remain
untouched; generated input/data/temp state are excluded from Git.

Next boundary: obtain a stable insulated mounting arrangement (user currently
has only the exposed breadboard), confirm final wearer-right/head/backward
directions and review dynamic sensor ranges before approving physical model
input. Then connect the serial reader to this adapter and the app-prepared
session worker for ONE combined physical rehearsal with fake sends first. That
live worker connection and final worn validation are still pending; this
software rehearsal must not be reported as live hardware-to-app validation.

### USB reader connected to Patient session worker — 2026-11-14

Implemented `ai/runtime/usb_serial_reader.py` and a separate explicit
`ai/verification/usb_patient_session_worker.py`. Existing manual/recorded/live
delivery launchers are preserved. USB mode is bound to ONE operator-selected
Patient UID, an exact app-prepared run and its currently approved caretaker
link. It supports FAKE delivery only; no credential/provider-live flags exist.
Mount readiness is checked before lease/model/port/provider access and again
before opening the reader. The current on-disk proposed profile still refuses
that gate; no bypass, verified JSON status or UCI contract change was added.

The real reader uses the existing continuous sketch unchanged: 460800 baud,
fresh START ID, exact metadata/header, bounded fragmented-line buffering,
one-second PINGs, three-second idle/STOP deadlines, real device intervals and
matching STOP count/session. It has no automatic reconnect. Validated packets
go through the existing fixed-bias/proper-rotation adapter and frozen model
pipeline. Model/Flex loading happens before opening a heartbeat-bound device.
The optional dependency is pinned separately in `ai/runtime/requirements-usb.txt`
(`pyserial==3.5`); it was not installed or used for physical I/O in this task.
Transport API reference: [official pySerial API](https://pyserial.readthedocs.io/en/latest/pyserial_api.html).

USB preparation now reserves `patientUSBMonitoringRuns/{run}` and a deterministic
incident ID WITHOUT a fall document, completed emergency, journal or alert.
The existing authenticated Patient API exposes this as `AWAITING_SENSOR_EVENT`.
Worker readiness requires model loading, a fresh handshake and a first valid
packet. Model processing waits for the Patient's captured-location monitoring
start; pre-start packets are validated but not inferred. A genuinely inferred
first possible-fall event is retained in memory, the stream is stopped cleanly,
and at least two seconds of valid input/STOP quality are required before
publication. No synthetic/recorded fall is substituted if input/model fails.

The existing processor then publishes that model event under the reserved ID,
using explicitly scripted Call for Help for this local FAKE-delivery demo.
`patientUSBInputEvidence/{run}` records transport kind, session/count/hash,
fixed-configuration provenance, quality and runtime event identity. Hospital
routing waits for a NEW incident-location submission; the pre-start fix is not
reused as an incident location. Existing shared dispatch handles one fake push
and email. This is one event per bounded app session, not unrestricted daily
monitoring or a real patient's confirmation response.

Disconnect/invalid input or graceful worker Ctrl+C revokes readiness and discards
the model/filter state without creating an emergency. Status polling cannot
retry acquisition. An explicit Prepare tap or prepare-next action may reserve
a distinct run after a known failed USB acquisition; uncertain publication is
not automatically retried. A second worker cannot steal a fresh lease. After
release, a restarted worker can use saved dispatch state without reopening USB
or resending accepted attempts. Changed approval/binding blocks publication/
access, while owner history remains preserved. Pending API checks tolerate a
normal concurrent readiness heartbeat without turning it into an Auth denial.

Patient Dart screens accept the USB/fake source and pending-event response;
the pending reason is accepted only for waiting/ready monitoring states.
Affected Dart files formatted and analyzed clean via the installed SDK. No new
APK was built/installed; phone UI and native locked-phone behavior are untested
for this new source. The phone's existing Stop control is still phone-side;
the USB worker has a separate graceful Ctrl+C shutdown and bounded session.
Final worn/stop-control UX needs confirmation before claiming daily-use support.

ONE integrated automated test command:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.verify_usb_patient_worker
```

Final run: 1 test passed in 6.323 s. Fake fragmented serial transport exercised
the real reader's START/PING/STOP code with the catalogued SisFall training
recording; genuine frozen TFLite inference produced `PFE_0001`, with 408 total
validated packets through clean STOP (not the complete 3000-row trial). Same
incident ID matched fake push/email, nearest approved Hospital, denied other
Hospital access, acknowledgement/preparing/dispatch, Patient history and
Caretaker response/dispatch timestamp:
`c2c48d414fc2f133428a9d9640d56a7f81c54aa35f2a4902c03d0a9eb5507eaf`.
The same single scenario checks no pre-fall documents, duplicate prepare/worker,
unverified mount/live-delivery refusal, disconnect, graceful shutdown, explicit
renewal, stale-lease cleanup race, concurrent heartbeat, released-worker restart,
no duplicate sends and revoked-link access with preserved Patient history.
Initial test expectation was corrected to wait for a complete fragmented packet;
subsequent runs of this same scenario followed actual cleanup/guard changes.
No unchanged broad suites were repeated.

Evidence is fake byte transport + real recorded-input TFLite + in-memory records,
fake Auth verifier, injected GPS and fake senders. It is NOT physical sensor
inference, current Firebase verification, emulator persistence, inbox/phone
receipt or phone-UI evidence. No COM port was opened, board reset/uploaded,
credential read, OAuth/FCM/SMTP call, emulator reset or production write occurred.
Existing services, saved exports and unrelated local work were preserved.

Future launcher shape (CURRENT mount gate refuses before service/device access):
`python -m ai.verification.usb_patient_session_worker --fake-delivery --patient-uid PATIENT_UID --port COM13 --calibration EXTERNAL_CALIBRATION_REPORT`.
Use only the loopback demo Firestore destination, and one selected source worker
per Patient. Real reader use additionally needs the optional serial dependency.
Next boundary is an insulated stable belt mount, actual wearer-right/head/back
verification and dynamic range review, followed by a reviewed mount approval and
ONE combined physical/fake-send rehearsal with an updated presentation APK.
Current profile remains `proposed_unverified`; physical operation is not approved
by the fake fixture's in-memory readiness stub.

### Wi-Fi firmware and laptop preview reader — 2026-11-14

User authorized a wireless sensor-to-laptop milestone; perfboard/wearable and
Android on-device inference remain deferred. Added the separate
`hardware/EFRPS_MPU6500_WiFi/EFRPS_MPU6500_WiFi.ino`,
`ai/runtime/wifi_imu_reader.py`, and manual
`ai/verification/stream_mpu6500_wifi.py` launcher. Existing USB firmware,
reader, Patient worker, app and proposed mount profile are unchanged.

The ESP32 is a one-client LAN TCP server on 18765; laptop initiates the
connection, so no laptop listener, emulator port or firewall mutation is
needed. USB Serial Monitor provisions SSID/PASS/CONNECT at runtime, without
source credentials or enabled Wi-Fi persistence. Per-boot random pairing code
is entered into the Python tool via a hidden prompt and excluded from capture,
reports and logs. This is access-controlled trusted-LAN plaintext preview,
not production TLS or autonomous cable-free boot provisioning. A reset loses
Wi-Fi setup and rotates pairing code; power remains necessary.

Firmware keeps GPIO4/5, WHO_AM_I 0x70, verified register settings, +/-4 g,
6-axis rad/s/g and nominal 200 Hz data-ready acquisition from the USB sketch.
It uses actual esp_timer acquisition timestamps, a bounded 8192-byte TX queue
and nonblocking socket writes. Network stalls/queue overflow/3-second missing
host heartbeat abort instead of blocking silently, inventing samples or
claiming a successful STOP. No automatic Wi-Fi reconnect or stream resume.
Each host START uses a fresh UUID; STOP requires exact session/count and
connection EOF. Framing is explicitly WIFI_V1, distinct from USB raw metadata.

Reader reuses fixed measured bias plus StreamPreview timing, sequence/range
and proposed-axis checks, never fitting movement or feeding inference.
Only protocol-complete quality-passing acquisitions lose the partial suffix.
Refused/disconnected/operator-cancelled acquisitions preserve partial CSV and
refusal report outside the repository. `model_ready=False` always; current
physical Mount.require_model_ready still refuses. No cloud/provider/worker
publication or synthetic call-for-help is involved in this preview.

Focused evidence: ONE integrated automated loopback TCP/fake-board rehearsal
passed in 0.684 seconds. Simulated 1001-sample 200 Hz timestamps were checked
with fragmented/bursty network delivery, heartbeat, clean stop, wrong token,
stale session, sequence reset, oversized line, wrong count, data after STOP,
abrupt disconnect, silent timeout, CLI provenance/partial-file protection,
timing-gap refusal and existing model gate. This is mocked device/acquisition
evidence on real localhost TCP, not ESP32/radio/sensor/model/emulator/UI evidence.
New firmware compile passed with existing ESP32 core 3.3.12 and C3 CDC enabled:
1,002,333 bytes program, 47,016 bytes globals. Initial sandbox attempts blocked
loopback/redirected tool state; focused verification passed outside sandbox.
No board/credential read/upload, radio association, package install, phone UI,
emulator mutation, real provider call or APK build occurred. Existing services,
saved emulator data and unrelated local changes remain preserved.

Next boundary: user uploads the separate sketch, provisions the same trusted
2.4 GHz network and performs the short real capture/disconnect bench rehearsal
in [WIFI_IMU_SETUP.md](WIFI_IMU_SETUP.md). Record actual rate, timing anomalies
and disconnect results separately. Physical Wi-Fi quality and firmware behavior
remain unverified until then; do not bypass the mount gate or start worn falls.

### Wi-Fi connection failure diagnostics — 2026-11-15

User reports WIFI_CONNECT_FAILED on both home router and phone hotspot.
Their Huawei HG8145V5 screenshots establish 2.4 GHz and IBRAHIM SSID enabled,
with WPA/WPA2 PreSharedKey/TKIP&AES configured; they do not establish actual
credential correctness, hotspot band, radio visibility, power/RF quality or
driver failure reason. Do not call the board defective or the security mode
incompatible on this evidence. No router settings were changed by the agent.

Confirmed software limitation: the original sketch hid all connection failure
reasons behind a 20-second generic timeout. Diagnostic revision 2 adds STATUS,
and a manual SCAN after SSID selection (no nearby SSID/BSSID/password output).
Atomic fields carry numeric association/disconnect/IP event state from the
separate event task to the loop; detailed reason/name is printed before the
timeout path calls its own disconnect. Immediate STA startup failure is now
reported separately using STA.begin/connect's boolean result. Removed the
unnecessary asynchronous pre-connect disconnect; the installed STA.connect
already waits for disconnect if currently associated. Root cause of the real
network failures is still unknown; this is a diagnostic correction.

Password persistence/output, peer protocol, reader, sample timing/ranges,
mount profile and model gate remain unchanged. Final focused firmware compile
passed using installed ESP32 core 3.3.12/C3 CDC (1,008,055 bytes program,
47,040 bytes globals), including the last event-label edit; unchanged Python/Flutter
suites are not rerun. No physical upload, serial/radio access, credential read,
emulator mutation, provider send or APK build was performed. Updated manual
instructions are in [WIFI_IMU_SETUP.md](WIFI_IMU_SETUP.md). Next boundary:
user uploads revision 2 and shares selected-scan and reason-code output only,
excluding the password and PAIR_CODE. Physical Wi-Fi success remains pending.

### Target visible, AUTH_EXPIRE and controlled TX-power trial — 2026-11-15

User reports SCAN selected_matches=1 for IBRAHIM, rssi_dbm=-69, channel=11,
auth_code=4, followed by reason=2 AUTH_EXPIRE, associated=0 and no IP on the
next explicit connection. This is user-reported real radio/driver evidence,
not an agent capture. It establishes target reception at scan time but not
password correctness, successful bidirectional authentication or a root cause.
Do not conclude that TX power or a defective antenna/board is responsible.

Revision 3 adds idle-only TXPOWER LOW / TXPOWER DEFAULT, with checked Espressif
API return codes and actual current-power readback on STATUS. LOW requests
34 quarter-dBm (8.5 dBm ceiling; driver quantization may lower the readback);
DEFAULT restores the original pretrial driver limit saved in RAM. The default
power is unchanged unless the operator explicitly requests LOW. No automatic
retry, unbounded power option, new reader, security downgrade, credential
persistence, model/mount gate bypass, or worn-device approval is added.

Focused final firmware compile passed against installed ESP32 core 3.3.12/C3 CDC:
1,008,987 bytes program and 47,048 bytes globals. The unchanged Python
integration evidence is reused. No physical
board/upload/radio operation, credential access, cloud/provider call or APK
build was performed. Next boundary: user uploads revision 3 and tries LOW once
near the AP, recording actual readback and sanitized connection result. Physical
Wi-Fi success and physical 200 Hz timing remain pending. Instructions and
rollback are in [WIFI_IMU_SETUP.md](WIFI_IMU_SETUP.md).

### Wi-Fi association success, capture startup failure visibility — 2026-11-15

User reports WIFI_EVENT associated then WIFI_READY ip=192.168.101.152:18765
after the LOW-trial instructions. Treat as user-reported association/IP evidence;
the actual power readback was not provided, so no root-cause power diagnosis
or physical wireless 200 Hz acquisition is established. Their subsequent Python
capture refused with samples=0 and generic wifi_network_or_file_error. Agent
inspected only selected non-secret fields in the exact user-supplied external
report and the matching raw partial's size: 0 bytes. Those files were preserved.
No ESP32 connection, power change, reset, scan, credential read or radio operation
was performed by the agent. Laptop adapter identity remains unverified.

Confirmed diagnostic gap fixed in wifi_imu_reader.py/stream_mpu6500_wifi.py:
socket connect/setup/START/handshake/read/STOP phases now accompany failures,
with allowlisted exception type and numeric errno/winerror. Local capture-file
errors are reported separately. Original exception strings (which may contain
payloads/secrets) are excluded. No automatic reconnection, new network probe,
model path, changed quality/scaler, firmware or APK change. Partial captures
and original proposed-unverified mount gate remain protected.

Focused verification: the ONE affected integrated synthetic-board/localhost TCP
test passed in 1.429 seconds, including existing timing/framing/clean-stop and
disconnect protections plus startup timeout/refusal/permission, START-write and
sample-read reset, numeric Windows-code retention, file-denial separation,
no secret exception text in reports/stdout and fail-closed reader lifetime.
No real board/emulator/provider operations or firmware/APK rebuild. Existing
services, saved data and unrelated local changes were preserved. Next manual
boundary: rerun the same capture command on the existing powered board and
share reason/stage/type/codes without PAIR_CODE; physical capture remains pending.
See [WIFI_IMU_SETUP.md](WIFI_IMU_SETUP.md) for the new error fields.

### Disconnected boot state and Serial Monitor workflow correction — 2026-11-15

User reports the updated reader now refuses at tcp_connect with TimeoutError
and zero samples, before pairing/sample acquisition. Agent read-only adapter
metadata establishes laptop Wi-Fi 192.168.101.39/24 and selected Wi-Fi route
to .152; no password/profile-key or ESP32 network access. User-performed ping
to .152 times out and reports host unreachable from laptop .39; this is not
a successful ESP32 reply despite Windows counting one received error packet.

After opening Serial Monitor, user supplied ESP-ROM boot banner and revision=3
DISCONNECTED/started=1/associated=0/reason=0, actual TX limit=20.00 dBm. This
establishes current disconnected/default-power state and is consistent with a
restart, but the timing/cause of the restart is unverified. Do not infer the
monitor's earlier closure caused the failure or that a faulty board/TX ceiling
is proven. RAM-only connection setup and LOW trial must be reapplied after a boot.

Corrected the manual Wi-Fi guide: keep Serial Monitor open/minimized during
association and TCP capture, since the TCP reader never claims COM13. The prior
instruction to close it was unnecessary for Wi-Fi and introduced an avoidable
serial-port transition during diagnosis. USB reader instructions are unaffected.
No firmware/reader/model-gate or service changes. No unchanged tests, firmware
compile or APK build is required for this documentation-only checkpoint.

Next manual boundary: reapply LOW/SSID/private PASS/CONNECT with monitor kept
open, use the newly printed IP/current private pairing code, then one CMD ping
without reset/port changes. Association recovery, physical 200 Hz streaming and
disconnect handling remain pending. Existing captures, services, saved emulator
state and unrelated changes were preserved; no agent board/UI/provider actions.

### Wi-Fi TX batching / bounded stall recovery — 2026-11-15

User-reported live Wi-Fi preview reached 504 samples, then refused with
sample_read/ConnectionResetError/Windows 10054; Serial reports tcp_backpressure.
Read-only inspection of the supplied external partial data found contiguous
sequence, 2.514147 seconds / 200.067856 Hz and zero abnormal device intervals.
No STOP, so this is partial timing evidence only, not a full physical pass.
The old firmware aborts after 250 ms without socket progress. Underlying
radio/OS cause remains unproven.

Revision 4 shares an allocation-free 8 KiB C++ TX queue with its host regression.
Batch up to 1024 bytes / 20 ms, retry temporary send waits after 5 ms, force-drain
STOP, and refuse after 500 ms no progress or earlier capacity exhaustion.
Acquisition stays nonblocking; no dropped/reordered samples, timestamp repair,
auto reconnect or gate bypass. Serial-only bounded TX stats and fatal numeric
socket errno aid the next manual diagnosis. Fixed measured bias, framing and
proposed_unverified mount/model refusal remain unchanged.

ONE integrated fake regression passed (0.927 s): actual queue C++ compiled to
WASM with existing NDK clang/Node, 4001 synthetic 200 Hz rows delivered through
the Python loopback reader. A 300 ms fake blockage recovered with partial sends
and ring wrap, identical ordered bytes, 4209-byte high water; ongoing blockage
aborted at 500 ms with 6969 bytes. Normal batching used 835 writes. Existing
framing/auth/disconnect/partial-output protections and mount refusal included.
Firmware compile passed, installed core 3.3.12/C3 CDC: 1,009,737 program bytes,
47,080 globals. No real board/provider/emulator access, upload or APK build.

Software checkpoint complete; physical fix remains pending. Next: user uploads
revision 4, keeps Serial Monitor open, reapplies LOW and private RAM Wi-Fi setup,
uses new IP/code for one 20-second capture, then the explicit disconnect phase.
Preserve partial captures; share only summary/TX stats, never pairing/password.
Setup: [WIFI_IMU_SETUP.md](WIFI_IMU_SETUP.md). Wearable mount remains unverified.

### BLE preview alternative — 2026-11-15

User stopped Wi-Fi work after another revision-4 zero-sample tcp_connect
TimeoutError. Added separate EFRPS_MPU6500_BLE sketch and optional Bleak reader/
capture command; Wi-Fi/USB sources and all external capture data preserved.
BLE firmware uses installed Arduino BLE stack, no Wi-Fi/router or added core
library. USB still supplies power; this is not battery/wearable completion.

Actual acquisition task owns Wire, verified WHO_AM_I/config, timestamp and
bounded 128-packet queue. A second task sends exact 20-byte little-endian
notifications at nominal 200 Hz: seq u32, actual microseconds u32, six raw i16
channels; temperature excluded. No dependence on ATT MTU larger than 23.
The laptop unwraps a real u32 clock wrap and scales chip values before applying
existing measured gyro bias/proposed mount preview. No movement bias refit or
model input. Fresh session, per-boot START access code (not encryption/bonding),
metadata/readiness, heartbeat, count-verified STOP, bounded host queue and
disconnect/sequence/refusal guards; no reconnect/resume. Existing mount gate closed.

ONE integrated fake-GATT test passed in 12.025 seconds: synthetic 1001 samples/
5 seconds, signs/scales, rollover, auth/stale/packet/sequence/disconnect/STOP
count failures, timing-gap refusal, overflow, safe errors and actual CLI file
promotion/partial retention. Windows asyncio sandbox startup hung; stopped only
task-owned test processes and reran outside sandbox; no radio/backend/device
access. Final firmware compile passed core 3.3.12/C3 CDC: 659,605 bytes program,
19,728 globals. Optional Bleak 3.0.1 requirement added, not installed or exercised
against Windows BLE by agent. No model/emulator/provider/phone/APK operations.

Next manual boundary: [BLE_IMU_SETUP.md](BLE_IMU_SETUP.md) upload, Bluetooth on,
optional package install, service-filtered scan, 20-second stillness capture,
then physical disconnect refusal. Real 200 Hz BLE/adapter compatibility remains
pending. Patient worker BLE integration and physical mount validation are later
boundaries; this software checkpoint does not claim hardware/model completion.

### BLE first physical capture: preserve native notify failure — 2026-11-15

User scan found one EFRPS device and a manual capture received 215 packets before
generic idle refusal. User supplied Serial code=5 samples=216 queue_high_water=1
then normal client-disconnect status. Read-only supplied CSV/report inspection:
215 contiguous rows, 1.07 seconds, 200.0 Hz, 4731..5269 us acquisition intervals,
zero abnormal intervals. Partial only; not a full physical pass/quality approval.
This narrows failure to notify, not sensor queue overflow; actual BLE stack
status/error were discarded, so no RF/throughput/root-cause claim is justified.

Revision 2 stores numeric notify status/native code in callback atomics and logs
them from the loop. Python checks session-bound status during streaming pauses
before idle timeout, reports firmware state/code/produced count safely, closes
and preserves partial files. Received row count remains separate. No transport
retry, mount/model access, timing relaxation or changes to range/bias/protocol.
ONE fake-GATT integrated test passed (17.531 s) with matching 215/216 refusal /
CLI partial evidence and previous guards. Final firmware compile passed installed
core 3.3.12/C3 CDC: 659,875 bytes program, 19,736 globals. No agent radio/device/
provider operations or unchanged suites. Native send failure remedy and full
physical capture remain pending; next user action is revision-2 upload/capture
and sanitized notify_status/notify_code output. See BLE_IMU_SETUP.md.

### BLE immediate ENOMEM: bounded same-packet recovery — 2026-11-15

User's revision-2 physical attempt: 271 received / 272 produced, notify status=4,
native code=6, queue high-water=1, then client disconnect. Installed core 3.3.12
uses NimBLE; its headers map status 4 to ERROR_GATT and 6 to BLE_HS_ENOMEM. No
total-heap/RF/sensor root-cause claim; physical full-duration pass still pending.

Revision 3 retains FIFO head until native notification acceptance. Immediate
ENOMEM waits 5 ms between attempts, max 500 ms; 128-sample capacity unchanged.
Native buffers freshly allocated and consumed by API on every result, never
reused/freed twice. No accepted-packet retry, data drop/interpolation, 200 Hz
reduction, auto resume or mount bypass. Other return codes, late errors and
disconnect remain fatal. Actual NimBLE subscription callback gates raw sends;
STOP waits task/queue drain and no failure. One best-effort 7.5..15 ms/zero-latency
link request per connection; actual interval/latency/MTU logged at START. Neither
request submission nor stack acceptance establishes host receipt.

ONE integrated fake test passed (19.861 s), including actual C++ policy/encoder
executed via WASM plus Python GATT reader: 1001 synthetic 200 Hz packets, 300 ms
resource stall recovered identically (60 retries, high water 61), persistent
stall refused after 500 ms (high water 101), other error not retried. Existing
disconnect/auth/session/partial/mount protections included. This tests logic,
not physical NimBLE/RF timing. No agent radio/device/provider or emulator actions.
Final installed core 3.3.12/C3 CDC firmware compile passed: 659,529 program bytes,
19,784 globals, including sender-task identity and STOP failure guards.
No upload or package changes; no unchanged suites/APK build.
Next boundary: user revision-3 upload, 20-second capture and disconnect phase;
report BLE_LINK/BLE_STOPPED or native abort summary, no private pairing code.
See BLE_IMU_SETUP.md. Previous captures and services preserved.

### BLE 20-second physical bench capture passed — 2026-11-15

User's manual revision-3 workflow produced preview_completed, 4009 samples,
200.04088660037502 Hz, zero abnormal intervals/near-range samples, model_ready=False.
Agent read the supplied external report/CSV without modification: 20.035904
device seconds, 3.831..5.990 ms intervals, proposed_unverified mount, fixed bias /
no movement refit. Independent CSV cross-check confirms 4009 contiguous rows
(0..4008), exact session/count STOP footer, matching rate and no abnormal gaps.
Capture artifacts stay outside repository; services/emulator data untouched.

This is user-performed physical BLE evidence with read-only artifact review,
separate from earlier fake C++/GATT and emulator evidence. No agent scan/device/
provider action, repeated suites, firmware compile or APK build. Link parameters
and retry counter lines not supplied: no claim this physical run exercised a
resource stall or negotiated a particular interval. One bench pass only; mount
is still unverified and model/session-worker BLE integration remains closed.

Next concrete step: repeat manual capture, press RST after ble_stream_started,
confirm refused partial files and no automatic resume. Physical disconnect test
remains pending. Then separately connect BLE source to the Patient worker while
preserving mount refusal. See BLE_IMU_SETUP.md; raw data and unrelated work preserved.

### Physical BLE reset refusal passed — 2026-11-15

User confirms pressing RST during capture (estimated 10–12 s after start).
CMD returned refused with 3318 samples, TimeoutError at ble_status_check,
model_ready=False and partial CSV. This expected fail-closed result does not
prove Windows delivered a particular disconnect callback. Read-only supplied
artifact review verifies 3318 contiguous rows, 16.581468 device seconds /
200.04260177687524 Hz before interruption, zero abnormal intervals, no STOP
footer and no promoted chip CSV. Device span and estimated press time are
separate evidence; exact press time was not instrumented. Report retains
no_automatic_reconnect=True; no interrupted-session resume by this single-use path.

Physical/manual result plus read-only saved artifact verification; automated
tests and previous 4009-sample normal capture remain separate. Documentation-only
checkpoint, no repeated tests/builds, board/radio/emulator/provider action or raw
data in Git. Existing services, captures and unrelated work preserved.

Next planned boundary: gated BLE source for the Patient session worker, approved
link/readiness checks, fake senders and one integrated verification. Current BLE
transport remains preview only; final mount/worn validation, model readiness and
physical fall inference remain unverified. After RST use the new private code for
any explicitly started new capture. See BLE_IMU_SETUP.md.

### BLE source connected to Patient session worker, gate preserved — 2026-11-15

Added strict BLE model-reader facade and fake-only operator worker reusing USB
ownership/link/approved-request/binding/lease and publication checks. Shared
worker source/path hooks keep USB defaults; BLE has separate pending/evidence
collections and eventSource=ble_sensor. Patient backend handles readiness,
pending/released view, failed-session explicit renewal and exact-link history;
Patient page accepts BLE fake source label. No APK or firmware rebuild.

Preview values never feed inference: strict raw-chip parsing applies fixed bias /
mapping once, validates timing/range BEFORE preprocessing, uses device acquisition
time, exact binary packet hash and count/quality-checked STOP. First valid packet
gates readiness; no fall at reservation, no automatic acquisition resume. Current
Mount refuses before code prompt/scan/model/backend. Actual CLI --check-setup on
existing calibration/proposed mount returned expected physical_mount_not_verified.

ONE integrated offline test passed in 4.712 seconds: recorded SisFall synthetic
i16 GATT, real frozen TFLite PFE_0001, 417 packets, matching binary hash, shared
incident ID for fake FCM/email once and approved closest hospital dispatch/history.
Verified disconnect/renewal, graceful shutdown, lease races, duplicate prevention,
approval revocation/history preservation, timing/STOP rejection and no mount bypass.
Test mount is Python-only recorded fixture, not an operator profile. In-memory
storage/fake auth/GATT/senders; no actual BLE/emulator/provider operations. Test
harness Windows wakeup sockets preinitialized, then all new sockets denied with
type-compatible guard and zero asyncio errors asserted. Earlier noisy run discarded.
Single affected Dart page analyzed clean (26.9 s); no unchanged suites/builds.

Physical BLE worker/phone/model test remains blocked by unverified final mount.
Earlier standalone BLE normal/reset captures remain separate physical evidence.
Next boundary is rigid lower-back mounting and fixed body-frame/physical quality
validation before approved mount policy, then a separately authorized hardware
worker rehearsal. Setup/limitations: [BLE_PATIENT_SESSION_WORKER.md](BLE_PATIENT_SESSION_WORKER.md).
Existing captures, running services and saved emulator data preserved.

## Later stage — timed body-frame capture

Use this bench check before connecting the sensor to inference. The board
or its adapter must emit the six channels in the locked body frame: +X
toward the patient's right, +Y down, and +Z forward at the waist or lower
back. Convert sensor chip axes and units upstream. Keep that mapping fixed
for all bench poses and for the final mount.

## Capture format

Save a UTF-8 CSV with this exact header and one row per acquired sample:

```csv
seq,t_us,acc_x_g,acc_y_g,acc_z_g,gyro_x_rad_s,gyro_y_rad_s,gyro_z_rad_s
0,2500000,0.01,-1.00,0.02,0.01,0.00,-0.01
```

- `seq` increases by one for every acquisition.
- `t_us` is the board's monotonic acquisition clock in microseconds. Do not
  substitute USB arrival time, wall time or a generated sequence-based clock.
  Record a fresh file after a board reset or timestamp rollover.
- Acceleration is in `g` and includes the gravity response at rest. Gyro is in
  `rad/s`. Target 200 samples per second. Verify the board/firmware's
  configured transport before opening a port.

For USB serial, connect the board, identify the COM port that appears in
Device Manager and confirm the baud rate from the firmware. Close any serial
monitor holding the port. If the firmware emits the CSV header at the
beginning of a stream, the optional Windows capture script waits for it and
captures for five seconds. Start the firmware stream after the script says
it is waiting for the header. Pick a fresh output filename for each capture.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
powershell -NoProfile -File "ai\verification\capture_imu_serial.ps1" -Port ACTUAL_COM_PORT -Baud ACTUAL_BAUD -OutputPath "%TEMP%\efrps-imu-y-down.csv"
```

If the board uses a different transport or emits a different format, save its
original output and adapt it using the actual firmware's mapping and units.
The checker also accepts CSV exported by a serial monitor or other capture
tool. At 200 Hz, verify that the chosen serial baud can carry the full CSV
row and framing overhead for each sample.

## Check the capture

Start with the wearable's normal upright orientation, with +Y pointing at
the floor. Hold it still throughout the first capture.

```cmd
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.check_imu_capture "%TEMP%\efrps-imu-y-down.csv" --pose y-down
```

Check `timing_ok: true`, `physical_ok: true`, zero sequence errors, and a
mean close to `[0, -1, 0]`. Timing comes from device timestamps. The bench
check requires at least two seconds, a rate within 5% of 200 Hz, contiguous
sequence numbers, and every interval inside the contract's 2.5–7.5 ms normal
range. These are bring-up gates, separate from the runtime's gap repair.
Run with no pose or turn to check timing alone.

Repeat the stationary capture for `x-up`, `x-down`, `y-up`, `y-down`,
`z-up`, and `z-down`. For `x-up`, the mapped +X arrow points at the ceiling;
for `x-down`, it points at the floor. Apply the same convention on Y and Z.
The checker looks for approximately +1 or −1 g on the chosen axis, little
acceleration on the other axes, and near-zero gyro. These captures test axis
order, sign and acceleration scale.

For gyro, make one slow positive 90° turn about each mapped axis in three
separate captures. Hold still for the first second, point the right thumb
along the positive axis and turn in the direction the fingers curl. Finish
within the capture and hold still again. Run the checker with
`--turn x-positive`, `--turn y-positive`, or `--turn z-positive` instead of
`--pose`. The chosen axis should integrate near +1.57 radians, and the
other axes should integrate near zero.

## Evidence and next step

Three focused tests passed on synthetic captures. They cover static axes,
gyro signs and units, invalid data, timing and dropped sequence numbers.
The CSV command also passed a synthetic 200 Hz upright smoke check. The
optional PowerShell capture script passed syntax validation.
Physical measurements are pending. Capture and check the upright pose
first, then the other poses and turns. Use the device's measured results to
verify the mapping before wiring samples into the existing fall pipeline.
This check does not calibrate the unresolved UCI mapping.
