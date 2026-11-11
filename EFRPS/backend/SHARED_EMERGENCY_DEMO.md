# Shared emergency demo

Current Patient integration: [authenticated monitoring](AUTHENTICATED_PATIENT_MONITORING_DEMO.md)
adds `--prepare-patient-monitoring --patient-uid EXISTING_PATIENT_UID`, deriving
the caretaker from its exact local link and using the actual UID for the same
processor/push/email/hospital incident. Old synthetic modes below remain
available. Patient has a separate login from Caretaker; do not sign out of
Caretaker to enter Patient monitoring. Hardware remains paused.

The offline rehearsal prepares one synthetic **Call for Help** fall through
the real fall-response processor and uses the published incident in all
three paths:

- The caretaker dispatch worker builds an FCM request. A fake HTTP sender
  captures its `fallDocumentId`.
- The family email worker resolves the synthetic patient's enabled contact.
  A fake sender captures the composed email, including its incident ID.
- The Hospital/Admin workflow assigns the same incident to City Demo
  Hospital. City's view returns the incident ID and Riverside is denied.

The rehearsal compares the three IDs with the processor's fall document ID
and verifies the synthetic patient has one fall record. It uses in-memory
storage and temporary processor journals.

## Run from Windows CMD

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.shared_emergency_demo --dry-run
```

Expect four matching incident ID lines followed by
`shared_incident_ids=match other_hospital=denied`.

The command passed. The focused verification also passed one shared
integration test with network sockets disabled, plus five existing family
email checks and three existing Hospital/Admin checks. The latter use
in-memory data and include a loopback HTTP server. No live delivery,
shared Firestore run, or phone receipt was tested in this checkpoint.

## Shared emulator rehearsal on Windows

Use Firestore 8280 with the saved `demo-efrps-accounts` data. Follow the
[existing startup and enrollment steps](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md#manual-windows-cmd-checklist)
for caretaker backend 18273 and the authenticated emergency background APK.
If 18273 is already running for the same selected caretaker, reuse it.
If it is stopped, start it in CMD 2 using the two existing external credential
paths and selected UID as described in that runbook. Use the current serial
from `adb devices -l`; these commands show the known USB serial:

```cmd
set "EFRPS_ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe"
"%EFRPS_ADB%" -s R5CRC06R39Y reverse tcp:18273 tcp:18273
"%EFRPS_ADB%" -s R5CRC06R39Y install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-authenticated-emergency-background-debug.apk"
```

Sign in as the selected caretaker and verify exactly one active registration
before preparing. Keep the caretaker build on the phone until the push has
arrived and the matching incident has opened. Have the dedicated Gmail
sender's App Password and a test inbox ready.

### CMD 3: prepare and deliver one shared incident

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_PYTHON=C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
set "EFRPS_CARETAKER_UID=REPLACE_WITH_THE_SAME_SELECTED_CARETAKER_UID"
set "EFRPS_FCM_CREDENTIALS=C:\outside\existing-fcm-sender.json"
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --prepare --caretaker-uid "%EFRPS_CARETAKER_UID%"
```

Enter the test inbox when prompted. Retain the printed `incident_id` for
comparison and enter the printed `run_id` using this separate command:

```cmd
set "EFRPS_SHARED_RUN="
set /p "EFRPS_SHARED_RUN=Paste the shared run_id: "
```

Both sends must start within five minutes of preparation. Press Home on the
phone immediately before the push command if checking background delivery.
Run each command once. Enter the sender and App Password only at the mail
prompts.

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --send-push --run "%EFRPS_SHARED_RUN%" --caretaker-uid "%EFRPS_CARETAKER_UID%" --fcm-credentials "%EFRPS_FCM_CREDENTIALS%"
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --send-email --run "%EFRPS_SHARED_RUN%"
```

The expected send results are `worker_attempts=1 fcm_accepted=1 errors=0`
and `family_email=accepted`. Verify receipt separately. Tap the Android
notification and match the incident ID. In the inbox, open **EFRPS test:
family emergency alert** and match the ID in the body. For an error or an
uncertain send, stop and record the output before deciding what to do next.
The existing FCM dispatch and family attempt records block repeat sends.

### Hospital view for the same run

If an older Hospital/Admin demo is running on 18274, stop only that known
process with Ctrl+C in its own terminal. Leave emulator 8280 and caretaker
backend 18273 running. From CMD 3, after the two send commands have finished,
run:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --serve-hospital --run "%EFRPS_SHARED_RUN%"
```

After `hospital_demo_ready`, install the existing
`app-hospital-emulator-demo-debug.apk` and reverse 18274 using the
[Hospital/Admin steps](HOSPITAL_ADMIN_DEMO.md#windows-manual-check).
On a single phone this switches the installed EFRPS build. Confirm the
original incident ID in Admin, assign it to City, verify Riverside's
denial, then acknowledge and save Preparing Response as City.
Hospital assignment can be tested after the send window expires.

## Verification and scope

The shared commands reuse the original processor fixture, push worker,
family email worker and hospital server. A separate local journal directory
holds the shared run. Each operator action checks that its local manifest and
hospital record agree on the incident before proceeding. Family email also
checks expiry and prior attempts before asking for Gmail credentials, then
rechecks the recipient before reserving the send.

Fifteen focused Python tests and the offline dry run passed. These include
repeat-send and mismatched-ID refusal before transport creation. A separate
temporary Firestore emulator verified the same ID through all three paths
with fake push and email senders. The existing Android builds were reused.

## Live rehearsal result — 2026-11-06

The user supplied the shared preparation output for one synthetic fall
processed against the local Firestore emulator. Before preparation, the
phone screenshot showed caretaker enrollment at generation 5 and the user
reported that the emulator inspector confirmed it as active.

The user reported receiving the caretaker notification and family email.
They opened both and confirmed that the incident IDs matched the prepared
fall. The send-command acceptance output was not supplied for this run.
Receipt and the matching IDs are user-reported.

The user also reported starting the shared hospital backend and installing
the Hospital APK. They confirmed that City opened the same incident ID,
Riverside was denied, and the acknowledgement and **Preparing Response**
timestamps were saved. Hospital roles were fictional. Restart persistence
was verified separately in the Hospital/Admin rehearsal, rather than rerun
on this shared incident. The prior automated tests cover the same code.

## Recorded sensor rehearsal — 2026-11-06

The offline recorded command loads the existing catalogued SisFall training
trial `sisfall_F01_SE06_R01_complete`. It runs the existing preprocessing
pipeline and on-disk TFLite model. The detected event is projected once under
the replay source namespace and armed using the engine state from inference.
The fall-response processor applies a scripted **Call for Help** to that
document. If the input engine has no fall, multiple falls, or a fall that is
already resolved, preparation refuses instead of creating a synthetic fall.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.recorded_shared_emergency_demo
```

The run processed 3,000 samples and 29 SisFall windows, producing one
`PFE_0001` event. The processor incident ID matched the fake FCM payload,
the composed fake family email and City Hospital's assigned view. Riverside
was denied. Eleven focused tests also passed, including the no-fall refusal
and the existing synthetic shared and caretaker preparation paths.

Evidence comes from real model inference on a training recording, with a
scripted patient response, in-memory storage and fake delivery. Hardware
streaming, onset accuracy and live delivery for a recorded incident remain
separate checks. Next, bring up the live sensor stream and compare incoming
axes, units, timestamps and sample rate with the preprocessing contract
before enabling any notification path.

## Shared locked-phone monitoring run

The shared run can use the registered hospital directory and locked-phone
location path. One processor incident ID is reused by the caretaker push,
family email and hospital dashboard. The shared send commands refuse before
the operator releases the fall. After release, both sends remain explicit
operator actions and use the original single-attempt and five-minute limits.

For an offline rehearsal from `EFRPS`, run:

```cmd
python -m ai.verification.shared_emergency_demo --dry-run-monitoring
```

The dry run uses a synthetic fall, injected location, and fake push and
email transports. It should print four matching incident IDs. Four focused
offline tests passed, including that both send paths refuse before the
transport factory is called if the monitoring fall is still waiting for
release. An isolated Firestore smoke run also matched the incident IDs
with injected location and fake delivery.

For a physical-device rehearsal, prepare the caretaker enrollment
and sender setup in the earlier shared procedure before starting the
five-minute window. Use approved, active hospital records and the existing
`app-hospital-monitoring-demo-debug.apk`.

1. In the shared setup commands above, use `--prepare-monitoring` in place
   of `--prepare`. Retain the new `run_id` and `incident_id`. Start
   `--serve-hospital --run` for that shared run on port 18274.
2. In **Patient**, start monitoring, wait for **Monitoring ready**, and
   lock the phone. In another CMD with the same Firestore settings and
   run ID, trigger and inspect the shared run:

   ```cmd
   "%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --trigger-monitoring --run "%EFRPS_SHARED_RUN%"
   "%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --inspect-monitoring --run "%EFRPS_SHARED_RUN%"
   ```

3. Confirm the locked-phone location and hospital assignment for the same
   incident ID, then acknowledge from the assigned hospital. Use the
   existing shared `--send-push` and `--send-email` commands for this run
   within five minutes of preparation. Compare the received incident IDs.
   If using one phone, switch back to the caretaker APK after the hospital
   check. Have both APKs and the active caretaker registration ready before
   preparing the run.

### Shared phone result — 2026-11-07

The user reported that the shared locked-phone run passed. The hospital
acknowledgement, received caretaker notification, and received family email
all showed the same incident ID. The run used the existing monitoring and
caretaker APKs with the local emulator. This is user-reported
physical-device and inbox evidence, separate from the automated checks.
Provider acceptance output and screenshots were not supplied for the
successful run.

An earlier shared run refused push with `expired_fixture` after the
five-minute window. The successful rehearsal used a fresh shared run.
Preparation timing and explicit one-attempt send commands remain part of
the manual workflow.

The [single presentation APK](PRESENTATION_ANDROID_DEMO.md) now combines the
Patient monitoring, caretaker alert and Hospital/Admin demo screens.
Its shared physical-device rehearsal passed according to the user's
[reported result](PRESENTATION_ANDROID_DEMO.md#presentation-phone-result--2026-11-07).
Hardware assembly remains paused. Automatic production delivery and real Hospital/Admin
authentication remain separate from this emulator demonstration.

## Automatic dispatch for the shared monitoring demo

The shared Hospital backend can run a background worker that starts one
caretaker push attempt and one family email attempt when the operator
releases the monitoring fall. The worker uses the existing shared
manifest, recipient checks, expiry gates and single-attempt senders.
Hospital polling and location fallback continue on the HTTP server thread.

The worker records its delivery mode once per run and creates a durable
claim for each channel before calling its sender. Repeated ticks,
competing workers and server restarts skip an existing claim. A process
that stops after claiming can leave a channel as `claimed`. An uncertain
outcome is retained for operator review. Both states prevent automatic
resending. Use a new run to change from fake to live delivery.

Use the saved Firestore emulator, active caretaker enrollment, approved
hospital directory and presentation APK setup above. Prepare a fresh
`--prepare-monitoring` shared run. In the Hospital backend window, choose
one of these serve commands in place of `--serve-hospital`.

Fake providers:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --serve-auto-fake --run "%EFRPS_SHARED_RUN%"
```

Operator-run live delivery:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --serve-auto --run "%EFRPS_SHARED_RUN%" --caretaker-uid "%EFRPS_CARETAKER_UID%" --fcm-credentials "%EFRPS_FCM_CREDENTIALS%"
```

The live command asks for the Gmail sender and hidden App Password during
startup. Keep the server window open. The password is held in process
memory. The live command is an explicit opt-in for this run. The agent has
verified the automatic worker using fake providers.

After the ready line, open **Patient monitoring**, start monitoring and
lock the phone. Release the fall with the existing shared
`--trigger-monitoring` command within five minutes of preparation. The
automatic worker processes push and email after release. Inspect its
records from another CMD:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --inspect-auto --run "%EFRPS_SHARED_RUN%"
```

Each channel prints `status` and `delivery`. `accepted` with `delivery=fake`
describes the fake-provider result. For live delivery, verify Android
receipt and the family inbox separately, and compare the original incident
ID with the assigned hospital's acknowledgement.

Nine focused Python checks passed across the automatic worker and shared
demo suites. They used fake providers and temporary processor journals.
The automatic server test verified matching push, email and hospital
incident IDs. Further checks covered competing workers, restart,
uncertain provider responses and a lost claim response. The live command's
setup was checked with injected providers and a simulated clock. Two of those
checks also passed against a separate Firestore emulator with fake
providers. The existing presentation APK supports this backend. The live
operator rehearsal is recorded below, separately from those automated checks.

### Automatic live phone result — 2026-11-08

The user ran the automatic shared monitoring backend with the existing
presentation APK, real Firebase caretaker login and real delivery providers.
A phone screenshot showed enrollment registered at generation 7 and active.
The user subsequently reported that the emulator inspector confirmed the
challenge and the matching active registration.

The supplied `--inspect-monitoring` output recorded `monitoringStatus=triggered`,
`monitoringLocationSource=locked_phone`, `locationStatus=captured` and an
assigned registered hospital for this synthetic incident:

```text
21efe06ea6dbdd03af3bdbee1d29b2c71fc83e57e99012e946df394a6eb898d1
```

The supplied `--inspect-auto` output showed the same incident ID with
`push status=accepted delivery=live` and `email status=accepted delivery=live`.
These are operator-supplied live-emulator dispatch records, not evidence of
receipt on their own. The user separately confirmed receiving the Android
notification and family email, matching the incident ID in all three views,
and saving the hospital acknowledgement. Receipt and acknowledgement are
user-reported physical-device/inbox evidence. The earlier monitoring snapshot
had `acknowledgedAt=None`; the final timestamp output was not supplied.

This checkpoint changes documentation only. The existing nine focused checks
and isolated-emulator fake-provider evidence above are reused; no test suite
or APK build was repeated. The agent did not operate the phone, access sender
credentials or send messages. Hardware remains paused. The run released a
prepared synthetic fall and used local incident storage and fictional
Patient/Hospital/Admin actors; it does not establish production readiness.

Next boundary: rehearse this automatic shared path with locked-phone location
unavailable, verify that push and email still identify the same incident, and
verify automatic hospital routing when location recovers. The subsequent
policy below replaces the originally proposed Admin manual fallback.

### Missing location and automatic recovery — 2026-11-08

The [updated monitoring policy](HOSPITAL_ADMIN_DEMO.md#current-location-and-automatic-routing-policy--2026-11-08)
removes manual hospital assignment. Readiness requires a usable preflight fix;
location loss afterward pauses hospital offers without blocking release or
automatic caretaker/family alerts. A recovered incident fix within the bounded
demo session automatically selects an eligible hospital for the same incident
ID. The automatic sender claims remain single-attempt across that recovery.

The focused fake-provider integration check verified that an unavailable
location leaves the hospital unassigned while both channels deliver the
same incident to their fake providers. After location recovery, the approved
hospital acknowledged that ID, and another sender tick did not duplicate
either message. This is automated in-memory evidence.

The user subsequently reported passing the standalone Hospital phone
rehearsal: location loss kept the incident unassigned, recovery assigned the
same incident, acknowledgement was saved, the patient Maps pin was correct,
and the manual assignment button was absent. Startup blocking and readiness
were also reported. That local `hospital_emulator_demo` run has no real
push/email path. See the [phone result](HOSPITAL_ADMIN_DEMO.md#location-recovery-phone-result--2026-11-08).

The subsequent live shared result is recorded below. To repeat it, keep the
saved emulator/caretaker server and updated APK; replace only the Hospital
backend with a fresh shared monitoring run and explicitly opted-in automatic
delivery. The existing automated checks and build remain separate evidence.

### Shared location recovery live result — 2026-11-08

The user supplied the preparation identifiers for this shared synthetic fall:

```text
run_id=a6478d9528ec4fca8aa56c94558df237
incident_id=d70ace31ea1a2623437bd772d1fd99d0177f7ce94aa79805317fc2c260a68cbc
```

Before preparation, their emulator inspection showed one active registration
at binding generation 8. For the live shared rehearsal, the user reported
receiving the caretaker notification and family email while Location was OFF
and the hospital remained unassigned. After Location ON, the same incident
was automatically assigned and acknowledged. They confirmed matching incident
IDs in all three views.

Receipt, routing state, recovery and acknowledgement are user-reported
physical-device/inbox evidence with local incident storage. No final inspect
output, provider acceptance counters, screenshot, measured recovery latency
or acknowledgement timestamp was supplied for this run. The earlier
automated fake-provider checks cover duplicate-send prevention; this phone
report does not independently establish the absence of duplicate attempts.

This documentation-only checkpoint reuses the existing updated presentation
APK, 20 focused Python checks, 11 mocked Flutter checks, clean analysis and
debug build. No suites/build were repeated, and the agent did not access
credentials, send messages or operate the phone. The three-minute demo
session, five-minute delivery window, synthetic release and fictional
Patient/Hospital/Admin roles remain. Hardware is paused.

The subsequent hospital response implementation below connects the existing
**Unable to Respond** and **Ambulance Dispatched** labels to this same shared
incident. New phone evidence for those statuses remains separate from this
earlier successful location-recovery rehearsal.

### Shared hospital response updates — 2026-11-08

The existing shared Hospital server now persists hospital inability and
ambulance-dispatch reports. An explicit inability immediately hands the
same incident and captured location to the next eligible hospital, including
after acknowledgement; it does not wait for another timeout or use Admin
assignment. Response history is retained across offers. Only the currently
assigned hospital can report dispatch, after acknowledgement, and the saved
report is distinct from actual vehicle arrival.

The new fake-provider integration verified that the first approved hospital
acknowledged then declined, the next approved hospital acknowledged and
reported dispatch, and a fresh workflow instance read the same saved incident
and dispatch time. Another sender tick did not repeat either fake message;
the original push payload, composed email and hospital response used one
incident ID. No real credentials, OAuth requests, provider sends or phone
interaction were performed by the agent. The earlier actual receipt result
above remains separate evidence.

The user subsequently reported passing the standalone location-run response
journey and restart check on 2026-11-09. They confirmed that app and Hospital
backend restart preserved the incident ID, assigned hospital, dispatch
timestamp and history. This is user-reported phone/local-emulator evidence;
that standalone run sent no real push/email. It does not add new live shared
delivery evidence to the earlier fake integration or location-recovery run.
See the [phone and restart record](HOSPITAL_ADMIN_DEMO.md#hospital-response-phone-and-restart-result--2026-11-09)
for the preparation IDs and limits. No unchanged suites or APK build were
repeated for this documentation-only checkpoint.

The next reader milestone below adds read-only hospital assignment/response
visibility for the same authorized incident and active caretaker relationship.
The existing emergency messages remain separate from hospital-reported state.
Hardware remains paused; real Hospital/Admin authentication, continuous
production monitoring and ambulance-system integration remain outside this
demo milestone.

### Email provider limits

Family email is sent by the local Python backend through Gmail SMTP, rather
than by Firestore. A free Gmail account does not provide unlimited sending.
Google documents a sending-limit error above 500 messages per day or above
500 recipients in a single message; delivery/bounce and recipient-rate
restrictions also apply. See [Gmail sending limits](https://support.google.com/mail/answer/22839?hl=en).
These provider limits are separate from [Cloud Firestore database quotas](https://firebase.google.com/docs/firestore/pricing).
Local emulator records do not turn the Gmail account into an unlimited sender.
No billing plan or provider configuration was changed for this checkpoint.

### Caretaker hospital response check — 2026-11-09

The shared hospital response now has a bounded, read-only projection through
the authenticated caretaker backend on 18273. It includes assignment/name,
routing, the latest reporting hospital/status/time, and dispatch time. An
inability report from hospital A is not relabelled as a response by newly
assigned hospital B. A read neither advances hospital offers nor sends again.
The hospital backend remains responsible for its existing routing transitions.

Fake evidence: the existing shared integration now reads the caretaker view
at initial assignment, A's inability/B's offer, and B's saved dispatch. The
projection agrees with the same processed fall and dispatch timestamp, adds
no writes, and a later worker tick still has exactly one fake push and one
fake email. It passed alongside 27 focused authorization/reader checks (28
Python checks total). Flutter parsing/UI evidence is recorded in the
[presentation update](PRESENTATION_ANDROID_DEMO.md#caretaker-hospital-response-view--2026-11-09).
No live receipt or physical-device status result was collected at that
implementation checkpoint. The later user-run result is recorded below.

Manual checklist; the user-reported response progression and later handoff
results are recorded below. Caretaker recovery after app restart remains
separate. Use the current presentation APK for all menu screens:

1. Install the updated presentation APK with `adb install -r`. Restart the
   known caretaker backend in its own CMD 2 using the existing real-auth and
   real-delivery startup command. Leave Firestore 8280/data intact; confirm
   the phone's reverse mappings for 18273 and 18274 and one active caretaker
   registration. The new APK requires the updated version-2 reader on 18273.
2. Once the inbox, sender credentials and phone are ready, prepare a fresh
   shared monitoring run with `--prepare-monitoring --caretaker-uid` and start
   its `--serve-auto` backend in CMD 4 as in the automatic-delivery rehearsal.
   Stop only an older known 18274 backend before replacing it. A standalone
   hospital run has no shared caretaker relationship/alert and cannot prove
   these caretaker fields. Keep the three-minute monitoring and five-minute
   delivery demo windows in mind before preparing.
3. Start Patient monitoring with Location ON, lock the phone and trigger the
   demo fall once. Confirm the shared incident and notification/inbox receipt
   separately from provider acceptance. Open Caretaker alerts' received alert
   and compare its assignment with Hospital/Admin for that same incident.
4. At the assigned hospital, acknowledge then save Preparing Response. Return
   to the caretaker incident, reopening the received alert if returning to
   the menu cleared its authorized view. Confirm response/name/time after a
   refresh. Record Unable to Respond and compare hospital B's new assignment
   with hospital A's latest report. B acknowledges then records Ambulance
   Dispatched; compare the exact stored dispatch time in both views.
5. Reopening the incident should preserve the saved report, without repeated
   push/email sends. Sign-out should clear caretaker details; it also
   deactivates the registration, so perform it only after delivery checks.

Hospital actors are still fictional emulator actors, account roles/links are
operator fixtures, and the fall is synthetic. Hospital names are read from
the demo directory; GPS/contact fields and full response history are excluded
from this caretaker projection. Real Hospital/Admin authentication, vehicle
tracking and hardware remain outside this milestone; hardware stays paused.

### Caretaker hospital response phone result — 2026-11-09

The user reported installing the updated presentation APK and restarting
caretaker backend 18273. Their CLI inspection found one active generation-6
registration, and they separately reported the phone's binding check as
Server generation 6 / Server active true. The old request passed to the
inspector had no challenge document in the current saved emulator data;
its false installation-match flag is not fresh challenge-confirmation
evidence. No new enrollment was needed for the subsequent rehearsal.

User-supplied preparation identifiers for the synthetic shared monitoring run:

- Run: `377b016225c04878b0504ba449938e96`
- Incident: `a486d20fffb58f5a7d8c3b34c8c118ae73edcb9e8eff8c3fcad73d5d0ee51388`

After starting the automatic shared backend, the user reported
`locked_phone` / `captured`, receipt of both the caretaker notification and
family email, and a saved hospital acknowledgement. They then explicitly
confirmed that the caretaker view correctly showed **Acknowledged**,
**Preparing Response**, and **Ambulance Dispatched**. The full incident ID
and dispatch timestamp matched between Hospital and Caretaker views.

These are user-reported physical-phone/inbox/local-emulator results. No new
screenshot, raw monitoring/provider inspection output or actual timestamp
value was supplied. The current email's full incident-ID match, measured
refresh latency, absence of duplicate attempts, and absence of flicker were
not separately reported. The report does not establish real ambulance
dispatch or arrival. It also does not cover hospital handoff or caretaker
recovery after an app/backend restart in this run.

This documentation-only checkpoint reuses the prior 28 focused Python fake
checks, 27 mocked Flutter/presentation checks, clean scoped analysis and
debug APK build. No unchanged checks or build were repeated. The agent did
not access credentials, send messages, install the APK or operate the phone.
Saved emulator data and running services were preserved; hardware is paused.

The next proposed manual check was: on a fresh shared run, hospital A reports
**Unable to Respond**, hospital B receives the same incident, and Caretaker
must show B as assigned while naming A as the latest reporting hospital.
Then B acknowledges/reports dispatch and its timestamp must match in both
views. Reuse the existing APK; do not prepare until the setup is ready for
the five-minute delivery window. This handoff check is not claimed passed
by the single-hospital response progression above.

### Caretaker handoff phone result — 2026-11-09

The user subsequently reported independently completing the handoff test
described in the previous checkpoint and said it passed. That checklist
covered hospital A's **Unable to Respond**, hospital B becoming assigned to
the same incident while A remained the latest reporting hospital in Caretaker,
and B's acknowledgement/dispatch with matching timestamp in both views.
This records the user's pass report for that journey, not agent observation
of each transition.

No new run/incident ID, hospital names, timestamp value, screenshot, command
output or separate push/email receipt report was supplied for this follow-up.
It must not be attributed to the earlier `377b016225c04878b0504ba449938e96`
run, which had already reached dispatch. Provider attempts, restart recovery
and actual ambulance movement/arrival are not established by this report.

Only documentation changed. The existing 28 Python fake checks, 27 mocked
Flutter/presentation checks, clean scoped analysis and presentation APK build
were reused; no unchanged suite/build or live operation was repeated.
Unrelated local work, saved emulator data and running services were preserved.
Hardware remains paused.

Next planned development boundary: let the signed-in caretaker reopen a
recent emergency after app restart, without depending on another FCM message.
The current demo keeps the opened notification reference in memory. Recovery
must obtain fresh server authorization for the current account/relationship
before showing incident or hospital data, and must not restore a cached
authorized view or resend notifications. Begin with focused fake tests for
restart/reopen, wrong account and ended relationship, then a short phone check.
That handoff checkpoint did not implement or verify recovery. The subsequent
[Recent emergencies implementation](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md#recent-emergencies-implementation--2026-11-09)
now adds a bounded, owner-authorized recent list and a fresh incident/hospital
read on open. Fake fresh/recreated-app tests passed. The user subsequently
confirmed that app close/reopen and Recent emergencies opened the same
incident with matching hospital and dispatch timestamp; the
[phone result](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md#recent-emergencies-phone-result--2026-11-09)
is user-reported evidence, with no new identifiers, screenshot or raw output.
Use an existing completed shared incident for
[that check](PRESENTATION_ANDROID_DEMO.md#recent-emergencies-update--2026-11-09);
no new fixture, FCM send or email is required. Hardware remains paused.

### Authenticated Hospital/Admin boundary — 2026-11-09

The new presentation Hospital/Admin entry reads/responds through the
[authenticated 18275 backend](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md), bound to
the operator-selected shared run. The existing 18274 monitoring/automatic
delivery/operator fixture is preserved and remains unauthenticated. The new
screen has no fallback to that actor API. Role/binding checks have focused
fake evidence; a real-login shared phone rehearsal is still pending. Switching
accounts signs out the caretaker and can deactivate its registration, so
verify/re-enroll that binding before another live notification rehearsal.
No new provider delivery is claimed by this access implementation.

## App-prepared recorded session bridge — 2026-11-11

The existing recorded shared inference is now reused by the authenticated
app-session worker in explicit `--fake-delivery --recorded-replay` mode.
This keeps the same fixed training recording/preprocessing/model/engine,
projects one allocated incident under the approved Patient link, and stores
run-bound provenance. A healthy worker auto-releases that saved event after
monitoring readiness plus a ten-second demo delay. No manual fall-trigger
command is required in this mode. The patient response remains scripted.

Focused offline checks verified one actual `PFE_0001` from 3,000 samples and
29 model windows; its allocated incident ID matched the app session, fake
caretaker payload, composed fake family email, assigned Hospital and history.
Saved evidence/event survives worker recreation without reinference or
duplicate channel attempts. Mismatched evidence, wrong Hospital, revoked link
and a relink during model inference are refused. These combine genuine
recorded inference with fake identities/storage/GPS/delivery; they do not
claim physical hardware, phone receipt, model onset accuracy or new live sends.

The [recorded-session record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#recorded-model-event-in-an-app-prepared-session--2026-11-11)
contains exact evidence, APK hash, worker command and pending manual steps.
Existing manual sessions cannot be relabeled as recorded. Models/contracts,
saved emulator state and running services remain preserved. Hardware is paused.
