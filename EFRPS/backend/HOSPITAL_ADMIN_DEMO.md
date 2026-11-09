# Hospital / Admin workflow demo

## Authenticated presentation access — 2026-11-09

The current presentation APK's Hospital/Admin entry now requires an existing
Hospital/Admin Firebase login and the bearer-only **18275** backend. Server
UID bindings select the hospital; only Admin can approve/activate registrations.
Roles/bindings and incidents are local emulator fixtures. The old 18274
operator/patient endpoint is preserved and remains unauthenticated, so the
historical actor-selection instructions below are not authentication evidence.
The [authenticated access runbook](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md)
records eleven Python fake checks, nine scoped Flutter checks, build evidence,
remaining trust limits and the pending real-login phone procedure. Hardware
remains paused; no production roles/IAM/billing or saved emulator data changed.

## Current location and automatic-routing policy — 2026-11-08

This policy supersedes the historical manual-assignment instructions below.
Use the current [presentation APK](PRESENTATION_ANDROID_DEMO.md) and a fresh
monitoring run. Admin manages hospital registration, approval and availability;
incident assignment is automatic. The assignment buttons were removed from
both demo UIs, and the HTTP/workflow and legacy in-memory override refuse
manual assignment, including after all hospital offers expire.

Before monitoring becomes ready, Android must have Location enabled, app
location permission and a usable location fix. A settings toggle alone is
insufficient. Android preflight rejects fixes older than 30 seconds. The
service periodically checks location health while waiting for a fall and
reports it to the backend. Patient and the ongoing Android notification show
that hospital notification is paused if location becomes unavailable. A
missing health update is treated as unavailable after 30 seconds.

A location loss after readiness does not block release of the demo fall or
the shared caretaker/family dispatch. On release the service requests a new
fix while the phone is locked, rejecting fixes that predate its observation
of that incident. An unavailable result leaves the same incident unassigned
with `dispatchStatus=waiting_for_location`. The service retries capture during
its bounded session. The 45-second missing-result deadline now reports a
missing location without preventing a later valid result in that session.
The three-minute demo session limit remains; expired runs reject new location
submissions. Prepare a fresh run after expiry. This is a single synthetic-fall
rehearsal, not continuous production sensor monitoring.

When a valid incident location arrives, the backend automatically selects
the closest approved, active hospital. Existing 60-second handoff and
same-incident access checks remain. The assigned hospital receives patient
coordinates, reported accuracy and the backend receipt time, and can open
that pin in Maps. An unassigned hospital cannot read those details. These
are incident-location snapshots, not continuous live tracking. The Maps
button uses a standard [Maps URL](https://developers.google.com/maps/documentation/urls/get-started)
without a Maps API key or billing configuration.

If all eligible hospitals fail to accept, the dashboard states that no
hospital has accepted and response is unconfirmed. It does not infer that an
employee is absent, reassign an exhausted hospital manually, or claim that an
ambulance has been dispatched. Older synthetic non-monitoring commands now
use an explicitly injected fictional location to exercise automatic routing.

### Hospital response updates — 2026-11-08

The shared and standalone Hospital emulator backend now accepts
`unable_to_respond` and `ambulance_dispatched` responses from the currently
assigned fictional hospital only. Admin and Patient cannot record them. The
screen reuses the existing **Unable to Respond** and **Ambulance Dispatched**
labels, and the backend keeps hospital ID, status and UTC timestamp in
`responseHistory`. Existing saved acknowledgement/preparation timestamps are
preserved when an older run first records a new response.

**Unable to Respond** is allowed before acknowledgement, or after
acknowledgement/preparation. It atomically records the response, excludes that
hospital from further offers, clears the current offer's acknowledgement and
preparation, and offers the same incident/location to the next eligible
hospital with a fresh 60-second window. Past responses remain in history.
The declining hospital receives a receipt without the next offer's patient
coordinates, then loses incident access. Repeated old-hospital requests cannot
modify the new offer. If no candidate remains, the state is
`no_hospital_accepted`; manual assignment remains refused. Explicit inability
is recorded separately from a hospital that timed out with no response.

**Record Ambulance Dispatched** requires acknowledgement; Preparing Response
is optional. The backend saves `dispatchedAt` once. Repeated dispatch requests
preserve the timestamp/history, and the incident cannot subsequently be
declined or handed off by the timeout worker. A new Preparing Response after
dispatch is refused. Dispatch and inability racing against each other use
the existing version checks so only one outcome commits.

Admin, Patient and the assigned hospital can read the recorded response
history and dispatch timestamp. The UI labels dispatch as hospital-reported
and does not claim vehicle arrival. This does not send an instruction to an
ambulance system, and it does not add hospital-status updates to the separate
authenticated caretaker incident reader. Shared push/email remain the
original emergency messages and are not resent for these hospital updates.

Fifteen focused Python checks passed with in-memory storage, loopback HTTP
and fake providers; one pre-existing timed Firestore check was skipped.
Coverage includes response authorization, immediate handoff after acceptance,
access loss, candidate exhaustion, dispatch idempotency and restart readback,
older-schema timestamp preservation, competing outcomes and stable shared IDs
without duplicate fake sends. Ten Flutter/presentation checks passed with
mocked HTTP/Android channels, including the response journey, history,
Patient visibility, dispatch controls and reopening. The scrolling helper in
the new widget journey was corrected and only that failed case was rerun.
Scoped analysis passed. These were automated checks at the implementation
checkpoint; the subsequent user-reported phone result is recorded below.
The updated APK build is tracked in the
[presentation document](PRESENTATION_ANDROID_DEMO.md#hospital-response-update--2026-11-08).

To repeat the manual check, use the updated presentation APK and restart only
Hospital backend 18274 with a fresh `--prepare-location` run and the existing
approved/active directory. Patient captures location in the foreground;
there is no monitoring-session timer or real delivery in this standalone
test. At the first assigned hospital, acknowledge, optionally save Preparing
Response, then choose **Unable to Respond**. Check the same ID at the next
assigned hospital and access denial at the previous one. Acknowledge at the
new hospital and record **Ambulance Dispatched**. Verify the timestamp/history
in Patient and after reopening the app/backend with the same run. The saved
emulator and caretaker server stay running. Hardware remains paused.

### Hospital response phone and restart result — 2026-11-09

The user supplied these preparation identifiers for the standalone
foreground-location run:

```text
run_id=e6c869a8dd294b0cb8f380fb26f9744f
incident_id=9aa0a49ad5f6e70eb737f6584e9c9fb79cc3c2a5500b9bad4ad7b57701722e52
```

They reported that the expected response journey passed: the first hospital
acknowledged/prepared then recorded **Unable to Respond**, the incident went
to the next eligible hospital, and that hospital acknowledged and recorded
**Ambulance Dispatched**. The journey included previous-hospital access
denial, retained response history and Patient visibility of the reported
dispatch. The user subsequently confirmed that reopening the app and
restarting Hospital backend 18274 with the same run preserved the incident
ID, assigned hospital, dispatch timestamp and complete history.

This is user-reported physical-device evidence with local emulator storage.
No screenshot, final inspect output, actual timestamp value or measured
handoff latency was supplied. App/backend restart was tested; emulator
restart and export/import persistence were not part of this rehearsal.
The standalone backend sent no real caretaker push or family email, and the
recorded dispatch does not establish actual ambulance operation or arrival.

This documentation-only checkpoint reuses the previous 15 focused Python
checks, 10 mocked Flutter/presentation checks, clean analysis and debug APK
build. No tests/build were repeated. Hardware remains paused.

Next planned boundary: expose the matched hospital assignment and latest
hospital-reported response/timestamp in the authenticated caretaker incident
view. Reuse the existing account, active-link and incident-access checks;
notification identifiers alone must not grant access. Begin with focused
fake access/read tests, then prepare the APK for a separate phone check.

### Focused verification and phone rehearsal

Twenty Python checks passed with in-memory storage, loopback HTTP and fake
senders; one pre-existing timed live-emulator check was skipped. Coverage
includes readiness refusal without a fix, health loss without suppressing
the incident, unavailable/timeout recovery on the same ID, manual-override
refusal, closest-hospital handoff, access to coordinates only for the patient
and assigned hospital, session expiry, and fake push/email delivery before
location recovery without duplicate sends afterward.

Eleven Flutter checks passed with mocked HTTP and Android channels. They
verify the unavailable-location warning, removal of assignment controls while
Admin can still approve registrations, coordinates and Maps channel arguments,
and retained presentation navigation. Scoped analysis passed. The updated
APK build and new physical-device results are tracked in the presentation
document. No real delivery, credential access, emulator reset or phone UI
operation was performed by the agent for this change.

To repeat the manual rehearsal:

1. Keep saved Firestore 8280 and caretaker backend 18273 running. Replace only
   the old Hospital backend 18274 with the updated server and a fresh run;
   the readiness HTTP contract now includes the preflight location result.
   Install the updated presentation APK and recheck caretaker registration.
2. With Location OFF, **Start monitoring** must not reach **Monitoring ready**.
   Enable Location and permission, start again and wait for readiness.
3. Turn Location OFF after readiness. Verify the Patient warning, lock the
   phone, then release the synthetic fall. Inspect the same run: hospital
   unassigned, routing waiting for location. In an explicitly opted-in live
   shared run, separately verify caretaker notification and family inbox
   receipt; provider acceptance alone is insufficient.
4. Restore Location and lock the phone again, within the three-minute demo
   session. Verify that the same incident automatically reaches an eligible
   hospital. Acknowledge within its 60-second offer, then open its patient
   Maps pin. There must be no Admin assignment button or repeated push/email.

### Location recovery phone result — 2026-11-08

The user reported that Location OFF before startup displayed the expected
warning and did not reach **Monitoring ready**. With Location enabled, the
same prepared monitoring run reached readiness. For the subsequent fall
rehearsal, the user reported that Location OFF left the hospital unassigned;
after Location ON, the same incident was automatically assigned. They also
confirmed that hospital acknowledgement was saved, the Maps pin was correct,
and no manual assignment button was present.

This is user-reported physical-device evidence using the local Hospital
emulator backend and updated presentation APK. No screenshot, final inspect
output, incident ID or acknowledgement timestamp was supplied for this run.
It is separate from the earlier automated/fake-provider verification. This
standalone `hospital_emulator_demo` run did not send caretaker push or family
email. The subsequent shared-run result is recorded below.

This checkpoint updates documentation only. The previous 20 Python checks,
11 mocked Flutter checks, clean analysis and debug APK build are reused;
no suites or build were repeated. The three-minute demo session limit,
synthetic fall release and fictional Patient/Hospital/Admin actors remain.
Hardware is paused. The user requested a local checkpoint with GitHub push
deferred.

### Shared recovery delivery result — 2026-11-08

In a later shared monitoring run with the same updated presentation APK, the
user reported actual caretaker notification and family-email receipt while
Location was OFF and no hospital was assigned. With Location ON, the same
incident was automatically assigned and acknowledged, and all three incident
IDs matched. This is user-reported device/inbox evidence, separate from the
standalone Maps rehearsal and earlier fake-provider checks. Final inspect
output and acknowledgement timestamps were not supplied. See the
[shared live record](SHARED_EMERGENCY_DEMO.md#shared-location-recovery-live-result--2026-11-08)
for the preparation IDs and remaining evidence limits.

This documentation-only checkpoint reuses the previous tests and APK build.
The later hospital response update above connects **Unable to Respond** and
**Ambulance Dispatched** to durable shared-emulator state. Its own phone
verification remains separate from this earlier location-recovery result.
Hardware remains paused.

## Historical demo milestones

The debug entry point `frontend/lib/main_hospital_admin_demo.dart` presents
hospital registration, Admin review and hospital response in one session.
It reuses the existing fictional actors and in-memory services. The new demo
incident starts unassigned. An administrator reviews a request, approves it,
then explicitly assigns the incident to that hospital. The assigned hospital
can open it, acknowledge it and record a response update.

Pending or rejected requests cannot receive the incident. A repeat assignment
to the same request preserves acknowledgement and response history. Assignment
to another request is refused once the incident has a hospital. The other
fictional hospital cannot read or respond to this assignment. The response UI
keeps acknowledgement, response history and notification delivery separate.

The focused Flutter run passed 18 checks across the new flow and the affected
registration and hospital preview tests. The new widget test drives the
standalone menu through approval, assignment, acknowledgement and update.
The service test covers the admin and approval gates, repeat assignment and
access from another fictional hospital. This is automated in-memory evidence.
Scoped Dart analysis passed.

## Manual rehearsal

The dedicated build command from `EFRPS/frontend` is
`flutter build apk --debug --no-pub -t lib/main_hospital_admin_demo.dart`.
The named APK is `frontend/build/app/outputs/flutter-apk/app-hospital-admin-demo-debug.apk`.
The local build passed. Offline inspection verified the debug flag, launcher,
application ID `com.example.efrps_mobile`, minimum SDK 24 and target SDK 36.
SHA-256 is `4d2a36bc44d14b8d1e2f157a003988b1f93a298702a7f8175294266420db3099`.
It uses the same Android package as the caretaker demos. Installing it with
`adb install -r` switches the installed build and keeps app data. The
separately named caretaker APK can be installed again to switch back.

1. Open **Hospital / Admin demo** and tap **Register a hospital**. Enter
   fictional details such as **City Demo Hospital**, **office@example.invalid**,
   **0211234567** and **Demo address, Karachi**. Submit and return to the menu.
2. Tap **Open Admin review**, open the pending request, tap **Approve request**,
   then **Assign demo incident**. Check **Assigned incident: DEMO-HOSP-201**.
   Use **Hospital requests**, then **Back to demo menu**.
3. Tap **Open Hospital dashboard**. The default Riverside hospital should show
   only its original sample assignments. In **Demo hospital**, select
   **City Demo Hospital** and open **DEMO-HOSP-201**.
4. Tap **Acknowledge incident**, then **Record response update**. Select
   **Preparing Response** and save. Check the acknowledgement and the
   response history. Notification delivery should still read
   **Delivery not recorded**.

## Manual result — 2026-11-06

The user reported installing the APK on their Android phone and completing
the full Hospital/Admin flow. They confirmed acknowledging
`DEMO-HOSP-201` and saving **Preparing Response**. This is user-reported
physical-device evidence for the local demo. The prior 18 automated checks,
scoped analysis and APK verification cover the same build.

State in that original preview lasts for one app process. The separate
emulator build below exercises assignment and response with durable storage.

## Processor-to-hospital emulator demo

The separate debug entry point `lib/main_hospital_emulator_demo.dart` shows
one synthetic fall completed by the real fall response processor. A local
server on loopback port 18274 pins one prepared run. The Admin actor assigns
the incident to one of two fictional hospitals. Only the assigned hospital
actor can read the hospital view, acknowledge it, or save **Preparing
Response**. Admin can review the assignment and response. Assignment and the
two response steps are idempotent. Firestore version checks prevent a second
assignment from overwriting the winner.

Each run creates new synthetic records in `demo-efrps-accounts`, including
a single `hospitalDemoRuns/{runId}` document. Reopening the app or restarting
the demo backend with the same run reloads its saved state from emulator 8280.
The actors are chosen through the demo UI. This demonstrates server-side
assignment checks using fictional actors; Firebase Auth for real users,
hospital registration persistence, production rules and notification
delivery are outside this flow.

Focused verification covered three new Python checks, including a real
loopback HTTP restart against in-memory storage and a competing assignment.
The five family-email checks also passed after sharing the completed-fall
reader and synthetic fixture helper. A separate temporary Firestore emulator
verified real processor publication, denial for the other hospital, and
readback of the saved response through a fresh storage and workflow instance.
That check used its own port and synthetic data. The Android screen flow was
tested with a fake HTTP transport and passed scoped Dart analysis. The debug
APK built successfully. Offline inspection verified the EFRPS package and
launcher. The named APK in step 3 has SHA-256
`b6c19e1eb5bfc102605942d90e9859122344212d620381192d3b8c660077b2b3`.
The separate Android result is recorded below.

### Windows manual check

1. Keep Firestore emulator 8280 running. If it is stopped, use the
   [saved-state startup procedure](AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md#2-start-or-reuse-the-separate-emulator--cmd-1).
   In a new CMD, prepare a synthetic incident and retain the printed
   `run_id` and `incident_id`.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --prepare
```

2. In that window, start the demo backend for that run.

```cmd
set "EFRPS_HOSPITAL_RUN="
set /p "EFRPS_HOSPITAL_RUN=Paste the new hospital run_id: "
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --serve --run "%EFRPS_HOSPITAL_RUN%"
```

3. After `hospital_demo_ready` appears, connect the phone. In a second CMD
   use the current device serial. The example uses the previously seen USB
   device. This APK shares the EFRPS package and switches the installed build.

```cmd
"C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe" -s R5CRC06R39Y reverse tcp:18274 tcp:18274
"C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe" -s R5CRC06R39Y install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-hospital-emulator-demo-debug.apk"
```

4. Open **Hospital / Admin emulator demo**. Match the printed incident ID.
   As **Admin**, tap **Assign to City Demo Hospital**. Select **Riverside Care
   Hospital** and confirm it shows **Access denied for this demo hospital**.
   Select **City Demo Hospital**, acknowledge the incident and tap **Save
   Preparing Response**. Note both timestamps.
5. Fully close and reopen the app. To test backend restart as well, stop
   only the 18274 process with Ctrl+C and rerun the same `--serve --run`
   command. Keep emulator 8280 running. Select **City Demo Hospital** and
   confirm both timestamps and the incident ID still match.

### Android and emulator result — 2026-11-06

The user supplied local emulator preparation and backend readiness output.
They reported installing the emulator-connected APK and seeing the prepared
incident in the Admin view as unassigned. After assignment, Riverside showed
access denied and City showed the saved acknowledgement and **Preparing
Response** timestamps. The user restarted the Android app and the demo
backend with Firestore still running and reported that the incident ID and
both timestamps matched afterward.

This is user-reported physical-device evidence for the emulator workflow
with fictional roles. It verifies persistence across app and backend
restarts with Firestore running. The prior automated checks, isolated
Firestore check, and APK build cover the same code and build.

The [shared emergency dry run](SHARED_EMERGENCY_DEMO.md) now matches one
processor incident across caretaker push, family email and hospital
assignment with fake senders. The live shared rehearsal remains separate.

## Automatic hospital handoff in the emulator

Prepare a separate run with `--prepare-auto` in place of `--prepare` in the
Windows procedure above. This run uses a fictional patient location and two
fictional approved, active registrations. The server ranks their coordinates
by straight-line distance and offers the processor's incident to City Demo
Hospital when serving starts. Existing manual runs can still use `--prepare`.

1. Build the updated debug app from `EFRPS/frontend` with
   `flutter build apk --debug --no-pub -t lib/main_hospital_emulator_demo.dart`.
   Install `build/app/outputs/flutter-apk/app-debug.apk` using the reverse
   mapping in the Windows procedure above.
2. Serve the new run with `--serve --run RUN_ID` once the app is ready.
   Confirm City sees the prepared incident ID and its response deadline.
   Leave City unacknowledged and switch the dashboard to Riverside.
3. After the 60-second deadline, Riverside's open dashboard refreshes and
   shows the same incident ID. Acknowledge it there. Admin should show City
   as **No response** and Riverside as acknowledged. If both offers expire,
   Admin can assign manually.

The deadline and expired attempts are stored in Firestore. While the backend
is running it advances the assignment without dashboard traffic. If the
backend restarts after a deadline, it processes the expired offer when it
comes back. The open dashboard refreshes every three seconds. Only the
currently assigned hospital can read or acknowledge the incident.

Five focused Python checks passed. An isolated Firestore emulator run used
real elapsed time. City still held the incident before the deadline. With
no dashboard requests during the wait, Firestore then showed Riverside
assigned and City recorded as **No response**. Loopback HTTP verified the
same incident ID for both hospitals, refusal of City's late acknowledgement,
and Riverside's successful acknowledgement. The other Python checks used
in-memory storage and covered the deadline boundary, restart, exhaustion,
manual assignment and competing writes. The timed handoff was verified
in the emulator. Two focused Flutter widget checks passed with
mocked HTTP, including Riverside picking up the incident on refresh and
Admin showing City's **No response**. Scoped Flutter analysis passed.

This demo uses fictional actors and dashboard updates. Android location
permissions, real hospital registration, and background hospital push
delivery are separate from that synthetic-location rehearsal.

## Patient phone location and permission fallback

The debug APK adds a **Patient** role for a run prepared with
`--prepare-location`. This run starts with the processor's synthetic incident
waiting for a foreground Android location request. The Patient button opens
the Android permission prompt when needed and requests a current fix. It can
use either precise or approximate location. If no provider returns a fix
within 12 seconds, the run records location unavailable and enables manual
assignment, just as it does when permission is denied.

The fix and its reported accuracy are stored on the demo run in the local
Firestore emulator. The backend uses the coordinates to rank the same two
fictional hospitals and starts the existing 60-second dispatch. Dashboard
responses expose location status and exclude the coordinates. The demo
requires no Maps API, API key, real hospital accounts or hardware.

### Manual Android checks

The original location rehearsal below used fixed demo hospitals. For a
new run on the current backend, use the
[registered hospital directory rehearsal](#registered-hospital-directory).
The CMD startup and ADB reverse commands below apply to both builds.

Use the existing local Firestore emulator on port 8280. Prepare a fresh run
for each check and keep the printed `run_id` and `incident_id`.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --prepare-location
set "EFRPS_HOSPITAL_RUN="
set /p "EFRPS_HOSPITAL_RUN=Paste the new hospital run_id: "
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --serve --run "%EFRPS_HOSPITAL_RUN%"
```

Install the updated debug build with the same ADB reverse mapping on port
18274. Run the following in a second CMD with one Android phone connected.
If ADB lists multiple devices, add `-s SERIAL` before `reverse` and `install`.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "EFRPS_ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
"%EFRPS_ADB%" devices -l
"%EFRPS_ADB%" reverse tcp:18274 tcp:18274
"%EFRPS_ADB%" install -r "frontend\build\app\outputs\flutter-apk\app-hospital-location-demo-debug.apk"
```

1. Open the demo and choose **Patient → Use phone location for this demo**.
   Choose **While using the app**. Keep the app open and check **Device
   location received** and a hospital assignment for the original incident
   ID. An approximate location can change the distance ranking.
2. For the denial case, set the app's Location permission to **Don't allow**
   in Android Settings and serve a fresh run. Choose **Patient → Use phone
   location for this demo**. If Android prompts again, select **Don't
   allow**. Switch to **Admin**, confirm the permission-denied message and
   choose **Assign to City Demo Hospital**. City should see the same
   incident ID and be able to acknowledge it. Riverside should be denied.

This foreground test is separate from automatic capture while the phone is
locked. The test coordinates and captured phone location belong to synthetic
incident runs. Keep emulator data local and exclude it from shared evidence
and Git.

Two focused loopback HTTP tests passed against an isolated Firestore
emulator with injected coordinates and permission-denied input. They
verified ranking, the original incident ID, the denied run's manual
assignment after a backend restart, and access restricted to the assigned
hospital. Three Flutter widget tests passed with mocked platform and HTTP
responses, and scoped analysis passed.
The debug APK built successfully. Offline APK inspection found the expected
launcher and the two foreground location permissions. The named APK has
SHA-256 `e95145a66d240bfa5e7caafaed64dd1737afa4424aa05129a3a6a5add91acb8e`.

### Manual phone results

The user reported installing the debug APK on a physical Android phone and
running the two location checks against separate incidents in the local
Firestore emulator.

- **Allow:** The Patient view showed **Device location received**. The
  backend assigned a hospital and the displayed incident ID matched the
  prepared run.
- **Deny:** Admin manually assigned the fresh run to City Demo Hospital.
  The incident ID matched in City's view and the acknowledgement was saved.
  Riverside showed **Access denied**.

These are user-reported physical-device results. The patient explicitly
started the location request with the demo button in that build. The
registered-directory rehearsal below covers the timed handoff on the phone.

## Registered hospital directory

New runs prepared with `--prepare-location` use hospital records from
`hospitalDemoRegistrations` in the local Firestore emulator. Registration
saves the hospital name, contact details, address, latitude and longitude.
The Admin review starts each submission as pending. Approval activates the
registration, and Admin can later deactivate or reactivate it. The directory
persists across backend restarts and new incident runs. Fresh directories
start empty. The earlier manual and fixed-location demo runs remain
available for their original rehearsals.

Dispatch uses straight-line distance from the reported patient location.
Only approved and active registrations with valid coordinates qualify.
The backend stores the order for that incident and checks eligibility
again before each new offer. Manual assignment uses the same eligibility
rules. Approval, activation and hospital access use fictional roles in this
loopback debug demo. The coordinates are entered as numbers in the form.

### Manual rehearsal

1. Use the Firestore 8280 and Hospital backend 18274 commands in
   [Manual Android checks](#manual-android-checks). In the ADB install
   command, use `app-hospital-directory-demo-debug.apk` as the filename.
2. Open **Admin → Manage hospital registrations → Register a hospital**.
   Enter fictional details and the latitude and longitude. Repeat for a
   second hospital. Use different coordinates so the two straight-line
   distances from the patient differ.
3. Approve both and return to the dashboard. Optionally leave a third
   registration pending or deactivate it to check that it is skipped.
4. Open **Patient → Use phone location for this demo** and allow location.
   Check that the closest eligible registered hospital sees the incident.
   Leave it unacknowledged. After 60 seconds, the second eligible hospital
   should see the same incident ID. Admin shows the first attempt as
   **No response**.

The focused isolated Firestore check submitted coordinates over loopback
HTTP, restarted the backend, and read back the stored coordinates. It
verified that closer pending, rejected and inactive hospitals were skipped.
With an injected clock, the same incident passed to the next eligible
registration at the 60-second boundary. The old fixed-fixture timeout and
manual fallback check passed separately with in-memory storage.

Scoped Flutter analysis and 12 widget checks across the two affected demo
suites passed. The directory widget check used mocked HTTP and verified that
the form submitted both coordinates and that approval exposed the new
hospital in the incident dashboard. The debug APK built successfully.
The named APK has SHA-256
`cf9094de0be3b017c7700b794fcd22f9088e0bb93c1dc782a7ae2eca9e8f99bc`.

### Manual phone result — 2026-11-06

The user reported that the 60-second handoff passed on a physical Android
phone with the registered hospital directory and local Firestore emulator.
The first hospital showed **No response**. The second hospital showed the
same incident ID and saved its acknowledgement. This is user-reported
evidence for the foreground demo, separate from the automated emulator and
widget checks above.

### Automatic foreground location

In the new debug APK, the Patient view starts the location request when it
first sees an incident waiting for location. It also picks up a new run
while the view is open. Admin and hospital views never trigger the request.
The Patient view waits until the app is in the foreground. Polling does not
start another Android location request for the same incident in the current
app session. If submission fails and the incident is still pending after
reload, **Retry location submission** reuses the result already obtained.

Use the same Firestore and backend commands above with a fresh
`--prepare-location` run for each case. Install
`app-hospital-auto-location-demo-debug.apk` using the same ADB mapping.
Keep two approved, active demo hospitals in the directory.

1. **Allow.** Enable Android Location and open **Patient**. If Android asks
   for permission, select **While using the app**. Check **Device location
   received**, the closest eligible hospital's assignment, and the incident
   ID. The assigned hospital should see that incident in its dashboard.
2. **Deny.** Revoke the app's Location permission in Android Settings,
   serve a fresh run, and open **Patient**. Select **Don't allow** if
   prompted. In **Admin**, check that the incident is unassigned and
   permission is denied. Assign it to an active hospital and confirm that
   hospital can acknowledge the same incident.

This milestone covers the foreground debug flow. Location capture while
the phone is locked remains unverified.

Scoped Flutter analysis and five focused widget tests passed. Mocked
Android and HTTP responses verified that a new incident starts one request
on return to the foreground, that polling does not repeat the request, and
that denial exposes manual assignment. Two targeted HTTP tests against an
isolated Firestore emulator used injected location outcomes. They verified
nearest eligible assignment and handoff after an allowed result, and
manual assignment and acknowledgement of the same incident after denial.
The debug APK built successfully. Its SHA-256 is
`2ba8c7c7dd0b3b3332c4c2833ea6fa0783485a48fb7fc9431fa27c400f288925`.

### Automatic location phone results — 2026-11-06

The user reported that both foreground permission paths passed on a
physical Android phone with the local emulator. With location allowed, the
Patient view requested location automatically and a hospital was assigned.
With permission denied, Admin assigned the incident manually and the
assigned hospital acknowledged the same incident ID. These are
user-reported device results, separate from the automated checks above.

### Locked-screen monitoring demo

The debug APK adds a Patient **Start monitoring** action. Enable Android
Location and grant the app location permission while in use before starting.
Android runs a location foreground service for this single demo run, for at
most three minutes. The service reports readiness before the operator can
release the prepared synthetic fall. It attempts a location fix once the
fall is released and Android reports the device is locked. The existing
hospital dispatch handles a valid fix. If the phone reports location
unavailable, or the backend receives no usable result within 45 seconds
of release, the incident becomes available for Admin manual assignment.
The three-minute session and the 45-second fallback are demo settings.
No physical sensor is required.

Use the existing saved-state Firestore emulator on 8280 and the same ADB
reverse mapping for port 18274. Install
`app-hospital-monitoring-demo-debug.apk`. Keep approved active demo
hospitals in the directory. In the Hospital backend CMD, run:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --prepare-monitoring
set "EFRPS_HOSPITAL_RUN="
set /p "EFRPS_HOSPITAL_RUN=Paste the monitoring run_id: "
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --serve --run "%EFRPS_HOSPITAL_RUN%"
```

Open **Patient → Start monitoring** and wait for **Monitoring ready**.
Lock the phone. While it is locked, use a second CMD to release the fall.
Paste the same `run_id` when prompted.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_HOSPITAL_RUN="
set /p "EFRPS_HOSPITAL_RUN=Paste the monitoring run_id: "
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --trigger-monitoring --run "%EFRPS_HOSPITAL_RUN%"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.hospital_emulator_demo --inspect-monitoring --run "%EFRPS_HOSPITAL_RUN%"
```

1. **Location available.** Keep the phone locked and repeat the inspect
   command until it prints `monitoringLocationSource=locked_phone`,
   `locationStatus=captured`, and an assigned hospital. Then unlock it.
   In the assigned hospital view, check the same incident ID and
   acknowledge it before the 60-second hospital deadline.
2. **Location unavailable.** Serve a fresh monitoring run. Start monitoring
   with Location enabled and wait for readiness. Turn the phone's Location
   setting off, lock the phone, and release that run. Wait for
   `locationStatus=unavailable` and an unassigned incident. The source
   may be `locked_phone` if the service reports no fix or `timeout` if the
   backend reaches its 45-second deadline. Unlock, open **Admin**, assign
   the incident, and acknowledge the same ID from the assigned hospital.

The inspect command prints the source, outcome and assignment without
printing coordinates. The service stops after resolution, on a user stop,
or at the session limit. This demo uses an operator-triggered release of
a synthetic fall.

One focused HTTP test against an isolated Firestore emulator passed with
three injected outcomes: captured location, unavailable location, and no
phone result before the 45-second deadline. It verified the readiness gate,
the stable incident ID, assignment or manual fallback, and acknowledgement.
Six Flutter widget tests passed with mocked transport and Android calls.
Scoped analysis and the Android debug build passed. Offline inspection
confirmed the non-exported location foreground service in the APK.
The APK SHA-256 is
`decdac10ca5f90bac70fff3767934273f2dbca1d0f579adc74581d0f5d236134`.

### Locked-phone results — 2026-11-06

For Location ON, the user supplied inspect output showing a triggered
incident, `monitoringLocationSource=locked_phone`,
`locationStatus=captured`, and an assigned registered hospital. That
snapshot was taken before acknowledgement was recorded. The user later
reported completing both the Location ON and Location OFF rehearsals.
The OFF source and final acknowledgement state were not included in the
reported output. These results are separate from the automated emulator
and Flutter checks above.

The user subsequently completed the
[shared locked-phone rehearsal](SHARED_EMERGENCY_DEMO.md#shared-phone-result--2026-11-07)
and reported matching incident IDs in the hospital acknowledgement,
caretaker notification and family email.
