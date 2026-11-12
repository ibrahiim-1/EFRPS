# Controlled authenticated emergency phone demo

## Prepared checkpoint — 2026-11-05

Entry: `frontend/lib/main_authenticated_emergency_demo.dart`. Reuses the tested
real-login/proof-of-receipt enrollment shell with an explicit emergency mode.
Only that mode allows HTTP `127.0.0.1:18273`. The older enrollment target still
requires 18272 and selects no emergency reader/intake. Normal main/emulator and
old FCM-demo entrypoints are unchanged. Keep the same fixed Android installation
label `auth-enroll-R5CRC06R39Y-v1`; do not reset token ownership to switch demos.

Real Firebase Auth and the read-only live profile use the existing default
development app. Registration, role fixtures, incident records and relationships
remain local to Firestore emulator 8280, project `demo-efrps-accounts`. The new
backend independently verifies the real ID token (including selected UID,
revocation/user state), then checks the local fixture and exact relationship.
This is not production caretaker authorization, ingestion or registration.

## Behavior and limits

- Enrollment alone owns permission/token acquisition and exact-generation
  cleanup. Emergency intake never requests permission, fetches a token, enables
  auto-init, re-enrolls or restores a registration automatically.
- Foreground messages show a generic Open banner. Only the three opaque emergency
  IDs are accepted; enrollment proofs, malformed IDs, URLs and message title/body
  are excluded from incident content. Opens are deduplicated within the session.
- Background tap uses the existing Firebase adapter's `onMessageOpenedApp`;
  cold-start tap uses `getInitialMessage`. The pending IDs can wait for the
  real account/live profile, then go through fresh backend authorization.
  These SDK entrypoints follow [Firebase's interaction documentation](https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages).
  The existing notification+data message lets Android display a background
  notification; no custom background isolate navigates or changes clinical data.
- `POST /v1/emergency-incidents:read` exists only on the new listener. It accepts
  three IDs, derives owner from verified Auth, checks canonical dispatch identity,
  active profiles/exact original relationship, matching alert and validated fall,
  and returns a bounded whitelisted projection. There is no list, send, token,
  proof-fetch or fixture-write HTTP route. GET is still fixed 404/not_found.
- The controlled app opens an in-page incident view, not a normal dashboard.
  Clinical strings keep their original format. Equal millisecond/microsecond
  timestamps compare by parsed naive time, not string equality; no timezone is
  invented. Different outcomes/times/owners/relationships are denied.
- Open views recheck via HTTP every five seconds while foreground. Details hide
  while checking, on failure, backgrounding, sign-out or unverified account;
  resume rechecks before restoring. Late results cannot cross a session change.
  This is polling, not an instantaneous relationship-revocation subscription.
  Reads are observations, not atomic authorization lasting for the view's life.
- Registration recovery after active process death and token rotation remain
  separate work. A cold-start tap may authorize a record read without restoring
  the local registration. Do not force-stop an active enrollment in this first
  manual checklist; Android force-stop also blocks background messaging until
  the user reopens the app. The background tap result is recorded below.
  Terminated-state physical delivery remains unverified for this target.

## Verification evidence (separate layers)

Automated/mocked, across focused runs:

- **50 distinct Flutter checks passed**: 18 new emergency/config/HTTP/widget
  checks plus 32 affected existing Android enrollment-demo regressions. Includes
  foreground Open, tap dedupe, cold tap waiting for login, no implicit enrollment,
  malformed/enrollment-message exclusion, role/session/lifecycle gating, periodic
  denial, credential timeout/release, response bindings, precision equivalence
  and narrow 360x440 screen with 1.5 text scale.
- **63 distinct Python checks passed**: 15 read/HTTP authorization checks, eight
  synthetic phone-fixture/dispatch checks and 40 affected enrollment-launcher
  checks. The combined fixture uses the actual projector, fall-response processor,
  publication journal, read service, dispatch worker and FCM bridge with in-memory
  storage, fake credentials and scripted FCM. It is not a sensor/model run.
- Affected-file Flutter analysis: **No issues found**. No unchanged broad Flutter
  or model suite was repeated. Earlier bridge checks remain separate evidence.

Initial test issues were corrected: the startup mock needed its concrete port,
three widget fixtures needed to close polling before Flutter's timer invariant,
and synthetic allocation epochs needed the existing `epoch_` prefix. The real
processor integration exposed equivalent `…996` vs `…996000` resolution strings;
server/client comparisons now accept equal parsed times and reject differences.
Only affected/new cases were rerun after those corrections. Dart formatting
initially completed but its telemetry bookkeeping lacked file permission; the
later formatter invocation completed successfully.

Build-only: new Android-debug target built successfully with cached dependencies:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
flutter --no-version-check --suppress-analytics build apk --debug --no-pub -t lib/main_authenticated_emergency_demo.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true --dart-define=EFRPS_PUSH_ENVIRONMENT=efrps-development-35b58 --dart-define=EFRPS_AUTH_ENROLLMENT_HTTP_BASE=http://127.0.0.1:18273 --dart-define=EFRPS_AUTH_ENROLLMENT_INSTALLATION_ID=auth-enroll-R5CRC06R39Y-v1 --dart-define=EFRPS_AUTH_ENROLLMENT_POLICY=proposed_default
```

Saved without overwriting an existing named artifact:
`frontend/build/app/outputs/flutter-apk/app-authenticated-emergency-debug.apk`
(166,408,405 bytes), SHA-256:
`c3b6efaec9435c6b881cfb6d803b4940d499c2cc09ae2fda0b1ead1d67d3cd95`.
Offline aapt confirmed package `com.example.efrps_mobile`, debug flag, launcher,
minimum SDK 24 and target SDK 36. Older named enrollment APK hashes remain
`fbd13e9c...3356f` and `a8d6e58f...60b64`; neither was overwritten. APKs are ignored.

At the implementation checkpoint, manual/live evidence was pending. No agent credential read,
OAuth/FCM send, emulator query/write/start/reset, install, phone/browser operation,
production write, deployment, billing or IAM change occurred. Earlier successful
enrollment/cleanup/reopen results belong to the old enrollment-only target.

### Manual enrollment gate — 2026-11-05

User-provided resumption output after saved-state import showed the old
generation 1 still inactive with its matching confirmed challenge. The user
reported emulator/backend readiness, successful new APK installation and the
expected emergency banner. The later phone screenshot shows that banner,
Registered, generation 2, Active true, and Device enrolled for notifications.
The user's subsequent read-only inspector output reports confirmed challenge,
deliveryAccepted=True, registration_count=1 and matching generation 2 active=True.
Account/request identifiers and the screenshot file remain outside this commit.

Evidence is screenshot-supported app state plus user-provided live-emulator
command output, not an agent query. This supports proof-of-receipt enrollment
on the new emergency target; actual emergency dispatch, phone alert receipt,
incident Open, background delivery and generation 2 cleanup remain pending.
No cause/fix for the historical uncertain attempt is inferred from this result.

Docs-only update: existing automated/mocked tests, analysis and built APK evidence
are reused without reruns or rebuild. No credential/OAuth/FCM/emulator/device
operation was performed by the agent. Keep the active session and services
running. Next is the user's explicit --prepare command for a new unique local
synthetic processor fixture, followed only after inspecting that output by one
explicit --send-one command and phone/incident-ID correlation. No emergency
send or fixture preparation is evidence from this enrollment checkpoint.

## Manual Windows CMD checklist

Perform one gate at a time. Keep existing services and saved state. Leave
Firestore 8280 running in its existing CMD 1. Preserve 18270/18271/18272 and
old exports. If a required service is absent, use the earlier saved-state-aware
runbook; never start a fresh blank emulator over retained data.

### 1. New emergency backend — new CMD

Check 18273 is free; stop for an unknown listener. Replace the UID/credential
placeholders with the existing authorized selections outside the whole checkout.

```cmd
netstat -ano -p tcp | findstr LISTENING | findstr /C:":18273 "
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
set "EFRPS_CARETAKER_UID=REPLACE_WITH_REAL_UID"
set "EFRPS_AUTH_CREDENTIALS=C:\outside\existing-auth-reader.json"
set "EFRPS_FCM_CREDENTIALS=C:\outside\existing-fcm-sender.json"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_authenticated_emergency_demo --real-auth --real-delivery --auth-credentials "%EFRPS_AUTH_CREDENTIALS%" --fcm-credentials "%EFRPS_FCM_CREDENTIALS%" --caretaker-uid "%EFRPS_CARETAKER_UID%" --policy proposed_default
```

Expected `authenticated_enrollment_ready port=18273 auth_access=not_yet_verified`.
Startup reads those two files; it does not verify an ID token or send FCM.
Keep this CMD open. Existing valid local caretaker fixture is required; no profile
is created/promoted by the server. New endpoints do not exist on old 18272.

### 2. Connect/install/launch manually — separate CMD

Proceed only after the old enrollment's same generation was inspected inactive
(the user's prior checkpoint did so). Do not uninstall or clear app data.

```cmd
set "EFRPS_ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe"
"%EFRPS_ADB%" devices -l
set "EFRPS_DEMO_SERIAL=REPLACE_WITH_CURRENT_CONNECTED_TARGET"
"%EFRPS_ADB%" -s "%EFRPS_DEMO_SERIAL%" reverse --list
```

Only if phone port 18273 is unused, add its mapping without replacing another:

```cmd
"%EFRPS_ADB%" -s "%EFRPS_DEMO_SERIAL%" reverse --no-rebind tcp:18273 tcp:18273
"%EFRPS_ADB%" -s "%EFRPS_DEMO_SERIAL%" install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-authenticated-emergency-debug.apk"
```

Manually open phone browser `http://127.0.0.1:18273/`: fixed
`{"error":"not_found"}`/404 is expected reachability evidence, not Auth/FCM.
Open EFRPS and confirm **Authenticated emergency test — real login, real FCM**.
Sign in if required, enroll once in foreground, retain the new Request and
Generation, and use the existing read-only enrollment inspector against 8280.
Require confirmed challenge and matching active generation before preparation.
Do not continue on uncertainty or substitute installation/token identity.

### 3. Fresh synthetic fixture, then one explicit real send

Separate operator CMD, with 8280 and the selected UID set. This creates unique
local patient/link fixtures and resolves synthetic CALL_FOR_HELP through the real
processor. It does not read a key/send, alter the caretaker profile or register
a device. It is not a recording/model prediction or a patient-authenticated tap.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_CARETAKER_UID=REPLACE_WITH_REAL_UID"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.authenticated_emergency_phone_demo --prepare --caretaker-uid "%EFRPS_CARETAKER_UID%"
```

Retain printed run_id and fall_document_id. Exactly one active registration is
required. Within the fresh alert's 300-second demo lifetime, keep app foreground
for the first test. The following is the explicit real OAuth/FCM operation:

```cmd
set "EFRPS_EMERGENCY_RUN=REPLACE_WITH_PRINTED_RUN_ID"
set "EFRPS_FCM_CREDENTIALS=C:\outside\existing-fcm-sender.json"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.authenticated_emergency_phone_demo --send-one --caretaker-uid "%EFRPS_CARETAKER_UID%" --run "%EFRPS_EMERGENCY_RUN%" --fcm-credentials "%EFRPS_FCM_CREDENTIALS%"
```

The selected external FCM JSON is read only in send mode, after local preflight.
The policy is explicitly `DEMO_SINGLE_ATTEMPT_300S`, one registration, one worker
attempt; not approved production policy. Duplicate commands for that run refuse
before credentials if a dispatch plan exists. No hidden retry. An uncertain or
failed result is a stop/inspect boundary, not permission to make another fixture
as a retry. Expired fixtures also stop before credentials. No old timestamp edit.

Expected operator output: `worker_attempts=1 fcm_accepted=1 errors=0`. This is
FCM acceptance only. On phone require a new banner, tap **Open emergency alert**,
and match the incident ID to the printed fall_document_id. Details should show
help requested for the synthetic patient. Record phone result separately.

After that succeeds, a separately initiated background check may prepare a new
distinct fixture, put the app in background with Home (not force-stop), send it
once, then tap the Android notification and match its fresh incident ID. Do not
assume the foreground result proves background/cold delivery.

Finally sign out and inspect the same enrollment Request/Generation for inactive
cleanup. Only then perform the earlier reopen-after-cleanup check. Preserve the
emulator export directory; graceful export/durability is a separate manual check.
Family email, Hospital/Admin, recorded-sensor integration, automatic active-binding
restoration and normal-app production integration remain future work under the
seven-day plan. Explicit cleanup recovery is described below.

## Manual receipt and cleanup recovery checkpoint — 2026-11-05

The user supplied the synthetic-fixture preparation output, then
`worker_attempts=1 fcm_accepted=1 errors=0` from their explicit send. The phone
screenshot shows Emergency: help requested and the matching prepared incident
ID. This is user-provided transport acceptance plus screenshot-supported
authorized incident display; it does not establish the exact foreground vs
background receipt mode or full action sequence. IDs and screenshots stay
outside Git. The fixture remains synthetic processor evidence, not sensor data.

That same screenshot shows Not registered and the cleanup-uncertain warning.
The subsequent user-run inspector still showed matching generation 2 active=True
and the confirmed challenge. Thus cleanup was unresolved; incident display alone
did not establish cleanup. The original trigger/failure cause is unconfirmed.
No agent credential read, live Auth/FCM, phone operation, emulator mutation,
reset, deployment, IAM or billing change occurred in preparing recovery.

### Explicit same-owner recovery

The emergency-only 18273 listener now adds `POST /v1/device-registrations:read`.
It verifies the same real owner token, reads only the requested fixed installation
under that UID, and returns bounded binding metadata (generation, active flag and
document identity). No token, fingerprint, proof, list or mutation is returned.
This read is for cleanup and can work after profile removal, as can the existing
owner-authenticated deactivate endpoint. It does not grant clinical access.
The old enrollment-only listener/target still selects no recovery route/UI.

The recovery app offers **Check this device registration**, followed by explicit
deactivation of the displayed generation using a fresh same-owner credential.
Nothing looks up or mutates a binding automatically at startup, and there is no
new enrollment or send. A generation mismatch requires another explicit check
and never selects/deactivates the newer binding automatically. Token ownership
is retained. Exact verified receipts can settle a matching local cleanup warning
and fence older late failures; unknown confirmation obligations remain unresolved.
Receipts for unobserved generations cannot suppress their future failures.
App replacement alone does not establish an inactive server binding.

Verification: **117 distinct Flutter checks passed across focused runs** (12
cleanup controller/UI/HTTP checks, four new proof reconciliation regressions and
101 affected existing cases). The unobserved-receipt regression reproduced and
then verified the fencing fix. **21 Python read/HTTP checks passed**, including
six new owned-binding/route cases. Uses fake credentials, scripted HTTP and
in-memory storage. Affected-file analysis clean. Existing unrelated suites
were reused. New target build passed with the same flags above; copied without
overwriting the earlier named APK to
`frontend/build/app/outputs/flutter-apk/app-authenticated-emergency-recovery-debug.apk`
(166,418,315 bytes), SHA-256:
`fdfbeeb93f79e9229e2a893920b8854ea90fc75ad6f8c588eb70d842aa14fe74`.
Offline aapt verified the same package/debug/launcher/min24/target36. Earlier
named emergency APK hash remains `c3b6efae...d3cd95`. The manual result is
recorded below.

### Manual procedure: generation 2 cleanup

1. Keep CMD 1 and emulator 8280 running. Stop **only** the emergency backend
   process in CMD 2 with Ctrl+C, then rerun its same 18273 startup command from
   step 1 above with the same selected UID and external credential paths. This
   loads the new read route; it does not reset emulator state or send FCM.
2. After the ready line, keep the existing correct 18273 reverse mapping.
   Manually install the recovery APK over the same package using the current
   confirmed device target in CMD 3 (no uninstall or data clear):

```cmd
"%EFRPS_ADB%" -s "%EFRPS_DEMO_SERIAL%" install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-authenticated-emergency-recovery-debug.apk"
```

3. Open with the same caretaker login; do not enroll or prepare/send a new
   alert. Tap **Check this device registration** and verify the displayed
   generation is 2. If it is active, tap **Deactivate generation 2** once;
   if already inactive, **Confirm cleanup for generation 2** verifies that exact
   binding. Stop and report other generation/missing/failed output.
4. Rerun the read-only inspector for the existing generation-2 enrollment
   request retained in CMD 3. Require the matching generation 2 `active=False`
   before recording manual recovery or changing sessions. New enrollment,
   independently evidenced background delivery, and ordinary sign-out/reopen
   verification remain separate later checks. Never resend the existing fixture.

### Manual result: generation 2 cleanup verified

The user pasted the ready line after restarting the backend on 18273 against
Firestore emulator 8280. They reported installing the recovery APK, seeing
generation 2 active in the app, and deactivating it through the cleanup panel.
Their subsequent read-only emulator output for the same enrollment request
showed a confirmed challenge with deliveryAccepted=True and exactly one
registration with bindingGeneration=2, active=False and
matchesChallengeInstallation=True. This closes the explicit recovery check
for that binding. The phone actions are user-reported and the emulator result
is user-provided command output. No new screenshot was supplied for recovery.

The original cleanup failure cause remains unknown. Ordinary sign-out and
reopen on the recovery build, and receipt and open from an Android background
notification, remain separate checks. The next test starts by enrolling once
and inspecting the newly confirmed active binding. Then prepare a fresh
synthetic fixture, put the app in the background with Home and send that
fixture once. Open its Android notification and match the new incident ID.
The existing automated and APK checks cover the same code and build.

### Background registration and resume checkpoint — 2026-11-06

The phone screenshot showed generation 3 registered and active after recovery.
The user reported a matching active emulator inspection. After pressing Home,
the user reported `FAIL no_single_active_registration` from `--prepare`.
Their next read-only inspector output showed the same confirmed challenge and
matching generation 3 inactive. On opening the app again, they reported
Not registered without a last error. They reported using Home without retrying
the profile or signing out. Preparation stopped before creating a fixture.
The phone's exact profile observation during the transition was not captured.

A focused synthetic test reproduced immediate deactivation when a previously
verified caretaker profile became cache-only. The emergency target now gives
an already confirmed binding for the same signed-in UID a one-minute grace
period while profile verification is pending. Server-confirmed recovery
cancels the timer. Repeated cache-only events do not extend it. The client
attempts exact-generation cleanup if the timer expires while the profile is
still unverified, or immediately on sign-out or a confirmed ineligible
profile. New enrollment and incident reads still require a verified caretaker.
The separate enrollment-only target uses its existing immediate cleanup policy.

The emergency shell also observes Android lifecycle changes while the profile
is being verified. A notification tap can wait for both app resume and a
verified profile before fetching incident details.

Both failures were reproduced with scripted inputs before the respective
fixes. Across focused runs, 122 distinct Flutter checks passed, including
four new binding cases and the notification tap/resume regression. Scoped
static analysis passed. These tests use fake profile observations, credentials,
notification messages and HTTP responses.

The dedicated debug build passed and was copied to
`frontend/build/app/outputs/flutter-apk/app-authenticated-emergency-background-debug.apk`
(166,419,657 bytes; SHA-256
`f571bc36484a7e23cee7ea568572f7c5ed78b14736afddcbc50ebe96cc4c8ef2`).
Offline inspection verified the application ID, debug flag, launcher, and
minimum and target SDK. The physical phone check is pending.

The next manual check uses the new APK and the existing 18273 backend.
Enroll once in the foreground, then verify the new generation stays active
after Home using the read-only inspector. Return to the app, prepare a fresh
fixture and press Home again. Verify the binding remains active, send the
fixture once and open its Android notification. Record whether the incident ID
matches the prepared fixture. Sign-out and reopen are separate checks after
background delivery.

### Manual result: background alert received and opened — 2026-11-06

The phone screenshot showed generation 4 registered and active on the updated
demo. The user ran the read-only inspector after pressing Home. Their output
showed a confirmed challenge with deliveryAccepted=True and exactly one
registration with bindingGeneration=4, active=True and
matchesChallengeInstallation=True.

The user prepared a distinct synthetic fixture in the local emulator and ran
one explicit send for the background test. Their CMD output showed
`worker_attempts=1 fcm_accepted=1 errors=0`. Separately, the user reported that
the expected incident ID appeared in the app after opening the notification.
This closes the user-run background receipt and matching incident check. The
registration has screenshot support. The incident result is user-reported
and has no new screenshot. Identifiers and credentials stay outside Git.

The user also observed the incident details alternate with the access-check
message. This matches the current five-second poll and its intentional
clearing of details during each authorization request. The view becomes
unavailable if a check fails. This documentation checkpoint reuses the
automated and APK checks from the prior build.

### Manual result: sign-out and return to the same account — 2026-11-06

After the normal sign-out step, the user's read-only inspector output for the
same enrollment request showed one registration with bindingGeneration=4,
active=False and matchesChallengeInstallation=True. The confirmed challenge
still had deliveryAccepted=True, preserving the original enrollment result.
The user then reported signing in again with the same caretaker and seeing
Local enrollment: Not registered. Their second inspector result again showed
the matching generation 4 inactive.

This verifies normal sign-out deactivation and return to the same account
without reactivating that registration in the controlled Android demo. The
app status is user-reported and the registration status comes from the
user-run emulator inspector. This documentation checkpoint reuses prior
automated and APK verification. Terminated-state delivery, token rotation,
and normal-app production integration remain separate work.

The [family email demo](FAMILY_EMAIL_ALERT_DEMO.md) has separate offline and
manual verification, including user-confirmed inbox receipt for a synthetic
incident. Hospital/Admin remains a separate slice.

### Version-2 caretaker hospital view — 2026-11-09

The current presentation APK explicitly adds `viewVersion: 2` to the same
three-ID incident-read request. The updated 18273 service returns
`schemaVersion: 2` with a `hospital` field; old three-ID requests retain the
unchanged version-1 response. New HTTP clients require the requested version,
so restart the known caretaker backend when installing the updated APK.
Other routes, enrollment, binding lookup and delivery policies are unchanged.

After existing owner/profile/link/alert/fall authorization, a fixed shared
patient namespace identifies one hospital run. Its run/patient/fall bindings
must match. Only assignment identity/name, routing, latest response and
dispatch time are projected, with observed run/name versions and current
relationship checked again before return. No arbitrary run/path input,
directory listing, coordinates, contacts, history, mutation or resend is added.
Missing hospital data returns null and is labelled unavailable in the UI.
The current five-second foreground authorization refresh and lifecycle
fences also cover hospital data; updates are observations, not instantaneous
revocation or live ambulance tracking.

Focused fake evidence: 28 Python checks and 27 distinct mocked Flutter/
presentation checks passed across scoped runs; affected analysis is clean.
Coverage includes legacy compatibility, cross-incident and malformed-data
refusal, wrong owner/ended link/disabled profile, changed run/name versions,
late unlink, shared handoff/dispatch without writes or repeat sends, strict
client parsing, no refresh flicker, and clearing on denied access/sign-out.
At that implementation checkpoint the projection had no physical-device/
live-emulator result. See the
[shared manual checklist](SHARED_EMERGENCY_DEMO.md#caretaker-hospital-response-check--2026-11-09)
and [presentation build record](PRESENTATION_ANDROID_DEMO.md#caretaker-hospital-response-view--2026-11-09).
Hardware remains paused.

The later [2026-11-09 shared phone report](SHARED_EMERGENCY_DEMO.md#caretaker-hospital-response-phone-result--2026-11-09)
confirms user-observed Acknowledged, Preparing Response and Ambulance
Dispatched in Caretaker, with matching Hospital/Caretaker incident ID and
dispatch timestamp. It is user-reported evidence, not a new automated or
agent-observed check. The user later reported passing the separate
[caretaker handoff follow-up](SHARED_EMERGENCY_DEMO.md#caretaker-handoff-phone-result--2026-11-09),
without supplying new identifiers or raw evidence. That report did not
establish caretaker recovery after app restart. The following milestone
implements server-backed discovery; its later phone result is recorded below.

### Recent emergencies implementation — 2026-11-09

Caretaker now has **Recent emergencies → Load recent emergencies**, followed
by an **Open incident** button for each accessible result. A fresh app scope
can rediscover saved emergencies without a notification replay or cached
incident details. Opening uses the existing version-2 read, so hospital
assignment, latest response and dispatch timestamp are read again under the
current verified account/profile and exact active caretaker relationship.
Loading or opening does not enroll a device, mutate the incident, advance
hospital routing, or send push/email.

The new bearer-protected `POST /v1/emergency-incidents:recent` on 18273 accepts
only `{}`. The verified UID supplies the query owner; caller-supplied owner,
path, run, limit and pagination inputs are not accepted. Old 18272 and GET
routes do not expose this method. The fixed Firestore-emulator query selects
at most 20 owner-matching alert candidates, newest `createdAt` first with a
document-name tie-break. It uses the existing demo-project/loopback adapter,
not production Firestore or cloud credentials. The query follows Firebase's
[runQuery](https://firebase.google.com/docs/firestore/reference/rest/v1/projects.databases.documents/runQuery)
and [StructuredQuery](https://firebase.google.com/docs/firestore/reference/rest/v1/StructuredQuery)
contract; no production index, rules, IAM or billing settings changed.

Each candidate must pass the existing full alert/fall/account/link read
validation. Before return, the service rechecks alert versions, relationships
and caretaker profile version. Ended links, other owners and invalid records
produce no row. The response contains only project/owner/schema and minimal
incident references, patient ID and alert-created UTC time. The list has no
hospital snapshot, GPS, contact data, credentials or proof fields. The client
rejects extra/malformed/duplicate rows and incorrect owner/project/version.
Its credential release, account fences, timeout, redirect rejection and
32-KiB response cap are shared with the existing incident reader.

Discovery is an explicit load, not an automatically refreshed inbox. It
checks the newest 20 candidates before authorization filtering, so fewer
than 20 accessible entries may appear even if older eligible alerts exist;
there is no older-history pagination. A row is a last-authorized observation,
not a continuing access grant. Opening always rechecks server access. Lists
clear on account/profile/lifecycle changes, errors and disposal; late list
responses cannot restore another account's data. Neither list nor authorized
incident data is persisted on the phone. Emulator data must remain saved and
the backend must be reachable after restart; there is no offline recovery.

Automated/fake: seven new Python checks passed across focused runs, plus 27
affected reader/authorization/HTTP regressions (34 distinct total). They cover
fresh service reopening with changed hospital status, exact list whitelist,
owner/profile/input gates, ended/malformed/other-owner records, a late unlink,
newest-20 ordering, new-route protection, and the emulator query request/path
contract with its HTTP boundary mocked. One multi-record fixture initially
omitted its new alert ID; that fixture was corrected and only that test rerun.
Across focused Flutter runs, 33 distinct checks passed, including fresh-app
and recreated-scope recovery without FCM, current hospital reopening, denied
open after discovery, sign-out/account-switch late results, background/error
clearing, strict list parsing and credential/redirect handling. One UI test
initially missed an off-screen button; the test now scrolls before tapping,
and only the affected check was rerun. Scoped analysis is clean after one
controller brace-style correction. Python compilation passed.

No live emulator query, production Auth verification, real provider send,
installation or physical-phone restart check was performed by the agent.
Prior manual hospital/handoff results remain separate evidence. Updated
presentation build evidence and the subsequent user-run phone check are recorded in
[the presentation runbook](PRESENTATION_ANDROID_DEMO.md#recent-emergencies-update--2026-11-09).
Hardware remains paused; production Patient/Hospital/Admin role integration
and ambulance-system integration remain outside this demo milestone.

### Recent emergencies phone result — 2026-11-09

The user explicitly confirmed that after closing and reopening the app,
**Recent emergencies** opened the same incident. They confirmed matching
incident ID, assigned hospital and dispatch timestamp. This is user-reported
physical-device evidence using the saved local emulator data and existing
caretaker backend, separate from the fake fresh/recreated-scope tests above.
No new screenshot, raw HTTP/inspection output, actual timestamp value or
run/incident identifier was supplied for this follow-up, so it is not
attributed to a particular earlier run.

This confirms the reported app close/reopen journey. It does not establish
device reboot, backend/emulator restart, offline recovery, or new phone
account/link-revocation checks. Those access failures retain their existing
fake-test evidence. No new provider receipt or absence-of-duplicate-attempt
measurement was reported. The agent performed no live query/Auth/send or
phone operation for this documentation-only checkpoint; the prior 34 Python
and 33 Flutter/presentation checks, analysis and APK build were reused.
Hardware remains paused. See the [next boundary](PRESENTATION_ANDROID_DEMO.md#recent-emergencies-phone-result--2026-11-09).

## Readable Caretaker dashboard — 2026-11-12

The presentation APK's Caretaker area now opens a single scrollable dashboard.
The account name and explicit real-login/local-demo/hardware-paused label are
followed by emergency review, **Linked patients** and **Recent emergencies**
cards. When an authorized incident is open, its assigned Hospital, routing
state, latest hospital-reported response and readable response/dispatch times
are prominent. Device-local dates/times are formatted for display; the exact
stored UTC response/dispatch values remain in collapsed **Incident details**,
alongside Patient/incident/link references and original event timestamps.
Dispatch remains a Hospital report, not confirmation of vehicle arrival.
Closing the view does not resolve or otherwise mutate the emergency.

Linked Patient names/statuses reuse the existing validated account-links
overview and its 15-second foreground/selected-page refresh. Pending unlink
still means the link is active. Selecting a name passes only that row's
Patient/link selectors into the existing full links/history workflow. A fresh
overview must still contain that exact pair before the existing exact-link
history reader runs. A stale/missing pair does not silently switch to a new
link or Patient; it leaves the normal link-management screen available. Return
from history does not repeatedly auto-select. Manage Patient links retains the
existing publish/search, request, acceptance and unlink controls. No link
mutation is performed by displaying or refreshing the compact roster.

Recent emergencies still use the explicit **Load recent emergencies** action.
Rows display receipt time and **Review emergency** rather than a long ID button;
Patient/incident IDs and exact creation time are in **Reference details**. The
existing list protocol does not provide Patient names, so this view does not
invent them or fetch another profile; use named Linked patients for per-Patient
history. Listing is not incident authorization. Review reuses the current
controller's fresh incident read and exact original-link/backend checks.
Hospital information describes the selected authorized incident, not an
unverified summary of every list row. Existing five-second quiet refresh
retains its report while pending and clears it on access/read failure.

Notification enrollment, saved registration check and exact-generation cleanup
are under **Notification settings**. Technical account/enrollment diagnostics
are under its nested **Account and notification details**. The compact header
reports local confirmation only and explains that it can reset on restart;
it does not equate local state with an active/inactive server binding.
Expanding settings does not enroll, check, deactivate, fetch an FCM token or
request notification permission automatically. Explicit existing controls own
those operations. Sign-out and account/menu/lifecycle guards remain in force.
The older standalone enrollment/emergency targets keep their original layout.

### Focused evidence and artifact

Eight distinct focused mocked Flutter checks passed across focused runs:
four new dashboard/roster/selection cases, two affected presentation navigation
checks, one legacy authorized foreground alert case and one existing selected
Patient/history-response case. They cover a 360 x 640 logical viewport with
1.3 text scale, collapsed references and working expandable notification
controls without automatic requests, recent review reauthorization, quiet
refresh retention then denial clearing, and sign-out fencing a late reply.
The compact roster checks cover exact selection, removal after unlink,
rejection of another Caretaker's row and overview-only requests. Fresh exact-pair
history selection and stale-pair refusal were checked separately. Navigation
checks retain independent role/session boundaries and foreground/background/
cold-start notification routing through fake transports/SDK events.

Scoped analysis of four source files and three test files is clean. Backend,
Python runtime, model, protocol and delivery policies are unchanged, so their
existing evidence was reused without rerunning those suites. The presentation
debug APK built once; offline package metadata reports
`com.example.efrps_mobile`, minimum SDK 24 and target SDK 36. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `77d948322e0b4b7a1cab36ce02fb05975cb06539bef4f7c5a03066de62eb9cc0`.

No new installation, phone/dashboard rehearsal, live emulator execution or
provider receipt is claimed. Those checks remain pending; earlier user-reported
flows are separate evidence. The agent did not read credentials, request live
Auth/OAuth, send FCM/email, change production data, restart/reset services or
change billing/IAM. Saved emulator data and unrelated local work are preserved;
generated APKs/logs/exports remain excluded from Git. Hardware stays paused.

### Next boundary

Next planned work is the Hospital/Admin readability pass: assigned emergencies
and permitted response actions prominent for Hospital, registration approval
status/actions prominent for Admin, preserving existing role/binding checks.
That work has not started in this checkpoint. The optional later phone check
uses this paired APK with existing services: review a linked Patient, reopen
an existing incident and compare its saved Hospital response in Incident
details. No new run or provider send is required just to inspect the layout.
