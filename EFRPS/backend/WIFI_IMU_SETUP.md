# Wi-Fi sensor preview — easy Windows setup

2026-11-15: User paused Wi-Fi troubleshooting after revision-4 tcp_connect
TimeoutError with zero samples. Continue with [BLE_IMU_SETUP.md](BLE_IMU_SETUP.md).
This guide/firmware remain preserved; no successful physical Wi-Fi capture claimed.

Scope: sensor -> ESP32-C3 -> local Wi-Fi -> laptop CSV/quality report.
Model, Patient session worker, emulators, phone APK, FCM/email aur hospital
workflow is command se start nahi hotay. Mount gate closed hai.

## 1. Board aur laptop ready karo

- Breadboard ko table ki nonconductive surface par rakho; abhi belt par na pehno.
- Existing sensor wiring same: 3.3 V, GND, SDA GPIO4, SCL GPIO5; AD0 low and NCS high.
- Laptop aur ESP32 ko same trusted home/lab network use karna hai. ESP32 ke
  liye 2.4 GHz WPA2/WPA3-Personal-compatible Wi-Fi chahiye. Enterprise/captive
  portal/open-network setup is sketch mein nahi hai. Guest/client isolation
  wala network board aur laptop ko aapas mein block kar sakta hai.
- Abhi USB cable power aur initial setup ke liye lagi rehne do. Readings TCP
  se aayengi; COM13 se sample capture nahi hoga. Laptop ka internet on reh sakta hai.
- Emulators/backends ko close/reset mat karo. Is preview ko unki zaroorat nahi.

## 2. Separate Wi-Fi sketch upload karo

Arduino IDE mein File -> Open se ye file kholo:

`D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\hardware\EFRPS_MPU6500_WiFi\EFRPS_MPU6500_WiFi.ino`

Purana USB sketch edit nahi karna. Board `ESP32C3 Dev Module`, current COM13
(ya Device Manager wala actual port), USB CDC On Boot `Enabled` select karo.
Upload arrow dabao. Upload finish hone ke baad Serial Monitor kholo, baud
`460800`, line ending `New Line` rakho. Zaroorat ho to RST ek baar dabao.

Is sketch mein Wi-Fi password paste/save nahi karna. Upload firmware ko
replace karega; laptop par saved old USB sketch/captures preserve rahenge.

## 3. Wi-Fi details sirf Serial Monitor mein do

Message box mein neeche wali har line alag bhejo. Brackets/placeholders ko
apne actual values se replace karo; angle brackets type nahi karne.

```text
SSID <apne Wi-Fi ka exact naam>
PASS <apne Wi-Fi ka password>
CONNECT
```

Expected sequence: `SSID_SET`, `PASS_SET`, `WIFI_CONNECTING`, phir:

```text
WIFI_READY ip=192.168.x.x port=18765
PAIR_CODE <32 lowercase hex characters>
```

SSID/password firmware source ya new credential file mein save nahi hotay;
sketch unko provisioning RAM se connection attempt ke baad clear karta hai,
aur Wi-Fi persistence disabled hai. Wi-Fi library ko active connection ke
liye configuration RAM mein chahiye hoti hai. Restart/power loss ke baad
USB se ye setup repeat hoga; har boot naya pairing code banata hai.
Connection fail ho to correct SSID/PASS dobara bhejo, phir CONNECT.

### Agar router aur hotspot dono par connection fail ho

2026-11-15 mein reason/status aur selected-network scan revision 2 par add
huay; revision 3 mein bounded TX-power trial aur current revision 4 mein TX batching hai. Updated sketch
dobara upload karo, phir Serial Monitor mein `STATUS` bhejo.
`WIFI_DIAG revision=4 ...` aana chahiye.

Ek waqt mein sirf ek known 2.4 GHz network test karo. Har line alag bhejo:

```text
SSID <exact network name>
SCAN
```

`WIFI_SCAN_DONE` ka wait karo. Scan selected network ke liye sirf matching
AP count, RSSI/channel aur authentication enum print karta hai; SSID/BSSID,
nearby network list aur passwords print nahi karta. Phir `PASS <actual password>`
aur `CONNECT` alag bhejo. Failure par `WIFI_DIAG` reason/name ka output lo;
20 seconds ke baad `STATUS` bhi bhej sakte ho. Wi-Fi details setup ke baad
clear hoti hain, isliye scan/retry ke liye SSID/PASS dobara enter karna hoga.

Sirf `WIFI_SCAN_...`, `WIFI_DIAG...`, `WIFI_EVENT...` aur failure-status lines
share karo. PAIR_CODE/password kabhi share mat karo. `selected_matches=0`
means is scan mein target visible nahi tha, defective board ka proof nahi.
`AUTH_FAIL`/handshake reason bhi apne aap wrong-password ka conclusive proof
nahi. `associated=1` with no IP narrows diagnosis toward IP acquisition.
Original driver reason timeout par hamare own disconnect se PEHLE snapshot
hota hai; later explicit-disconnect events alag lines par aa sakte hain.
Router encryption ko blindly change/disable mat karo; reason pe next step decide hoga.

### Target visible, lekin AUTH_EXPIRE: one reversible bench trial

User-reported scan saw one IBRAHIM match, RSSI -69 dBm/channel 11/auth enum 4.
Subsequent connection reported reason=2 AUTH_EXPIRE without association/IP.
This indicates incomplete authentication (or that reason from the AP), not
conclusive wrong-password, bad-board or excessive-TX-power evidence.

Revision 3 permits exactly two new commands while idle: `TXPOWER LOW` and
`TXPOWER DEFAULT`. LOW requests an 8.5 dBm ceiling through Espressif's API;
the driver can quantize this, so the actual returned limit is printed too.
No arbitrary power, automatic retry, router security change or model access.
Keep board on the bench near the AP, antenna end clear of metal/contact.

After uploading current sketch, STATUS must say revision=4. Send each line:

```text
TXPOWER LOW
SSID IBRAHIM
PASS <your actual private Wi-Fi password>
CONNECT
```

First wait for `WIFI_TX_POWER mode=LOW requested_limit_dbm=8.50` plus the
actual-limit readback. If SET_FAILED/READ_FAILED appears, report that instead
of claiming this trial ran. Do not reset between LOW and CONNECT. Wait up to
20 seconds; share only WIFI_TX_POWER/WIFI_DIAG/WIFI_EVENT and result lines,
excluding password/PAIR_CODE. A WIFI_READY result permits the existing 20-second
preview next; association alone does not verify 200 Hz delivery.

If it fails, `TXPOWER DEFAULT` restores the limit saved before the first power
command in this boot (idle only); RST also discards the trial and Wi-Fi setup.
If it succeeds, leave LOW for that bench capture and record its use. This is
not validated final range/battery tuning or autonomous wearable operation.

IP note karo aur pairing code privately copy karo. Password aur PAIR_CODE
chat/screenshot/git mein mat bhejo. Firmware commands/password echo nahi
karti, lekin Serial Monitor ke input mein typed text tumhe nazar aa sakta hai.
Serial Monitor KHULA rakho, USB power connected rehne do; Arduino minimize
kar sakte ho. Wi-Fi reader TCP use karta hai, COM port nahi, isliye monitor
band karna zaroori nahi. Is diagnostic attempt mein serial-port open/close
transitions, RST aur cable changes avoid karo; kuch setups par ye reset se
coincide kar sakte hain. Reset ka exact cause abhi prove nahi hua.

Pairing code access check hai, encryption nahi: ye local trusted-network
bench protocol hai, internet/public-network production transport nahi.
Router port forwarding, laptop inbound server aur firewall rules ki zaroorat nahi.

## 4. Ek CMD mein preview chalao

Ye commands Windows CMD ke liye hain. Koi trailing backslash `\` add mat karo.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "EFRPS_PYTHON=C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
set "EFRPS_IMU_CALIBRATION=%LOCALAPPDATA%\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json"
set /p "EFRPS_WIFI_HOST=Board ka IP likho (sirf WIFI_READY wala IP): "
"%EFRPS_PYTHON%" -m ai.verification.stream_mpu6500_wifi --host "%EFRPS_WIFI_HOST%" --calibration "%EFRPS_IMU_CALIBRATION%" --check-setup
```

`set /p` ke baad IP type karke Enter dabao. Ye command input ka wait karegi.
Calibration path pehle wali measured stationary calibration ka hai; agar tumne
file move ki hai to uska current full path set karo. Uska original sibling
CSV bhi wahin hona chahiye. Tool saved bias validate/reuse karta hai; movement
capture par bias dobara fit nahi hota. No pip install/new Python dependency needed.

`wifi_setup=passed no_network_access no_output_created model_ready=False`
aaye to same CMD mein:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.stream_mpu6500_wifi --host "%EFRPS_WIFI_HOST%" --calibration "%EFRPS_IMU_CALIBRATION%" --seconds 20
```

`Board pairing code` prompt par privately copied code paste karo, Enter.
Characters screen par nahi dikhenge. Board ko table par stable rakho. Takreeban
20 seconds mein capture khud stop hoga. Kisi app login/alert send ki zaroorat nahi.

Expected, agar real capture quality pass kare:

```text
status=preview_completed
samples=<approximately 4000>
sample_rate_hz=<approximately 200>
timing_ok=True
abnormal_intervals=0
near_range_samples=0
model_ready=False
```

Quality check device ke actual acquisition timestamps use karta hai, Wi-Fi
packet arrival time ya fabricated seq*5000 timestamps nahi. TCP packet bursts
normal ho sakte hain; actual sample gap/sequence error hide/interpolate nahi hota.
Bench timing needs >=2 seconds, rate within 5% of 200 Hz, all acquisition
intervals 2.5..7.5 ms, and no near-range readings. Mean acceleration depends
on current pose; this is not final worn-mount validation.

Files `%LOCALAPPDATA%\EFRPS\imu-captures` mein uniquely save honge:
chip-frame `.csv`, explicitly labelled `.body-preview.csv`, aur `.wifi.json`
report with calibration/mount hashes. Pairing code/password inmein save nahi hotay.
Ye files repository mein move/stage mat karo.

## 5. Disconnect handling — same bench rehearsal ka failure phase

Successful capture ke baad wahi 20-second command dobara chalao. Capture start
hone par board ka RST ek baar dabao. Expected: disconnect/idle refusal,
`status=refused`, `model_ready=False`; raw data `.partial.csv` hi rahega.
Successful final capture/model event nahi banna chahiye. Agent ne ye physical
phase perform nahi kiya; actual result user record karega.

Reader automatic reconnect/resume nahi karta. RST ke baad SSID/PASS/CONNECT
repeat karo, naya IP/code lo, phir explicit new capture. Sirf laptop Wi-Fi
disconnect hua ho aur ESP32 powered/connected raha ho to laptop connection
restore karke fresh capture command chala sakte ho; board host heartbeat expire
hone par previous stream discard karta hai. Ctrl+C bhi partial/refused capture
rakhta hai, lekin ye network disconnect test ka replacement nahi hai.

## Current boundary

This milestone is wireless PREVIEW only. No Patient worker Wi-Fi source or
physical fall inference is enabled. Existing model-readiness gate still refuses
`proposed_unverified` mounting. No production writes/provider sends/APK changes.
Keep the breadboard on the bench. Perfboard/enclosure/battery remain deferred.
RAM-only USB provisioning means this is not yet a cable-free boot workflow;
standalone power and reviewed persistent/provisioning design come later.

### WIFI_STREAM_ABORT tcp_backpressure — revision 4 retry

Revision 4 batches queued CSV into up to 1024-byte nonblocking writes, normally
waiting at most 20 ms for a batch. The queue remains 8192 bytes. Temporary
EAGAIN/EWOULDBLOCK/EINTR waits retry after 5 ms without blocking acquisition;
500 ms without progress or an earlier queue overflow aborts the session.
STOP drains without the batching delay. No sample dropping, fabricated
timestamps, interpolation, automatic reconnect or model-gate change.

For this firmware change, upload the updated Wi-Fi sketch again. Then keep
Serial Monitor OPEN at 460800/New Line, send STATUS (revision=4), and repeat
TXPOWER LOW, SSID, private PASS and CONNECT one line at a time. Upload/reset
discards old RAM provisioning and pairing code: use the NEW WIFI_READY IP and
privately copied code. Do not close the monitor or reset during the capture.
Repeat section 4's 20-second command, preserving earlier partial files.

On completion or abort the monitor prints WIFI_TX_STATS: queued bytes,
high_water, temporary-send waits, max_no_progress_ms and samples. Fatal send
errors also print numeric WIFI_TCP_ERRNO. Share these sanitized lines plus
the CMD summary if it fails; do not share PAIR_CODE/password. A software
regression passing does not prove physical Wi-Fi quality. Keep the mount gate
closed until its separate physical validation is completed.

### WIFI_READY ke baad laptop capture samples=0 par fail ho

2026-11-15 reader update ke baad error ab network/file ko combine nahi karta.
Arduino firmware dobara upload/reset karna is reader update ke liye required
nahi. Existing powered board, same current IP/pairing code aur same laptop
network use karo; pehle ki partial CSV/report ko preserve rakho.

Wahi capture command dobara chalao. Refusal report/output ab safe fields deta hai:

```text
reason=wifi_tcp_connect_failed
error_stage=tcp_connect
error_type=TimeoutError
winerror=<numeric code if supplied by Windows>
os_errno=<numeric code if supplied by OS>
```

Ye example hai, user ke naye attempt ka result nahi. `tcp_connect` means TCP
startup failed; `start_write`/`handshake_metadata`/`handshake_header` means the
failure was later in startup; `sample_read` means streaming read; `stop_*`
means completion did not verify. `wifi_capture_file_error` with capture_file_open
or capture_file_write is local file I/O. Protocol ValueErrors also show the
reader stage. `error_type` and numeric OS codes are allowedlisted; raw exception
messages, filenames from exceptions, passwords and pairing payloads are never
printed. Partial captures remain refused with model_ready=False and no resume.

Share reason/error_stage/error_type/winerror/os_errno and any sample count, not
PAIR_CODE. No IP scan/discovery, firewall disable, new listener or automatic
retry was introduced. If the board was reset after WIFI_READY, provision it
again and use its newly printed IP/code; a stale IP is only one possible cause.

## TX backpressure checkpoint — 2026-11-15

User-reported real capture: 504 samples, ConnectionResetError/Windows 10054 at
sample_read, followed by Serial WIFI_STREAM_ABORT tcp_backpressure. Agent's
read-only inspection of the supplied external partial CSV/report found
contiguous sequence and 2.514147 seconds at 200.067856 Hz, zero abnormal
acquisition intervals; no STOP/full capture pass. This identifies the old
250 ms no-send-progress abort path; it does not prove the underlying RF/OS cause.

Automated/mock evidence: ONE affected integrated test passed in 0.927 seconds.
It compiles the SAME firmware queue C++ to WASM using existing Android NDK
clang/Node, then passes its simulated 4001-row, 200 Hz CSV through the actual
Python localhost reader. A 300 ms blocked writer recovered with partial sends,
ring wrap, exact byte equality/no drops or reorder (4209-byte high water);
continuous blockage refused at 500 ms (6969 bytes, below 8192). Normal batching
used 835 writes rather than 4001 per-row writes. STOP force-drain, overflow,
reset, framing, disconnect/partial-file handling and closed mount gate checked.
All clock/data/backpressure inputs are synthetic; no measured radio throughput.
Test requires installed WASM-capable clang++ and Node; no auto-install.

Firmware compile passed on installed ESP32 core 3.3.12, C3 CDC enabled:
1,009,737 bytes program / 47,080 bytes globals. No agent upload, board network
access, credentials, provider sends, emulator operations or APK rebuild.
Existing captures/services/unrelated changes preserved. Next boundary is the
operator's revision-4 upload and real 20-second capture, then explicit disconnect
phase; physical full-duration delivery is pending, model_ready remains false.

## Verification evidence — 2026-11-14

- One integrated automated test passed in 0.684 seconds using a synthetic
  board over actual localhost TCP; 1001 simulated samples span 5 seconds at
  exactly 200 Hz. Wall-time acquisition was accelerated; no radio/sensor timing
  measurement is claimed. Fragmented/coalesced data, START/PING/STOP, fresh
  session, authentication refusal, bad sequence, oversized line, wrong STOP,
  trailing data, abrupt disconnect and silent timeout were checked. CLI capture
  and refusal/partial files were exercised with synthetic fixed calibration;
  a timestamp gap was quality-refused. Original mount gate stayed closed.
- Arduino CLI compile succeeded with installed ESP32 core 3.3.12,
  `esp32:esp32:esp32c3:CDCOnBoot=cdc`: 1,002,333 bytes program, 47,016 bytes globals.
  Only compilation; no board detection, upload, serial, real Wi-Fi provisioning
  or physical capture was performed.
- Sandbox blocked localhost sockets/redirected Arduino's data directory;
  the same focused test and compile passed outside that sandbox using existing
  local tools. No libraries/core packages were installed. No unrelated suites
  or APK builds were run.

API references: [Espressif Wi-Fi](https://docs.espressif.com/projects/arduino-esp32/en/latest/api/wifi.html),
[Espressif Network](https://docs.espressif.com/projects/arduino-esp32/en/latest/api/network.html).

## Diagnostic checkpoint — 2026-11-15

User reports original generic WIFI_CONNECT_FAILED on both Huawei HG8145V5
home network and a phone hotspot. Screenshots show home 2.4 GHz/SSID enabled,
WPA/WPA2 PreSharedKey and TKIP&AES. No radio logs/capture establish a root cause;
credentials, actual hotspot band, RF/power and driver reason remain unverified.

The sketch now records only numeric event state/reason through atomic fields
from the network callback; formatting/Serial output stay on the loop task.
Added STATUS and explicit pre-connect SCAN for the operator-selected network.
Use the native STA.begin/connect boolean for immediate startup errors and let
STA.connect perform its own waited disconnect when already associated, instead
of requesting an unconditional asynchronous disconnect before every connect.
Password handling, authentication threshold, range/timing protocol, queue,
host reader and closed mount/model gate remain unchanged. This is improved
diagnosability, not evidence that physical connection is now fixed.

Focused verification: final revised sketch compiled successfully against the
installed ESP32 core 3.3.12/C3 CDC configuration (1,008,055 bytes program,
47,040 bytes globals); no board upload, radio scan/connection, real
credential access or provider operation by the agent. Existing unchanged
reader integration evidence above is reused; do not infer that the synthetic
peer exercised Arduino driver events. Next manual boundary is revision=2
STATUS, selected SCAN and one connection attempt, with sanitized reason output.
The final compile includes the last event-label edit; no unchanged test suites
were rerun. Driver reason interpretation follows the manufacturer's
[station scenarios](https://docs.espressif.com/projects/esp-idf/en/v5.4.2/esp32c3/api-guides/wifi.html).

## AUTH_EXPIRE and bounded RF trial — 2026-11-15

New manual evidence is user-pasted scan and reason output only: selected_matches=1,
rssi_dbm=-69, channel=11, auth_code=4; then AUTH_EXPIRE reason=2, associated=0,
with no WIFI_READY/IP. No credentials were shared/read by the agent. The scan
proves reception of a matching beacon at that moment, not successful two-way
authentication or a root cause of either network failure.

Added explicit LOW/DEFAULT power commands and current-power readback to STATUS
(revision 3). Save pretrial driver limit in RAM only, request LOW=34 quarter-dBm
through esp_wifi_set_max_tx_power, check return codes, print driver readback,
and permit DEFAULT restoration. Commands are refused during joining/streaming
or while serving/connected. No default power change or automatic retry is
introduced. Model gate/reader/protocol/credentials/security remain unchanged.
This is a controlled RF/power hypothesis test, not a manufacturer diagnosis
or a claim that this particular board needs reduced power.

Verification: final firmware compile passed against installed ESP32 core
3.3.12/C3 CDC: 1,008,987 bytes program and 47,048 bytes globals. Physical
power readback/association and streaming are pending.
Existing unchanged Python reader evidence is reused. No physical upload,
radio change/scan/connection, credential access, provider call or APK build
by the agent. Next manual boundary: one near-AP LOW trial with actual readback
and connection reason; revert DEFAULT if it fails.

References: [ESP32-C3 reason codes](https://docs.espressif.com/projects/esp-idf/en/v5.5/esp32c3/api-guides/wifi.html),
[ESP32-C3 Wi-Fi power API](https://docs.espressif.com/projects/esp-idf/en/v5.4.2/esp32c3/api-reference/network/esp_wifi.html).

## Association succeeded, laptop startup refusal — 2026-11-15

User reports WIFI_EVENT associated and WIFI_READY ip=192.168.101.152 port=18765
after the LOW-trial instructions. Actual TX-power readback was not supplied;
association success does not establish that reduced power was the root-cause
fix, nor does it demonstrate wireless samples or 200 Hz timing.

The subsequent user-reported Python attempt refused with samples=0 and the old
generic wifi_network_or_file_error. Agent read only the supplied .wifi.json's
selected non-secret fields and stat'ed its matching partial CSV: status/refusal,
host/port match the pasted output and raw file length is 0 bytes. No report,
partial file or prior capture was changed. The old report cannot identify
TCP timeout/refusal, socket setup/write or a local file failure precisely.

Confirmed software diagnostic blocker: the reader's raw OSError boundary and
launcher collapsed network and file failures. Added controlled stage tracking,
WiFiTransportError with allowlisted exception type and integer OS errno/winerror,
and separate local capture-file error reporting. No raw exception message or
pairing payload is included. Refusal still closes/disables that reader and
preserves partial outputs; future attempts require a fresh explicit session.
Model readiness, fixed-bias/quality checks, firmware and protocol are unchanged.

Verification: ONE affected integrated loopback/fake-board test passed in 1.429
seconds. It retains 200 Hz synthetic timing/framing/disconnect checks and adds
startup timeout/refusal/permission/numeric-Windows-code regressions, START-write
and sample-read reset stages, file-open denial separation and secret-text
suppression. Synthetic fixtures only; no real board/LAN-target/credentials/provider
access. No firmware/APK rebuild or unchanged suites. Physical Wi-Fi capture and
the exact user's startup failure remain pending; next step is one manual retry
of the same capture command with the improved safe diagnostic output.

## Board disconnected / boot state after TCP timeout — 2026-11-15

User's improved reader output reports samples=0, wifi_tcp_connect_failed,
error_stage=tcp_connect, error_type=TimeoutError. Pairing verification and sample
reads were not reached. Agent read only laptop adapter/route metadata (no
profile keys): Wi-Fi IPv4 192.168.101.39/24 and selected Wi-Fi route toward
192.168.101.152. Same subnet does not prove end-to-end reachability or rule out
client isolation, stale address, radio loss or a listener issue. No agent probe
or connection to the ESP32 was performed.

User's ping shows timeouts and an unreachable response from laptop .39, not
a successful reply from the board. User then opened Serial Monitor and pasted
ESP-ROM:esp32c3-api1-20210207 plus revision=3 DISCONNECTED/associated=0/reason=0,
and actual_limit_dbm=20.00. This is user-reported boot/disconnected/default-power
evidence, consistent with a restart that discards RAM-only provisioning/LOW.
It does not establish exactly when/why reset occurred; opening the monitor may
itself affect that observation. Do not claim earlier monitor closure caused
the prior TCP timeout, that the radio is defective, or that LOW is a proven fix.

Corrected the earlier unnecessary instruction to close Serial Monitor: for
Wi-Fi TCP acquisition keep it open/minimized throughout re-provisioning, ping
and capture. USB serial-capture tools still require their port to be free;
those unrelated instructions are not changed. This is an operator-workflow
documentation correction, not a firmware change or a verified connectivity fix.

Next manual sequence on current firmware: keep monitor open at 460800/New Line,
TXPOWER LOW (check requested/actual readback), SSID IBRAHIM, private PASS, CONNECT.
Use the newly printed WIFI_READY IP; copy current PAIR_CODE privately. Do not
close monitor/reset between association and a short CMD ping. Share that IP
line and ping result only. If reachable, perform the existing 20-second TCP
capture with current IP/code. Physical streaming/200 Hz/disconnect test remains
pending. No unchanged tests/builds were rerun for this documentation-only
checkpoint; original partial captures, services and unrelated work preserved.
