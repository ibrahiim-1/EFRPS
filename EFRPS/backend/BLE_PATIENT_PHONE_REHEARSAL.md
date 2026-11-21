# BLE Patient phone rehearsal — one step at a time

Prepared 2026-11-16. Patient uses real Firebase login; role/link/session/incident
authority is saved Firestore emulator data. Emergency push/email are FAKE only:
no actual notification or inbox mail is expected. Keep enclosure fixing unchanged.
Charger power / persistent pairing revision 4 is now implemented; follow
[one-time USB provisioning and saved worker code](BLE_IMU_SETUP.md#persistent-charger-pairing--2026-11-18).
With a provisioned board, append `--use-saved-pair-code` to the existing fake
worker command below. Ordinary power cycling keeps its code; fresh preparation
after disconnect is still required. No APK changes for pairing. The location
recovery APK/manual check is recorded below.
User has now supplied successful initial-save and post-charger-instructions
saved-code preview summaries: both 4,010 samples / 200.0698872212683 Hz,
timing_ok=True, zero abnormal/near-range samples. The second command loaded the
saved code without prompting. This is operator-reported preview evidence only;
power switching was not independently observed. The subsequent Patient run is
recorded separately below.
No person fall. Agent has NOT installed the APK, started services, read keys,
opened Bluetooth or performed the phone/model test.

Previous recovery APK: frontend/build/app/outputs/flutter-apk/app-presentation-ble-recovery-debug.apk
(166606289 bytes; SHA256
4e67c479e2715ff1a311cd02dd2d85ecab78004d0ffe102b5cadbe63bc870e0e).
Built from the presentation entry/normal debug flags with existing locked tools;
prior named presentation APK preserved. Package com.example.efrps_mobile,
versionCode 1/versionName 1.0.0. APKs stay outside Git.

## Patient fall confirmation — 2026-11-19

The Physical BLE and USB Patient workers now open a 20-second response
window when the model detects a possible fall. The Patient dashboard shows
a countdown with **I am okay** and **Call for emergency**. The Android
monitoring service plays a looping alarm and repeating vibration while the
prompt is pending. It silences them when the prompt clears, at the deadline,
or when the service stops. Phone alert timing depends on when it receives
the detection and actual sound/vibration depend on device settings.

- **I am okay** clears the prompt and keeps the sensor stream running. The
  worker resets the detection window for the next event. No Hospital case
  or Caretaker/family alert is published for the dismissal.
- **Call for emergency** processes an authenticated, run-bound response and
  uses the existing fake-delivery emergency flow.
- **No response** is selected by the worker at the backend deadline. It
  publishes EMERGENCY_NO_RESPONSE through the same fall processor. The phone
  cannot submit this decision directly. A prompt opened before the monitoring
  window ends can finish even if its 20 seconds extend past that window.

Responses are tied to a unique prompt and stored atomically. A new run cannot
replace an active prompt. A confirmed sensor fall requests fresh incident
location on the active phone, while preserving the existing locked-phone
location path. Recorded/scripted demo modes still use their existing paths.
The current local demo requires an active worker and a valid stream to
finish publication. This does not cover worker or sensor failure mid-prompt.

Verification: 19 offline Python tests passed. These include real frozen
SisFall inference over synthetic BLE GATT with explicit Call for emergency,
fake push/email and Hospital flow. A separate synthetic USB test verifies
dismissal keeps the run streaming and a later detection resolves only at the
deadline, including detection near the end of the armed window. Two targeted
Flutter widget tests passed. The Android presentation APK built successfully.
No emulator session was triggered by these automated checks and no provider
sent a message.

On 2026-11-20, the operator reported that **I am okay** and **Call for
emergency** passed on the phone. The operator subsequently reported that the
no-input timeout test also passed. Exact alarm/vibration timing, run IDs and
raw timeout output were not supplied. The offline timeout check is above.

APK: `frontend/build/app/outputs/flutter-apk/app-presentation-fall-confirmation-debug.apk`
(166612083 bytes, SHA-256
`e81bc23dbe1a3392f8293c0a2056ea7c0e55f5ba7daba64b9471ad53a66e264d`).
Install over the existing presentation app. Restart CMD 3 backend and CMD 4
BLE worker so both load the new confirmation logic. Keep CMD 4 on
`--fake-delivery` and `--use-saved-pair-code`. Prepare a fresh fake BLE run,
start monitoring with Location ON, and perform controlled box motion on a
table. First verify **I am okay** silences the phone and clears the prompt
while streaming continues. Then check Call for emergency and timeout on
separate detections. See Android [alarm audio](https://developer.android.com/reference/android/media/AudioAttributes#USAGE_ALARM)
and [vibration waveform](https://developer.android.com/reference/android/os/VibrationEffect).

## Patient fall risk from confirmed sensor history — 2026-11-20

The presentation Patient dashboard now has **Check risk score**. This
read-only request reuses the existing rule-based risk engine and the
authenticated Patient identity. It combines completed BLE/USB demo falls
across distinct runs in the last seven days. The read examines at most 20
recent completed records and identifies the cap in the UI. It checks the
patient/incident/run binding and released sensor evidence, so old replay
fixtures without physical input evidence do not contribute. If qualifying
records are absent, the card reports insufficient data.

This first slice displays 0–100 points and the risk band from confirmed demo
falls. The card identifies that coverage. It does not estimate a probability
of a future fall. Live activity, mobility baseline, shuffling and dismissed
alerts are still separate inputs to integrate. The next engineering task is
to validate the live activity mapping and persist activity coverage across
sessions; the paired UCI activity gate remains in place.

Fourteen focused Python tests, the existing risk-engine example and two
Flutter widget tests passed. A read-only local emulator check found three
qualifying demo events in the seven-day window. The Android presentation APK
built successfully. The phone card is still an operator check.

APK: `frontend/build/app/outputs/flutter-apk/app-presentation-sensor-risk-debug.apk`
(166614999 bytes, SHA-256
`f2c9eb0f4e122e0d8c9bb848fefaf98b84a3b7bda4f7905b953c1b38eb47f8ea`).
Install over the existing app, restart CMD 3 to load the risk read endpoint,
then open the Patient dashboard and tap Check risk score. Existing demo
history suffices for this check.

## Remaining scope against planning requirements — 2026-11-20

The [functional requirements](../documents/Phase%200%20-%20Planning/Functional%20Requirements.docx),
[priority matrix](../documents/Phase%200%20-%20Planning/Feature%20Priority%20Matrix.docx)
and [decision log](../documents/Phase%200%20-%20Planning/PROJECT%20DECISION%20LOG.docx)
specify more than the verified emergency demo:

- FR-03 / F11–F13: the project owner selected the existing rule-based risk
  engine in place of TinyBERT. SisFall TFLite detects possible falls. The BLE
  demo now accumulates HAR70+ activity and calculates risk across sessions.
  Physical activity-label verification and paired UCI calibration remain open.
- FR-04 / F10, F20: emergency location fixes are verified. Continuous location
  updates to an authorized Caretaker map are still a separate feature.
- FR-08 / F15, F25: incident history exists. The audit found no automatic
  incident PDF generation or authorized PDF download in the current app.
- FR-06.5 / F23: the workflow reaches ambulance dispatch. Patient Received
  and Case Closed are missing from the supported Hospital actions.
- FR-02: the current demo is manually armed and bounded. Automatic monitoring
  after login and the full device/permission preflight have not been shown in
  this setup.
- FR-05, FR-07 and F18: registered Hospital routing and escalation exist.
  Caretaker push and family email use fake delivery in this demo. Public
  Hospital/clinic discovery via Places is a separate proposal item. The
  decision log specifies routing to the nearest registered Hospital.
- FR-10: Hospital approval and availability are implemented. Full Admin user
  management and system statistics were not verified in this audit.

The [revised proposal](../documents/Proposal/EFRPS_v2_Revised_Proposal.docx)
also calls for report delivery and estimated fall height, impact and probable
injury fields. Treat those as scope items to reconcile with the supervisor.
The [non-functional requirements](../documents/Phase%200%20-%20Planning/Non-Functional%20Requirements.docx)
list a three-second emergency start target, which should be reconciled with
the new 20-second patient response window and measured from confirmation or
timeout if that interpretation is approved. See the reported timeout result
and the partial risk history milestone above.

## Caretaker history on the fake-delivery setup — 2026-11-19

The operator reported the same incident ID in Patient and Hospital and
“Recent emergencies are unavailable” in Caretaker. Live checks found no
18273 Caretaker listener and no 18273 ADB reverse mapping. The working
Patient/Hospital listener and mapping use 18275. The installed APK sends
Caretaker incident list and detail requests to 18273.

The 18273 launcher now has a read-only mode for the fake-delivery rehearsal.
It exposes only the incident list and detail routes. It verifies real Firebase
Auth against the selected Caretaker UID and reuses the active profile and
exact relationship checks on the saved emulator. The launcher needs the Auth
reader credential already used by CMD 3. Only the operator runs that launcher
with their local credential.

The agent restored and verified the missing phone reverse mapping and checked
the stored data through the Caretaker list/detail service methods locally.
The rehearsed incident was present and its saved dispatch time matched the
Hospital run. This data check did not use a phone token. The focused offline
recent history, emergency access and registration confirmation suites passed
50 tests, including read-only launcher routing, wrong-owner refusal and no
storage writes. The operator verified the phone flow separately below.

### Operator phone verification — 2026-11-19

The operator confirmed CMD 5 reached the read-only listener ready state and
opened the saved incident in Caretaker. They reported that its incident ID,
assigned Hospital and dispatch time matched the Patient and Hospital views.
This completes the three-role history comparison for BLE run
`adaf5ec8509f494b856d87ac26103023`. The saved dispatch timestamp was previously
verified in the emulator as `2026-11-18T18:52:57.641596Z`. No new incident
was needed for this phone check. The evidence is the operator's report plus
the preceding emulator reads. This checkpoint changes documentation only.

Open a separate CMD for the read-only listener and run:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -B -m ai.verification.serve_authenticated_emergency_demo --real-auth --read-only --auth-credentials "C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json" --caretaker-uid "bWjyfEbwrdUZcqE7Rm1831NcXA12"
```

Wait for `authenticated_caretaker_history_ready port=18273 mode=read_only`.
With the phone connected to the laptop, open Caretaker alerts, tap Load recent
emergencies, and review the existing incident. Compare its ID, Hospital and
dispatch time with Patient and Hospital. This uses the installed APK and the
existing incident.

## ESP32 charger power-cut recovery — 2026-11-19

The operator reported that cutting ESP32 charger power during a streaming fake
BLE session changed the original run to `sessionState=failed` with
`incidentPublished=False`. After charger power was restored, a fresh preparation
reached streaming under a different run ID without another pairing-code prompt.
This verifies the observed fail-and-reprepare behavior with saved pairing in the
demo setup. Run IDs and raw outputs were not supplied. The checkpoint records
the operator's report and changes documentation only.

Next, consolidate the confirmed startup order into a presentation checklist:
saved Firestore, Patient/Hospital backend, saved-code fake BLE worker, read-only
Caretaker backend, and both phone port mappings. Rehearse that startup order once
and reopen the existing incident across the three roles. This will check that the
demo can be set up reliably from its saved state.

## Physical BLE demo retest — 2026-11-18

After the backend restart and location recovery APK install, the user reported
successful fresh preparation with the saved-code fake BLE worker. The pasted
inspector output for run `adaf5ec8509f494b856d87ac26103023` showed a fresh worker,
streaming/ready status and no published incident before the controlled box test.
After triggering, the first inspection showed waiting_for_location. The later
operator output for the same incident
`88d023ff9650cc9550941c5d8f32c318a7b359ec52f2441cd3c9876857eb3685`
showed locked_phone/captured, Hospital assignment and ambulance_dispatched.

Read-only emulator checks confirmed persisted BLE GATT evidence (27,973 samples,
200.0701 Hz, timing OK, zero abnormal intervals and near-range samples) and
one accepted fake attempt each for push and email. Hospital acknowledgement
was saved at 18:51:13.682911 UTC and demo dispatch at 18:52:57.641596 UTC.
Preparing was not saved. The current Hospital workflow permits dispatch after
acknowledgement without that optional action. The final operator snapshot
showed the monitoring session expired and the current location health
unavailable, while the incident location remained captured.

This run verifies the recovery, fresh locked-phone incident location and
acknowledgement-to-dispatch path. The subsequent Patient/Caretaker/Hospital
comparison is recorded above. The optional Preparing action and long-duration
wearable reliability remain outside this check.

## Recovery from a failed preparation record after publication

The user reported “Session preparation was not confirmed” and Arduino
“NOT CONNECTED.” Read-only local emulator checks found the previous fake BLE
run still bound to the patient, with a failed preparation record and a released
sensor session. Its published incident had unavailable location and no active
routing, and its monitoring window had expired. Both worker and backend were
running. The fresh preparation request had not created a new run.

An explicit Prepare monitoring session tap now recovers this combination.
The backend requires the original owner and link, current binding, expired
monitoring window and finished no-location routing for a failed published run.
It queues a fresh run and preserves the old incident and history. Status
polling continues to report the existing state. Fake delivery and mount checks
are still required for the BLE worker. The reason the previous worker marked
its record failed remains unknown.

The nine offline session preparation tests passed, including the failed fake
BLE record with a published incident, expiration and active-route denials,
read-only status reporting and preservation of the old data. Read-only checks
confirmed the existing emulator record meets the recovery conditions. Restart
CMD 3, then tap Prepare monitoring session once. The live renewal and locked
phone location results are recorded above. No APK rebuild is needed for the
preparation recovery change.

## Current recovery: incident location and publication handoff — 2026-11-18

User confirmed Location = Allow only while using the app, Precise ON, and a
locked phone with monitoring notification during the failed-location event.
Two code defects were identified; the earlier physical run has no HTTP/provider
trace, so their exact contribution to that particular timeout is not proven:

- While a sensor worker is publishing, the old API could expose a missing or
  partially-created incident as 409/403. The native service treats these codes
  as lost authority and stops. The API now returns 503 sensor_publication_pending
  for the exact authorized, fresh, fake sensor session while publishing, before
  reading a partial case. Existing bounded native polling retries 503. Wrong
  owner/run/link and stale workers still refuse; no incident/location is invented.
- A one-shot Android current-location callback can return a pre-incident cached
  fix. Rejecting that fix ended the old request immediately. Incident requests
  now subscribe to provider updates for at most the existing 12 seconds, ignore
  pre-incident/invalid fixes, and stop all listeners on success, timeout or cancel.
  The monotonic incident boundary, 30-second freshness ceiling, permission checks
  and locked-screen submission gate remain. Readiness retains its existing path.

The expired location-unavailable incident also blocked subsequent preparation.
The UI now offers explicit Prepare next demo session only once expired and
unassigned/unacknowledged; the backend additionally requires no active routing.
The old incident/history/attempts are preserved. Status polling never renews it.
Fake delivery and all mount, bias, timing and model gates are unchanged.

Focused evidence: ONE offline BLE policy/real-TFLite/shared-flow integration
passed in 14.211 s, including polling before and after partial case creation,
wrong-owner/run denials, exact packet quality, fake push/email and Hospital/history
matching. One focused backend recovery test passed in 0.222 s; two targeted
Flutter recovery widgets passed. Initial recovery tests exposed an absent dispatch
field and a test tap before scrolling settled; corrected runs passed. Native
location code compiled in the presentation APK. Fresh GPS callbacks and physical
locked-phone recovery are still manual checks, not automated passes. No real
notification/email, emulator mutation, radio or credential access by the agent.

Android references: [foreground location service restrictions](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)
and [LocationManager current fix/update APIs](https://developer.android.com/reference/android/location/LocationManager).
The service starts from the visible Patient screen; no Always-allow permission
or background auto-start is added by this fix.

Operator steps (phone UI remains manual):

1. Stop monitoring in the phone app before installing the new APK over the
   existing app; do not uninstall or clear data.
2. Restart CMD 3 with its existing authenticated_hospital command so the new
   API/recovery code loads. Keep the saved emulator running. Keep the BLE worker
   fake; if restarting it, enter only the current private board code in its prompt.
3. Restore/check adb reverse tcp:18275 tcp:18275 after any phone cable reconnect.
4. Patient -> Refresh dashboard -> Prepare next demo session once -> ready ->
   Start monitoring with Location ON -> lock. Use a fresh run, not the expired
   incident. Move the enclosed box as previously described, without a person fall.
5. Verify locationStatus=captured and Hospital assignment before acknowledgement;
   then acknowledge the assigned Hospital within its 60-second offer and save
   Preparing/Dispatched. Fake accepted attempts are not real message receipts.

Final APK: `frontend/build/app/outputs/flutter-apk/app-presentation-ble-location-recovery-debug.apk`
(166607298 bytes, SHA256
`f279a38ed2ee56f0293b67de97894f7fb8336db077903ace25eeba151e1dfae9`).
Final presentation build passed in 12.4 s after the recovery UI change; the
earlier native-only build passed in 36.3 s and is not the final install target.
Prior named APKs are preserved. Package/version remains com.example.efrps_mobile,
1/1.0.0. APKs are ignored and not committed. Install in CMD 2 from EFRPS:

```cmd
"C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe" -s R5CRC06R39Y install -r "frontend\build\app\outputs\flutter-apk\app-presentation-ble-location-recovery-debug.apk"
```

After Success, restart CMD 3 using the exact existing authenticated backend
command below (Ctrl+C, rerun). The unchanged worker command remains --fake-delivery.

## Previous recovery: separate preparation timer — 2026-11-17

### Physical BLE model publication; Hospital location boundary — 2026-11-17

After the controlled-box instructions, user supplied a new current-run inspector
snapshot: run 2ad478d1c41f4d6498b4a71498b21762, incident
0c669d70d168e9432775768ed8fcdf926c7731d98ae7ff1154301935564f01e9,
ble_sensor/fake, workerFresh=True, released/triggered, incidentPublished=True.
This is distinct from the earlier readiness-only run. User additionally confirmed
the phone was locked and its monitoring notification was present during box
movement. Exact motion, service continuity and screen state were not independently
observed by the agent.

Agent selected-field, read-only live-emulator checks confirmed persisted input
evidence: real_sisfall, PFE_0001, ble_gatt, 5,013 samples, 200.04789654346612 Hz,
timing_ok=True, zero abnormal intervals and zero near-range samples. Response
is scripted_call_for_help, not a real Patient voice response. Push and email
attempts were both accepted with delivery=fake (16:59:22.903101 and
16:59:25.145338 UTC). Fake acceptance is not notification/inbox receipt.
Only this summary is committed; raw captures/proofs/logs/private codes are not.

At the 17:00:28 UTC inspection, monitoring was triggered but its incident
locationSource was timeout and patientLocation.status unavailable. Hospital
assignment and all acknowledgement/preparing/dispatched timestamps were absent.
The earlier healthStatus=available is not a fresh incident location. Therefore
BLE input -> real-model event -> publication -> fake send attempts is evidenced;
Hospital routing/response and cross-screen dispatch matching are NOT passed.
This is bench-event evidence, not a real person fall or fall-accuracy validation.

The current app submits incident location only through its locked-phone service;
the foreground Retry patient location button applies to non-monitoring runs.
The backend can accept a late incident fix only within the original 3-minute
armed window. Do not force location, revive this run, or claim an expired run
can be repaired by refreshing. Next boundary is diagnosing locked-phone
location/service continuity before another fresh physical rehearsal.
No runtime changes, provider sends, emulator mutations or radio operation were
performed by the agent. Existing automated evidence is reused; no suite/build
was rerun for this documentation-only checkpoint.

The old worker stopped acquisition at 180 seconds even while the phone was
still Ready to start. Preparation now has 10 minutes; the armed monitoring
window remains 3 minutes from Start/current-location confirmation. Total
acquisition is bounded to 13 minutes. This does not make the demo an unlimited
daily-use monitor. Failed/expired sessions still require explicit preparation.

CMD 4 mein Ctrl+C, phir neeche wali existing fake BLE worker command dobara
chalao. Current private board code sirf hidden prompt mein do. Nayi line:
`preparation_window_seconds=600 monitoring_window_seconds=180`.
ESP32 RST, firmware upload, APK reinstall ya emulator reset zaroori nahi.
Phone: Check session preparation -> Prepare monitoring session ek baar ->
Ready to start -> Start monitoring, Location ON -> phone lock.
CMD 2 current-session inspector se streaming/ready/fresh verify karo.
Short readiness rerun ka user-reported result neeche hai. Agar drop aaye to
sirf `ble_worker_failed=...` aur board status lines report karo, private code nahi.

### User-run locked-phone readiness after timer fix — 2026-11-17

After 8683a2b, user confirmed restarting CMD 4, seeing the new timer banner,
starting monitoring and locking the phone. User-pasted current-session inspector
output: eventSource=ble_sensor, delivery=fake, workerFresh=True,
sessionState=streaming, monitoringStatus=ready, incidentPublished=False.
Run: e74218402a4a4a2981761fb01f3fa54b. Reserved incident:
fc6ad3d94f1f2737792ba16819ed17c56990a8ca88032381685627facba49c49.

Evidence is a user-performed physical BLE/phone step plus pasted live-emulator
inspection, not an agent-operated phone/radio check. This confirms readiness at
that snapshot only. No elapsed preparation/lock duration was supplied; a full
10-minute physical preparation window, sustained BLE reliability and physical
model event are not yet verified. The incident ID is reserved, not published.
No code/test/build rerun for this documentation checkpoint; reuse the separate
11.603-second automated timer/model/fake-flow evidence from 8683a2b.

Next boundary: while still within the armed 3-minute window, hold the enclosed
box upright/still for 5 seconds, tilt it to one side about 90 degrees over 1-2
seconds while securely held, then hold still for 20 seconds. Do not drop/strike
the box or perform a person fall. This motion need not trigger the model; lack
of an event is not a transport failure or a reason to bypass the model/mount
gate. Reinspect the current session; only a published physical-model incident
can continue to Hospital acknowledgement and fake shared-flow verification.

## Previous recovery: background heartbeat — 2026-11-16

### User-run readiness recovery result — 2026-11-16

After the heartbeat fix checkpoint ff17a4f, user reported starting Patient
monitoring and locking the phone, then supplied read-only inspector output:
eventSource=ble_sensor, delivery=fake, workerFresh=True, sessionState=streaming,
monitoringStatus=ready, incidentPublished=False. Run:
226e7fc818144dd8a03677964d9aee35. Reserved incident:
65c9151f53508739ff6253108b931ca2cb9ebb25427ef0b5a1d2f2683ef05256.

This is user-performed physical BLE/phone workflow plus pasted live-emulator
snapshot, not an agent-operated radio/phone test or a new independent acquisition
timing measurement. It confirms short-check readiness recovery instead of the
earlier immediate drop. No timed trace or exact lock duration was supplied;
long-duration/worn reliability remains unverified. No published fall exists in
this snapshot; the ID is a reservation, not proof of detection or delivery.

No code changed or test/APK/firmware build repeated for this documentation-only
checkpoint. Prior 32.383-second fake integration evidence is reused separately.
User was instructed to Stop monitoring after this check; actual stop/cleanup
result is not yet supplied. No state reset, service stop or provider send by agent.
Next boundary: genuine physical BLE/model event and resulting same-incident
fake shared flow, with safe controlled device motion only and no person fall.

The following restart procedure documents the recovery just exercised; it is
not an instruction to restart the already working worker again.

User installed the recovery APK and reached a new BLE preparation, but readiness
dropped. User Serial Monitor reported code 6 (1652 samples, queue high water 2,
notify status/code 0, retries 0): host PING watchdog, not a TensorFlow warning.
Selected read-only emulator inspection confirmed a failed BLE/fake job, no
published case/input evidence. The background GATT/heartbeat correction is now
implemented. ONE offline synthetic watchdog/policy/real-model/shared-flow test
passed in 32.383 s; short physical readiness recovery is now user-reported above.

Existing CMD 1 emulator, CMD 3 backend, recovery APK and revision-3 firmware
stay as they are. In CMD 4 press Ctrl+C once to stop the OLD imported worker.
Then rerun the complete CMD 4 command below and enter the CURRENT private code
only in its hidden prompt. Keep USB power, Serial Monitor and phone mapping.
Do not reset the board, start another worker or edit saved sessions. If the
board was reset, use its new private code when restarting CMD 4.

Phone: Patient monitoring -> Refresh dashboard -> explicitly Prepare monitoring
session (or Prepare next demo session when shown). This creates a fresh
acquisition from the failed one; it does not resume/relabel it. Wait for BLE
sensor / fake and Start monitoring, arm with Location ON, then lock for 10–15 s.
Unlock/refresh and run the read-only current-run inspector below. Expected
fresh worker, streaming, monitoring ready, no published incident while still.
Report any new `ble_worker_failed=...` / BLE_STREAM_ABORT status, no private code.
No new APK, firmware upload, real notifications/email or person fall is needed.

Use FOUR CMD windows. Existing expected services reuse karo; duplicate start
mat karo. Stop/restart sirf us process ki known window mein Ctrl+C se. Export,
phone app data aur old sessions delete/reset nahi karne.

## First: CMD 2 — install / free checks

Phone USB debugging ON, cable connected. Board USB power alag connected rahe.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "EFRPS_ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe"
"%EFRPS_ADB%" devices -l
```

R5CRC06R39Y ke saamne device ho; unauthorized ho to phone par allow karo.
Device listed na ho to installation run mat karo. Phir:

```cmd
"%EFRPS_ADB%" -s R5CRC06R39Y install -r "frontend\build\app\outputs\flutter-apk\app-presentation-ble-location-recovery-debug.apk"
```

Expected Success. App khol kar Demo menu check karo; session/backend checks
baad mein. App uninstall/data clear nahi karna. Is step par enrollment mat karo.

## Next: CMD 1 — saved Firestore 8280

```cmd
netstat -ano -p tcp | findstr LISTENING | findstr /C:":8280 " /C:":4473 " /C:":4573 "
```

Expected emulator already chal raha ho to reuse. Unknown port owner ho to stop
karke diagnose karo; taskkill/reset mat karo. Ports free hon to:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
title EFRPS CMD 1 - Saved Firestore 8280
set "EFRPS_AUTH_ENROLLMENT_STATE=D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\ai\evaluation\FallResponse\authenticated_enrollment\emulator_data"
if exist "%EFRPS_AUTH_ENROLLMENT_STATE%\firebase-export-metadata.json" (
  firebase emulators:start --config firebase.authenticated-enrollment.json --only firestore --project demo-efrps-accounts --import="%EFRPS_AUTH_ENROLLMENT_STATE%" --export-on-exit="%EFRPS_AUTH_ENROLLMENT_STATE%"
) else (
  echo STOP: Saved emulator export missing. Do not start blank.
)
```

All emulators ready ka wait, window open rakho.

## Next: CMD 3 — authenticated Patient/Hospital backend 18275

Known old 18275 window ho to usmein Ctrl+C, phir updated command. Doosri
18275 instance mat start karo. Agent ne external Auth key nahi parhi; ye
operator-run existing real-login backend hai, no provider sends.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
title EFRPS CMD 3 - Patient Hospital 18275
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_authenticated_hospital --real-auth --all-runs --auth-credentials "C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json"
```

Expected authenticated_hospital_ready port=18275 run_id=all. Keep open.
Initial Patient readiness test needs 8280 + 18275 + BLE worker, not the 18274
operator fixture or a send-capable 18273 enrollment listener. Do not use the old
daily guide's --real-delivery/Enroll/send-one/serve-auto commands for this test.

CMD 2 par port map karo:

```cmd
"%EFRPS_ADB%" -s R5CRC06R39Y reverse --no-rebind tcp:18275 tcp:18275
"%EFRPS_ADB%" -s R5CRC06R39Y reverse --list
```

Correct existing mapping ho to --no-rebind error ke baad list se confirm/reuse;
remove-all mat karo. Cable disconnect/reconnect ke baad mapping dobara chahiye.

## Next: CMD 4 — BLE worker, fake delivery

Only ONE session worker for this Patient: identified old manual/recorded/USB
worker window ho to Ctrl+C. FCM/Gmail credentials ki zaroorat nahi. Board par
BLE_READY revision=3 ho, laptop Bluetooth ON. Serial Monitor open/USB power
connected rahe. Current private pairing code sirf hidden prompt mein enter karo.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
title EFRPS CMD 4 - BLE Patient FAKE
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.ble_patient_session_worker --fake-delivery --patient-uid "z85trbZrttQTJX1PVNjvM556r2m1" --address "14:63:93:93:D2:5E" --calibration "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json" --mount-evidence "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-ble-20261116-173307-5d50569b.ble.json"
```

Expected ble_patient_session_worker_listening delivery=fake ... source=ble_sensor
not_patient_ready. Listening is NOT monitoring readiness. No RST/cable change
while running; reset needs worker restart with fresh private code/new session.

## Phone: prepare and arm

1. Demo menu -> Patient monitoring. Sign in with efrps.pk+patient@gmail.com and
   your saved password. My caretaker link must be linked/accepted. Do not seed
   a replacement link or create a new account to bypass a failure.
2. Location ON, location permission allow. Keep box upright/steady in its checked
   orientation, by plastic edges on a safe support; no person fall/worn test.
3. Prepare monitoring session once. If an old Recorded SisFall run appears, use
   Prepare next demo session when eligible; do not mistake the old run for BLE.
   Recovery APK also exposes this action when a saved ready preparation's worker
   is inactive: Previous session worker inactive -> Prepare next demo session.
   Backend still refuses unfinished/foreign sessions; no automatic renewal.
   Expired/failed acquisition recovery needs explicit prepare, never auto-resume.
4. Wait until BLE sensor and Worker delivery: fake appear. First claim warms the
   real laptop model and discovers/connects BLE, so it may take several seconds.
   Start monitoring only when available. Waiting/pending is not readiness.
5. Start monitoring -> wait for current location/Monitoring ready. Lock phone for
   10–15 s while keeping box still, then unlock and refresh. Share status if it
   fails; do not repeatedly prepare/press RST. Do not run a synthetic fall trigger.

## CMD 2: exact current run, read-only

```cmd
set "EFRPS_PYTHON=C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
set "EFRPS_PATIENT_UID=z85trbZrttQTJX1PVNjvM556r2m1"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"%EFRPS_PYTHON%" -m ai.verification.inspect_patient_session --patient-uid "%EFRPS_PATIENT_UID%"
call scripts\set_current_patient_run.cmd
```

Expect eventSource=ble_sensor, delivery=fake, workerFresh=True,
sessionState=streaming, monitoringStatus=ready after phone arm,
incidentPublished=False until a genuine model event. Printed incident ID then
is a reservation, NOT a detected fall or notification. Inspector creates nothing
and confirms approved link/exact binding/sensor run/version observations.

Natural table motion is not guaranteed to trigger this model. Do not claim a
detected fall just because monitoring is ready. If a real model event releases,
same selector labels sessionState=released and incidentPublished=True. Only THEN:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --inspect-monitoring --run "%EFRPS_SHARED_RUN%"
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --inspect-auto --run "%EFRPS_SHARED_RUN%"
```

Any push/email result must say delivery=fake; actual notifications/mail are not
part of this rehearsal. Hospital data becomes available only after publication
and current incident location. Saved caretaker registration/family contact remain
prerequisites for the shared publication; failure is not permission to real-enroll
or send. First milestone is stable physical BLE/phone readiness; incident/model
behavior is separately reported, never inferred from the prior recorded test.

To stop the bench check: phone Stop monitoring, then Ctrl+C ONLY in CMD 4.
Partial/failed session is preserved; fresh explicit prepare required next time.
Leave emulator/backends running or later stop known emulator gracefully for export.

## Prepared evidence and current limitations

APK build passed (42.9 s), named copy/hash and aapt package metadata checked.
This was the first BLE APK. User reported installing it and starting the saved
emulator/authenticated backend/fake BLE worker, but old recorded session blocked
renewal. Agent read-only emulator inspection confirmed stale 12 November job/
saved dispatch. Recovery APK now fixes the explicit next-session UI: TWO focused
widget tests passed, affected analyze clean (25.5 s), recovery build passed
(11.1 s) and metadata/hash checked. Prior named APK preserved. Keep existing
CMD 1/3/4; no backend/worker restart or state reset needed for the UI fix.
New read-only run selector fix has ONE focused fake-storage test passed (0.007 s):
BLE/USB pending reservations/released incidents, wrong authority/state/live mode,
changed sensor version and exact safe run-only output. No network/emulator writes.
Previous scoped policy/model test reused; no unchanged suites/analyze repeated.
Recovery install and explicit next-session behavior are user-reported completed;
the new physical BLE acquisition then failed with code 6 as recorded above.
After that correction, the user-run snapshot above shows fresh streaming BLE
and monitoring ready. A physical model event/publication, sustained operation
and worn-device reliability remain PENDING. Mocked watchdog/model results are
distinct from this manual readiness boundary.


## FR-03 wearable activity and risk history, 2026-11-20

During armed BLE monitoring the worker sends the verified body-frame stream to
the existing SisFall and HAR70+ TFLite models. Five HAR70+ window votes and two
consistent smoothed outputs confirm an activity. Daily UTC totals credit the
interval between consecutive confirmed observations. Warm-up, response pauses
and disconnected time do not accrue activity. The worker saves owner and
original-link totals atomically. An interrupted session retains committed totals.

The Patient and linked Caretaker dashboard cards refresh every 15 seconds while
active and show the last recorded activity with its timestamp. Their seven-day
history reconstructs a daily risk estimate using the available confirmed sensor
falls, BLE dismissals and measured mobility. The incident lookup examines at
most 20 recent completed records. Caretaker estimates cover the active original
link. A valid mobility day requires four waking hours, and comparison requires
three valid prior days in the preceding week. Persistent shuffling scoring
still needs the UCI phone-frame Y/Z calibration. HAR70+ can label a shuffling
activity independently. Estimates are demo scores in points.

Fifteen focused Python tests passed with fake identities/storage, including
the real TFLite / simulated BLE emergency flow, repeated activity ingestion,
cross-day mobility scores, patient/link isolation and unlink. Two Flutter
widget checks passed, including timer refresh and the fall response prompt.
A separate offline run rechecked the bench mount evidence and processed a
previously saved 4,010-frame body-preview capture with both trained models.
It credited 10.24 seconds with the HAR70+ label WALKING_DOWNSTAIRS. The actual
activity during that recording is unknown.

### FR-03 phone bench check, 2026-11-20

The presentation debug APK built from `5592c64` and was saved locally as
`app-presentation-fr03-debug.apk` (SHA-256
`cc70d082851eb661094052447fea7dbab85723c3789ed23509b99db426815eab`).
The operator reported installing it and confirmed the authenticated backend,
saved BLE pairing, and fake-delivery worker startup. The phone showed an active
Caretaker link and the operator reported starting Patient monitoring. The
wearable stayed stationary on the table with charger power, as reported by the
operator.

The Patient and linked Caretaker screenshots match. Both show the last wearable
update at `2026-11-20T13:41:46Z`, 170 seconds of `WALKING_DOWNSTAIRS` on November
20, and the same seven-day risk history. The current demo score is 80/100 with
three confirmed sensor falls, zero dismissed alerts in the past 24 hours, and
zero valid mobility baseline days. This confirms that the activity record and
risk history reached both dashboards. The operator's stationary condition
conflicts with the movement label, so HAR70+ classification failed this bench
case. The 170 seconds are classified recording time. No timed worn activities
were performed in this run.

### Stationary BLE replay, 2026-11-20

A fresh charger-powered bench capture completed with 4,011 samples over
20.045 seconds at 200.05 Hz. It had zero abnormal intervals and zero near-range
samples. Offline replay through the bench-gated raw BLE decoder reproduced the
saved preview values within 1e-12. The mounted acceleration mean was
`[-0.4497, -0.0170, -0.8494]` g. The largest per-axis standard deviation was
0.0018 g and the largest corrected gyroscope standard deviation was 0.00091
rad/s. The captured box was steady and gravity lay mainly along body negative Z.
The approved upright reference has gravity mainly along body negative Y.

The frozen live preprocessing and HAR70+ model returned `WALKING_DOWNSTAIRS`
for all 14 windows, with top softmax scores from 0.96185 to 0.96215. The live
activity smoother would record 10.237 seconds under that label. In an offline
diagnostic, rotating the same frames to place gravity on body negative Y changed
all 14 windows to `STANDING`. Separately, the three stationary upright intervals
from the older physical mount evidence each yielded one `SITTING` window. This
shows that orientation changes the prediction for stationary signals. The
offline rotation is a diagnostic, and the two posture labels here come from
bench data.

### Physical upright bench check, 2026-11-20

The operator supported the charger-powered box upright with its USB port up.
The 20-second BLE preview completed with 4,007 samples at 200.05 Hz, zero
abnormal intervals, and zero near-range samples. Offline replay through the
bench-gated raw BLE decoder matched the saved preview values within 1e-12.
The mounted acceleration mean was `[0.0445, -1.0487, 0.0359]` g, with gravity
mainly along body negative Y as in the approved upright reference.

The frozen HAR70+ model labeled all 14 windows `SITTING` with top softmax
scores of about 0.897 to 0.900. The earlier orientation yielded
`WALKING_DOWNSTAIRS` for all 14 windows. The upright capture passes the bench
check for avoiding a locomotion label while the box is steady. `SITTING` here
is an offline model output for a box on the bench. The capture preview did
not write activity history or send alerts.

Timed sitting, standing, and normal walking with secure portable power are
still needed to verify activity recognition at the lower-back mount in use.

### Portable-power activity rehearsal, 2026-11-21

The operator reported completing the sitting, standing, and walking sequence
during the portable USB power rehearsal. The supplied session inspector output
showed BLE run `c22e9937…` streaming with a fresh worker, monitoring ready,
fake delivery, and `incidentPublished=False`. A later read-only emulator check
found that the run had been cancelled and still had no published incident.

The November 21 UTC Patient and linked Caretaker activity documents matched.
Both showed 186.9 seconds of `SITTING` as the only saved label, last observed at
`08:45:06.958495` UTC. These are daily totals across sessions. The storage
format retains the latest label and daily durations, so the three individual
phases cannot be reconstructed from this record. The rehearsal confirms the
transport and both history writes. Recognition of standing and walking remains
unverified. The next check is one continuous BLE capture with recorded phase
times, followed by HAR70+ replay against those times.

### Phase-by-phase HAR70+ replay, 2026-11-21

The first 120-second preview stopped during a BLE status read after 15,788
samples (78.933 seconds). The saved prefix had continuous sequence numbers
and zero abnormal intervals. The raw file had no clean STOP, so it was used
only for the timing check. The retry produced a complete 70.079-second
preview with 14,017 samples at 200.003 Hz, zero abnormal intervals, zero
near-range samples, and a matching STOP count.

Offline replay decoded the retry's raw samples with the reviewed BLE mount
and saved bias. It used the live HAR70+ preprocessing, TFLite model, and
activity smoother. The scoring intervals follow the operator's 22- and
44-second cues and leave a margin around transitions. No adjusted phase
times were supplied.

- Sitting, 12–19 seconds: 5 of 5 windows predicted `SITTING`.
- Standing, 34–41 seconds: 6 of 6 windows predicted `SITTING`.
- Walking, 56–67.08 seconds: 9 of 9 windows predicted `SITTING`.

Raw and smoothed labels agree in all three scored intervals. Walking had
0.0904 g RMS accelerometer variation versus 0.0033 g while sitting, so the
capture contains a clear difference in motion. It passes transport quality
and the sitting check, and fails the standing and walking label checks for
the supplied sequence.

The runtime scaling means and standard deviations matched the exported
training scaler. The same TFLite model correctly labeled 1,194/1,383 sitting,
635/823 standing, and 2,549/2,653 walking windows from the project's held-out
HAR70+ tensors. The raw captures remain local. The next diagnostic is to
compare the live accelerometer axes and signal distributions with those
labeled reference windows using the saved capture.

### HAR70+ input comparison, 2026-11-21

Reused the clean 70-second powerbank capture and the same scored windows.
Compared the inputs after live axis mapping and resampling, before z-score
normalization, against the project's held-out HAR70+ tensors converted back
to g with the saved scaler. The reference set contains 1,383 sitting, 823
standing, and 2,653 walking windows from three held-out subjects.

- Standing median `[X, Y, Z]` was `[-1.029, +0.157, +0.073]` g on
  the wearable and `[-0.956, -0.101, -0.344]` g in the reference. The sitting
  and standing mean vectors were 15.9° apart in the capture and 38.7–57.9°
  apart when calculated separately for each held-out subject. A fixed
  27.8° rotation aligning the wearable standing vector restored `STANDING`
  in 6/6 windows and changed the 5 seated windows to `STANDING` as well.
- Walking median `[X, Y, Z]` was `[-1.022, +0.180, +0.032]` g on the
  wearable and `[-0.934, -0.107, -0.397]` g in the reference. Median centered
  walking RMS was 0.0859 g before and after resampling at the reported
  precision. The held-out walking median was 0.2476 g and its 10th percentile
  was 0.1405 g.
- In offline counterfactuals, replacing only the walking mean vector or only
  its per-axis motion amplitude with pooled reference medians recovered
  1/9 `WALKING` windows each. Replacing both recovered 9/9 with pooled walking
  medians and 3–7/9 using individual subject medians. These probes use known
  phase labels to select reference values. They demonstrate model sensitivity
  to input orientation and motion amplitude on this capture.

The evidence identifies differences in the wearable inputs that affect
classification. The causes of those differences, including the attachment
angle, posture, and gait, remain unresolved by this single recording. All
probes ran offline. The next check can use this capture and the existing
held-out windows to evaluate rotation-invariant movement features and an
uncertain-activity outcome before considering a runtime change.
