# BLE sensor preview — easy Windows steps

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
BLE_READY revision=2 name=EFRPS-IMU preview_only model_ready=False
PAIR_CODE <current per-boot private code>
```

Code privately copy karo; screenshot/chat mein share mat karo. Wi-Fi wala
purana code nahi chalega. Ab Serial Monitor khula/minimized rakho, cable lagi
rehne do; readings BLE se aayengi, COM13 sample reader use nahi karta.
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
8 invalid/auth/session/control command. Timing/range failures also refuse.
Revision 2 adds numeric notify_status and notify_code to the Serial abort line.
These are the installed BLE library status and native stack error; code=5 alone
only says notification failure, not its cause. No callback payload/secret is logged.
Reader queries session-bound firmware status during a notification pause (at most
once per 0.5 s on empty reads) before reporting a generic idle timeout. A firmware
refusal now prints firmware_state, firmware_code and firmware_samples; received
samples remains the independently verified CSV row count. Reports use allowlisted
reasons/stages, never third-party exception text. Upload revision 2 to obtain
native notify diagnostics; reader improvements also work with revision 1.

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

Not wired into Patient session worker/inference. Model stays on laptop; current
mount require_model_ready still refuses. 200 Hz physical BLE throughput,
adapter compatibility and disconnect phase remain USER TEST PENDING. No promise
that BLE will solve the unproven physical RF/power issue behind earlier Wi-Fi.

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
