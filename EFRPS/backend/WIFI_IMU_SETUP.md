# Wi-Fi sensor preview — easy Windows setup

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

2026-11-15 diagnostic revision 2 mein reason/status aur selected-network scan
add huay hain. Updated sketch dobara upload karo, phir Serial Monitor mein
`STATUS` bhejo. `WIFI_DIAG revision=2 ...` aana chahiye.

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

IP note karo aur pairing code privately copy karo. Password aur PAIR_CODE
chat/screenshot/git mein mat bhejo. Firmware commands/password echo nahi
karti, lekin Serial Monitor ke input mein typed text tumhe nazar aa sakta hai.
Serial Monitor band karo, USB power connected rehne do, Arduino minimize karo.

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
