# Authenticated Patient monitoring — 2026-11-10

## Inactive saved-worker renewal UI recovery — 2026-11-16

User installed the first BLE presentation APK and reported saved emulator 8280,
authenticated 18275, reverse mapping and fake BLE worker listening. Patient's
normal Prepare showed waiting/checking repeatedly. Agent read ONLY the selected
Patient's emulator preparation/run status: existing recorded_sisfall fake run
72bbcf1010f749a8adf95d4c4258a1c9, ready record with stale 2026-11-12 heartbeat,
published case and saved dispatchedAt=2026-11-12T18:02:05.365318Z. No state changed.
This explains a reused ended recorded session, not demonstrated BLE failure.

Confirmed UI deadlock: normal Prepare correctly reuses a saved run, but the
page discarded the returned run when workerReady=False. Its next-session button
was reachable only after a fresh worker-authorized dashboard read, so a stopped
old source could never expose that action. The page now retains ONLY the
validated inactive preparation run as a renewal selector, shows the inactive
worker message and explicit Prepare next demo session action, and stops stale
polling. No monitoring/account/incident authority is inferred from that selector.
One explicit tap sends prepare_next_session with the exact old run; the existing
backend still checks approved link/binding/current-run/ended-or-dispatched
eligibility. Pending requests hide the button; no auto-renewal/relabeling. New
queued/preparing sessions still wait for fresh worker/first-packet confirmation.
Refusal/sign-out/lifecycle reset clear local renewal selection.

TWO focused Flutter regressions passed: stale-ready -> exact renewal -> queued
-> fresh BLE/fake dashboard, no stale polling/duplicate action/early Start; and
backend rejection/no automatic retry/sign-out clearing. Affected page/test
format and analyze clean (25.5 s). Recovery presentation APK built (11.1 s),
copied without replacing the previous named APK, package metadata/hash checked:
app-presentation-ble-recovery-debug.apk, 166606289 bytes, SHA256
4e67c479e2715ff1a311cd02dd2d85ecab78004d0ffe102b5cadbe63bc870e0e.
No unchanged suites/backend test or firmware rebuild. Real phone recovery/BLE
first-packet/location readiness remain pending; previous fake-model and physical
capture evidence stay separate. No agent device/credential/provider operation,
emulator mutation, saved-data reset, direct job rewrite or APK install.

Next manual step: install the recovery APK with -r, retain CMD 1/3/4, open
Patient, normal Prepare/Check preparation to reveal the inactive message, then
explicit Prepare next demo session once. Wait for BLE sensor/Worker delivery
fake before Start monitoring. Backend and worker code unchanged; no restart
needed for this UI fix. Guide: [BLE_PATIENT_PHONE_REHEARSAL.md](BLE_PATIENT_PHONE_REHEARSAL.md).

## Implemented behavior and boundary

The presentation **Patient monitoring** entry now requires an existing real
Firebase Patient login and server-confirmed active live profile. It has a
separate named Firebase app/Auth session, `efrps-patient-monitoring`, using
the same development project. Caretaker retains the default session; the latest
APK gives Hospital/Admin its own `efrps-hospital-access` session as well.
Patient login/sign-out therefore does not switch the caretaker
account or run the caretaker enrollment cleanup controller. The Patient
session has no FCM messaging/enrollment controller. This supports the intended
single-phone rehearsal without weakening caretaker sign-out cleanup.

The bearer-only `/v1/patient-monitoring` endpoint shares 18275 with Hospital/
Admin when its launcher uses **--all-runs**. It verifies the real Firebase
token, then checks the matching local active Patient/Caretaker profiles,
`patientLinkState/{uid}`, the exact active `relationships/{linkId}`, and the
patient's current `patientMonitoringBindings/{uid}`. Pending unlink remains
authorized until the existing relationship actually ends. The caller cannot
choose a patient, caretaker, actor, link or arbitrary run, or trigger a fall.
Session metadata shows only the verified patient's own linked caretaker/run.
All subsequent view/location/monitoring updates recheck those authorities.

Roles, relationships, monitoring bindings and incidents are **operator fixtures
in demo-efrps-accounts, Firestore 8280**, not verified production relationship
grants. Live profiles are read by the client; neither this backend nor the
setup tool changes a production profile/link. This does not add production
link creation or patient self-service registration. The latest presentation
UI adds a scoped local request/accept adapter using the existing link model;
see the [account linking runbook](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md).

The prepared synthetic fall now belongs to the actual Patient UID, borrowing
the exact existing local caretaker relationship instead of creating a new
`emu_emergency_...` patient/link. The real fall-response processor publishes
the incident and caretaker alert as before. Hospital routing, push and family
email share its incident ID. `patients/{uid}/hospitalIncidentRuns/{fallId}`
provides a validated fixed lookup for caretaker hospital-status reads without
scanning or assuming a synthetic patient prefix. Hospital inbox/open also
resolve the validated saved owner. Existing synthetic/recorded fixture modes
remain available.

The current-run binding is replaced only by an explicit operator preparation;
old incidents, mappings and relationships are preserved. Existing conflicting
roles/links are refused rather than overwritten. Account-owned preparation now
uses the saved family email without replacing it; an explicit conflicting
operator-supplied recipient still refuses before creating an incident.
Guarded mutations condition on account,
link-state, relationship and binding versions, updating only authority fields
so timestamp metadata is preserved. A post-commit access loss can hide the
response; it does not undo the committed write.

The Android foreground service obtains short-lived tokens directly from the
named Patient Firebase session on its worker thread, never from an intent,
file, log or Dart token handoff. It uses only the fixed authenticated endpoint
for account-bound monitoring, checks owner/project/role and run on responses,
caps responses, and stops on account change or HTTP 401/403/409. Patient
sign-out requests an owner-scoped native stop; a failed access refresh cannot
stop a different owner's service. SDK usage follows the official
[FirebaseUser token API](https://firebase.google.com/docs/reference/android/com/google/firebase/auth/FirebaseUser)
and [bounded Tasks.await](https://developers.google.com/android/reference/com/google/android/gms/tasks/Tasks).
Direct native Firebase Auth compilation uses the same BoM 34.19.0 already
selected by the locked firebase_core 4.15.0 plugin, with no SDK upgrade.

Account/profile/tab/lifecycle changes clear protected Patient screens. Merely
returning to the menu or locking the phone preserves its bounded native
monitoring session. Location is still required before readiness; later loss
pauses hospital offers, while the shared delivery worker can continue caretaker/
family attempts. Fresh location recovery routes the same incident. Monitoring
is still a three-minute demo with an operator-triggered synthetic fall and
existing five-minute delivery policy, not continuous hardware fall detection.

The older unauthenticated 18274 operator fixture is preserved for shared
processing/routing/delivery. It can access the selected local demo run and must
not be exposed as a secure patient/public API. Authentication on 18275 does
not secure raw emulator/operator access. No hardware, IAM, billing, deployment,
Firestore rules or production writes were changed.

## Focused evidence

Seven new Python fake checks passed across focused runs: missing-only setup
and metadata/conflict preservation; owner/link/run selection and spoof denial;
one real-UID synthetic incident across fake FCM, fake family email, registered
hospital routing and caretaker response projection; Location OFF/recovery;
atomic link-revocation denial; late role change/relink denial; bearer routing;
and early family-contact conflict refusal. The integration patches sockets
out and uses temporary processor journals plus in-memory storage. An initial
sandbox-only atomic temporary-file replacement failure was resolved by rerunning
the offline check with scoped execution permission; it was not an emulator or
application failure. Twenty affected Hospital/Admin/shared compatibility checks
and two legacy caretaker projection checks also passed. These are 29 distinct
Python checks, not real provider receipts or live Firebase observations.

Fourteen focused mocked Flutter checks passed across the affected client/widget
and presentation files. Four new checks cover the Patient endpoint/role gate,
exact linked caretaker/run and native owner arguments, revoked/late access
clearing, and Patient sign-out preserving a separate fake caretaker session.
The affected presentation check now blocks a caretaker from using the Patient
role. The owner-scoped native stop argument check was rerun alone after its
refinement and passed. Named Firebase SDK persistence and physical locked-phone
authorization are still manual-test boundaries, not proven by fake controllers.
Scoped Dart analysis is clean.

The initial Android build exposed missing direct native Firebase SDK compile
references. Adding the already-selected native Firebase Auth dependency fixed
that build; the updated presentation APK built and offline aapt confirmed
`com.example.efrps_mobile`, MainActivity, debug, min SDK 24 and target SDK 36.
Named APK: `frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256: `3724b3b898ceed0b41f8ba4a5994ea28dae4711ce9107d22b962e718f6f52274`.
It was not installed or phone-tested by the agent. Generated APKs, manifests,
processor state, credentials and emulator exports are excluded from Git.

## Manual setup when tests resume

Reuse saved 8280 data, existing test accounts and the Auth-reader key. Keep
other running services. No extra backend port or Auth key is needed. Identify
the real Patient Auth UID and its active live Patient profile first; do not
guess an account's role from an email or create/delete old users automatically.
Do not share a password. The local helper below is an explicitly labelled
operator link fixture, not production relationship verification.

In the free operator CMD, replace `EXISTING_PATIENT_UID` before running:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_PYTHON=C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
set "EFRPS_PATIENT_UID=EXISTING_PATIENT_UID"
set "EFRPS_CARETAKER_UID=bWjyfEbwrdUZcqE7Rm1831NcXA12"
"%EFRPS_PYTHON%" -m ai.verification.setup_patient_monitoring --create-missing-emulator-link --patient-uid "%EFRPS_PATIENT_UID%" --caretaker-uid "%EFRPS_CARETAKER_UID%" --link-id "rel_monitoring_%EFRPS_PATIENT_UID%"
```

Expect `patient_link_setup=created_missing` or `left_existing`. A conflicting
existing relationship refuses; do not delete/reset it. If using an existing
local relationship, retain its real local link ID instead of the illustrative
`rel_monitoring_...` value. Preparation derives its caretaker from saved state:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.shared_emergency_demo --prepare-patient-monitoring --patient-uid "%EFRPS_PATIENT_UID%"
```

In the latest APK, save/enable a controlled test inbox under **Patient
monitoring → Family email contact** before a family-delivery rehearsal.
Account-owned preparation no longer prompts for an inbox or creates/enables
that contact. Missing/disabled email does not block monitoring or hospital/
caretaker flow; the email attempt refuses without initializing its transport.
Record the printed new `run_id` and `incident_id`. Monitoring preparation does
not require an active caretaker registration, but live push still does. Before
a live rehearsal verify/enroll Caretaker once; **do not sign out of Caretaker
to log Patient in**. Patient now has its own login. Never start fake and live
delivery workers for the same run or retry a recorded/uncertain send.

Restart only the identified 18275 backend with its existing external key:

```cmd
set "FIREBASE_AUTH_EMULATOR_HOST="
"%EFRPS_PYTHON%" -m ai.verification.serve_authenticated_hospital --real-auth --all-runs --auth-credentials "C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json"
```

In another operator window use the fresh run ID for the existing 18274 shared
worker (`--serve-auto-fake --run NEW_RUN_ID` for mocked sends). Real delivery
remains the separate explicit `--serve-auto` opt-in with the existing FCM key
and hidden interactive Gmail password; this milestone does not execute it.
The existing `--trigger-monitoring`, `--inspect-monitoring` and `--inspect-auto`
commands accept the same new run ID. Keep 18275 and 18274 running; the latter
is still the trusted operator worker, not the phone's Patient API.

Install the new named APK manually, keep the 18275 and caretaker 18273 reverse
mappings, and open **Patient monitoring**. Sign in with the Patient account;
confirm its UID and linked caretaker. Start monitoring with Location ON, lock
the phone and trigger the synthetic fall from the operator CMD. Compare the
one incident across patient/caretaker/family/hospital; a missing location must
pause hospital routing and recovery must keep the ID. Patient sign-out should
stop its service while the Caretaker account stays signed in. These physical
checks, production relationship verification, hospital background push and
hardware remain pending; no new manual result is claimed by this checkpoint.

## Patient account/profile setup evidence — 2026-11-10

After reporting a forgotten password for an older Patient account, the user
supplied new Auth UID `z85trbZrttQTJX1PVNjvM556r2m1` during manual test-account
setup. Account creation/UID are user-reported. The subsequent screenshot shows
the saved live Firestore `users/{uid}` profile with displayName **EFRPS Demo
Patient**, email **efrps.pk+patient@gmail.com**, role **patient**, status
**active**, and both createdAt/updatedAt displayed as November 10, 2026 at
5:50:56 PM UTC+5. These fields and timestamp display are screenshot-supported.
No password or credential contents were received or read.

This establishes profile setup, not successful Patient sign-in, named-session
independence on the physical phone, local caretaker-link provisioning or a
new monitored incident. Next create only the missing local role/link fixture
for this UID and the existing caretaker, prepare a fresh account-owned run,
then perform the short manual login/monitoring check. Existing accounts are
preserved; no deletion or password reset is reported as performed.

This documentation-only checkpoint reuses the implementation's focused fake
checks, clean analysis and built APK. No unchanged test/build was repeated;
the agent did not access credentials, call real Auth/providers, install an
APK, change running services or mutate emulator/production data. Saved state
and unrelated local work remain preserved. Hardware stays paused.

## Patient access and USB mapping recovery — 2026-11-10

The user-pasted helper output reported `patient_link_setup=created_missing`
on local Firestore 8280, explicitly labelling operator role/link fixtures.
Their fresh account-owned preparation reported run
`8fe5b16932f94601b78ba9c140a59a42` and incident
`527377106318b9be5c69889c584f0b69165553f8db870b9cc0aee13da7a3e7af`.
They reported installing the APK, 18275 `--all-runs` readiness, and 18274
automatic live-worker readiness. These startup outputs are not sends/receipts.
The user also reported the caretaker's server generation 6 active before
the Patient access check; continued caretaker enrollment after Patient login
has not yet been independently inspected.

The initial screenshot showed the generic Patient access error. Agent checks
found the local Patient/Caretaker profiles active and exact link/run binding
valid. A write-blocked business-logic diagnostic against those local records
returned 200 with an injected fake identity; it did not verify real Auth.
An unauthenticated local Patient HTTP probe separately returned expected 401.
ADB inspection found no reverse mappings. The user then confirmed disconnecting
USB, including after the first repair. The agent restored only the missing
18275/18273 mappings using `--no-rebind`, verified them, and repeated that
restoration after the reported second disconnect. No phone UI was automated.

The subsequent phone screenshot shows Patient UID
`z85trbZrttQTJX1PVNjvM556r2m1`, signed-in name **EFRPS Demo Patient**, linked
caretaker UID `bWjyfEbwrdUZcqE7Rm1831NcXA12`, exact
`rel_monitoring_z85trbZrttQTJX1PVNjvM556r2m1`, and the matching incident above.
It shows **Waiting for monitoring to start**, location pending/unavailable,
hospital unassigned and no saved response. This is screenshot-supported
physical-device access/display evidence; it does not establish locked-phone
token refresh/location capture or a new provider receipt/assignment. The
reused workflow's inner Hospital/Admin heading remains a cosmetic label in
this screenshot, not evidence that Patient acquired that role.

A read-only local alert timestamp check confirmed this run's five-minute
delivery window expired during troubleshooting. Do not trigger/retry its
live delivery. Next stop only its known 18274 worker, prepare a fresh run,
start the explicit worker for that new ID, reload Patient access and perform
the short locked-phone rehearsal with USB connected. Existing incidents and
saved state are preserved. No code changed, suite reran or APK rebuilt for
this documentation checkpoint; prior focused evidence is reused. No agent
credential read, real Auth/OAuth request, provider send or emulator write
occurred. Hardware remains paused.

## Account-owned locked-phone rehearsal boundary — 2026-11-10

The user prepared run `d770a7a40eaf40848d635a4c6cc2315a`, incident
`cbb8c19ce702c0ed41b5357f6a9c5d901cd1c204c4c605a7e609b99c79fbc2a1`,
and pasted explicit automatic live-worker readiness. Their inspector output
showed `monitoringStatus=triggered`, `monitoringLocationSource=locked_phone`,
`locationStatus=captured`, an assigned registered hospital, available health
and an unexpired monitoring session. This is user-pasted physical-device/
emulator evidence for account-owned locked-phone capture and initial routing.

Agent read-only emulator queries separately showed push/email attempts both
`accepted`, `delivery=live`. Receipt in the phone/inbox was not confirmed for
this run and must not be inferred from provider acceptance. Routing initially
included an approved/active **Approval Test Hospital** without a test-account
binding. It timed out, then A and B also timed out during manual verification.
The later read-only snapshot showed `assignedHospital=None`, all three in
`noResponse`, no acknowledgement and captured location. Empty Hospital A/B
assigned lists are consistent with those expired offers; no permission bypass,
manual reassignment or timeout reset was performed. This run did not verify
an authenticated hospital acknowledgement for the real-UID incident.

The user subsequently reported deactivating **Approval Test Hospital** through
Admin, seeing **Approved and inactive**, and leaving A/B active. That correction
is user-reported, not an additional agent verification. They explicitly stopped
further manual tests to prioritize development. No replacement run/send is
requested in this checkpoint. Existing fake checks and build evidence are
reused without rerunning unchanged suites or rebuilding. Hardware stays paused;
running services, prior incidents, saved state and unrelated work are preserved.

Next development boundary: give Hospital/Admin its own login session so the
hospital can be prepared before the next fall without switching the caretaker
identity; correct the reused Patient heading. This does not change response
windows, server role/assignment authority or the pending manual evidence.

## Independent role login follow-up — 2026-11-10

The planned Hospital/Admin isolation is implemented in the new presentation
APK. Patient's app name/session and native owner binding are preserved while
shared read-only account bootstrap moves to `DemoAccountSession`. Hospital/
Admin now uses a different named app from both Patient and Caretaker, allowing
pre-login without switching the caregiver identity during the response window.
The Patient workflow's reused Hospital/Admin heading is corrected. Five focused
mocked checks passed; affected analysis is clean and the APK built. Backend
evidence is reused and no manual rehearsal was repeated. Current APK hash and
one-time login migration are in the [Hospital/Admin record](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md#independent-hospitaladmin-login--2026-11-10).
Patient recent-emergency history is the next planned boundary, not completed
by this follow-up. Hardware remains paused.

## Patient recent emergency history — 2026-11-10

Patient monitoring now offers **Recent emergencies** whenever the signed-in
account has an active Patient profile, including when no current monitoring
run is available. Reopening the app reloads the account's saved emergencies
from the backend; opening a row fetches its exact incident and saved hospital
response. Details include the assigned hospital, latest hospital-reported
response/time and dispatch-reported timestamp. These are saved reports, not
confirmation of ambulance arrival. A later monitoring run or caretaker relink
does not remove the Patient's access to their own historical incidents.

The existing fixed bearer endpoint `/v1/patient-monitoring` on 18275 adds exact
`recent` and `read_history` actions. The verified UID chooses the owner path;
clients cannot supply another owner, caretaker, actor or run. Each read checks
the active local Patient profile, validated published completed emergency,
matching incident/run mapping and observed document versions. Prepared but
untriggered monitoring fixtures are excluded. No current caretaker link or
monitoring binding is needed for owner history; those checks remain required
for starting/current monitoring. Roles/incidents are still local operator
fixtures, not production Firestore role/link authorization.

History is read-only: it does not execute the hospital workflow, advance an
offer, renew an incident, start monitoring, request location or send alerts.
The existing whitelisted hospital-response projection excludes location and
contact data. The query reads at most 20 completed workflow candidates from
the authenticated Patient's own collection, newest first; validation can
produce fewer than 20 rows. This is a bounded recent list, not a paginated
full archive. Saved details recheck every five seconds without hiding during
a pending refresh, and clear on failed validation/access. Account, lifecycle,
menu and request-generation fences reject late replies. No clinical snapshot
is persisted on the device by this screen.

Focused automated/mocked evidence:

- Six new Python checks passed: reopening with a replaced/inactive monitoring
  binding and removed link, exact saved dispatch and data minimization, wrong
  owner/role/disabled account, hidden untriggered fixtures and mismatched
  mapping, late profile/run mutation, and bounded owner-specific query shape.
  The restart test recreates the backend service over saved fake storage and
  blocks writes; it is not a physical device or live Auth check.
- Two affected existing Python checks passed for exact Patient/link selection
  and a real processor incident reaching fake push/email/hospital response.
- Four selected mocked Flutter checks passed: three new history cases cover
  widget recreation/reopening saved dispatch without a current run, late reply
  after sign-out, and wrong-owner refresh clearing details. The fourth reuses
  the affected Patient/native-owner regression. Scoped Dart analysis is clean.
- Separately, a write-blocked read against the existing local 8280 emulator
  returned one visible owner history row; reading it matched owner and incident
  and returned saved routing `no_hospital_accepted`. This checks the real local
  nested query/projection, not bearer verification, phone receipt or successful
  hospital acknowledgement. Existing live rehearsal limitations above remain.

The presentation debug APK was built and checked offline. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`;
SHA-256 `fd2f670a9da9770c08e8036a3889989f406efffeecc89618d58029142bb419f3`.
It is generated/ignored and not committed. No new history phone installation,
restart check or real-login history check was performed; manual rehearsals
remain paused at the user's request. No agent credential read, real Auth/OAuth
request, provider send or emulator/production write occurred. Running services,
saved emulator state and unrelated local changes were preserved. Hardware
stays paused.

When manual checks resume, restart only the identified existing 18275
`serve_authenticated_hospital --real-auth --all-runs` backend with its usual
external credential path and retain its ADB mapping. No extra port, prepared
run or FCM/email send is required for history. In the new APK sign in to
Patient, open **Recent emergencies**, select a saved case, then close/reopen
the app and select it again; compare incident ID, hospital response and exact
dispatch timestamp where present. An old timed-out case may correctly show
no hospital accepted. Do not replay or retry delivery for an expired case.

Next planned development boundary: let the Patient manage their family email
contact in the app, validate it on the backend and use that saved destination
for family alerts, reducing per-run operator inbox entry. That integration is
not part of this history checkpoint.

## Patient-managed family email — 2026-11-10

The new **Family email contact** entry lets an authenticated active Patient
load, save/edit and enable/disable their single primary family email. It is
available without a prepared monitoring run or caretaker link. Backend actions
`family_contact` and `save_family_contact` use the existing bearer-only 18275
Patient endpoint; the verified UID selects the path, never a client owner.
The destination is the same local `users/{uid}/familyEmailContacts/primary`
record already consumed by family delivery, not a new parallel contact store.

The backend validates one email, rejects header/list injection and non-boolean
enabled values, and conditions a save on the loaded contact revision plus
the active Patient profile version in the same atomic batch. The profile's
other fields/metadata are preserved. A stale editor gets 409; the UI requires
reload before another save after conflict/uncertain failure. Invalid address
input stays editable. A save does not send mail or reset any delivery attempt.
Account/lifecycle/menu generation fences discard late contact replies; the
screen does not persist the address locally. Backend settings remain emulator
data; this adds neither production contact writes nor production role grants.

`shared_emergency_demo --prepare-patient-monitoring --patient-uid ...` now
prepares without an inbox prompt and leaves the saved contact/opt-out intact.
The worker resolves the latest enabled saved address immediately before its
existing fresh-incident, claim-once send path and rechecks after claiming.
Absent/disabled email blocks only that email attempt; monitoring, caretaker
push and hospital routing retain their independent eligibility rules. A
refused/cancelled/uncertain attempt stays reserved; later saving/enabling a
contact does not retry it. Synthetic-patient modes still ask for a controlled
test inbox; explicit fixture-recipient conflict protection remains available.

Focused automated evidence: six new offline Python checks and three directly
affected regressions passed. They cover settings after service recreation,
profile metadata, stale editor denial, invalid/injected inputs, owner/role and
revoked identity, atomic role-revocation denial, actual processor incident
delivery to the edited saved address through a fake sender, replay refusal,
opt-out preservation, no inbox prompt, and opt-out racing a delivery claim.
The initial restricted-sandbox processor temp-file rename failed; the same
offline checks passed with scoped execution permission. No live provider or
saved emulator data was involved in those checks.

Five selected mocked Flutter checks passed across focused runs: three new
cases cover save/opt-out/reopen, late save after sign-out, and invalid input/
conflict reload; two affected cases cover history reopening and native Patient
owner binding. A compact wrapping menu fixed the initially off-screen Start
monitoring regression. The final three contact checks were rerun after the
invalid-input UX adjustment; scoped Dart analysis is clean. The presentation
APK was rebuilt for the final UI. Its hash and the physical-test boundary are
recorded in the [family email runbook](FAMILY_EMAIL_ALERT_DEMO.md#patient-owned-contact-settings--2026-11-10).

No new phone or live emulator contact-save/receipt result is claimed. No
agent credential access, real Auth/OAuth, email/FCM send, installation or
emulator/production write occurred. Services, prior incidents, saved emulator
state and unrelated changes were preserved; hardware remains paused.

Next planned boundary: connect Patient–Caretaker request/accept linking to
this presentation monitoring flow, starting with concise emulator/fake
authorization checks so normal setup needs fewer operator link fixtures.
That linking work has not started in this checkpoint.

## App-managed local link approval — 2026-11-10

Patient can now send a request to a shared Caretaker UID under **My caretaker
link**; **Caretaker alerts → Patient link requests** lets only that addressed
Caretaker accept/reject it. Both use the existing 18275 bearer listener in
`--all-runs` mode, with no new port or SDK login. A server-generated request,
Patient state and active relationship are atomically bound; pending cannot
authorize monitoring. For the new `rel_applink_...` namespace, `patient_link`
also requires its exact accepted source request and joins its version to
monitoring mutation guards. Approval/state/profile changes deny access.
Authority-field masks preserve request timestamp types during those guards.

Existing operator links remain valid under their earlier explicit demo policy
and are not overwritten or presented as newly accepted production links. A
currently linked Patient cannot send a replacement request in this slice.
For a free/new Patient a profile-only missing fixture mode avoids creating an
operator link. Shared preparation labels app-approved local links separately,
still explicitly denying production link verification. Prepared runs, login,
location and provider eligibility requirements remain unchanged.

Seven new plus two affected Python fake checks and eight selected mocked
Flutter/navigation checks passed across focused runs. Scoped analysis is clean
and the new presentation APK built. No new phone acceptance/restart or live
provider result is claimed; services/data/unrelated work and hardware pause
are preserved. The [canonical linking record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md)
has the exact artifact hash, manual setup limits and next planned unlink/
approval-revocation boundary. No manual test is requested by this checkpoint.

## Unlink approval and retained Patient history — 2026-11-10

Patient **My caretaker link → Request unlink** now submits an exact-current-
link request. The current Caretaker can approve/reject from its request screen.
Pending/rejected unlink retains link authorization; approval atomically ends
the relationship, clears Patient link state and disables only the matching
monitoring binding. Subsequent authenticated monitoring calls deny access;
the existing native service stops on its next authority-denial response.
There is no new device-stop push or measured physical stop latency.

The Patient remains an active account and can open their own **Recent
emergencies** without that link or binding. A new fake processor integration
verified saved incident ID, hospital response and dispatch timestamp before/
after approval and compared clinical records/mapping/hospital run unchanged.
An old unlink approval cannot clear a later relationship or monitoring binding.
Existing operator links can use this explicit user request/approval path too;
no current saved relationship was silently modified during development.

Eight focused Python fake checks and six selected mocked Flutter checks passed
across focused runs; scoped analysis is clean and the APK built. Phone/live
unlink, native stop timing and physical history reopening remain untested.
The [unlink record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#patient-unlink-request-and-caretaker-decision--2026-11-10)
contains the new artifact hash and optional later steps. Services, saved
emulator data and unrelated changes are preserved; hardware remains paused.
Next planned work is the Caretaker's authorized active linked-Patients list.

## Caretaker linked-Patient roster — 2026-11-10

The Caretaker request screen now includes a bounded active linked-Patients
list. It reuses exact current link/Patient state/active-profile verification,
including accepted app-link approval. Acceptance adds the Patient; pending
unlink retains the row; approval removes it. The list itself grants no
monitoring or clinical-record access. An active foreground screen refreshes
every 15 seconds without clearing valid rows while its read is pending, and
clears them on failed authorization/validation or account/lifecycle changes.

Seven focused Python fake checks and five selected mocked Flutter checks
passed; scoped analysis is clean and the APK built. The affected unlink
integration still verifies preserved Patient history and saved hospital
dispatch alongside monitoring denial. No new physical roster/refresh or live
Auth result is claimed. The [roster record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#caretaker-active-linked-patients--2026-11-10)
has exact scope, candidate limits and artifact hash. Existing services/data
and unrelated work remain preserved; hardware stays paused. Next planned
work is linked-Patient selection with fresh incident/history access checks.

## Caretaker selected-Patient history — 2026-11-10

Caregiver can now select **Open Patient emergencies** from a verified linked
Patient row and read that exact link's recent completed incidents and saved
hospital response/dispatch timestamp. Each list/detail read verifies current
profiles, relationship/state and app approval before and after reading. An
incident also requires its original validated alert under the same link;
relinking does not transfer prior-link history, even for the same Caretaker.
Unlink approval revokes Caretaker reads while Patient's own history remains.

The existing history UI/projections are reused with a Caretaker credential and
selected Patient/link binding through the 18275 link API. Foreground list/
detail refresh checks every five seconds without hiding content while pending;
access/validation failure clears clinical history. It adds no write, send,
monitoring start or location display. The latest 20 Patient workflow candidates
are filtered; this is not a full archive. Patient-mode reads/credentials remain
unchanged.

Seven focused Python fake and six selected mocked Flutter checks passed;
scoped analysis is clean and the new APK built. No live selected-history or
phone result is claimed. See the [selected-history record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#selected-linked-patient-emergency-history--2026-11-10)
for scope, artifact hash and optional later steps. Services/state/unrelated
changes were preserved and hardware remains paused. Next planned work is
name-based Caretaker directory search for Patient setup.

## Caretaker discovery by name and email — 2026-11-10

Patient **My caretaker link** now searches a name prefix and lists each
published Caretaker's name plus account email before selection/request. No
manual UID entry is needed. Caretaker explicitly publishes their own name/
email through **Patient link requests → Publish name and email**; the backend
matches the email to the verified token and writes only the local directory.
Search checks active profiles, limits results to 20 and guards selected-entry
revision when sending. Hidden/changed selections require another search.
Publication/hiding does not approve/end a link or grant monitoring authority.
Existing accepted-link and original-link history checks remain in effect.

Nine focused Python checks and six selected mocked Flutter checks passed;
scoped Dart analysis is clean and the paired presentation APK built once.
The [canonical search record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#patient-caretaker-nameemail-search--2026-11-10)
records the artifact hash, owner opt-in, local-only email projection, tests and
pending manual steps. No live publication/search/acceptance or phone result is
claimed. Hardware and saved services/state remain preserved. Next planned
work is a short manual search → exact-account acceptance → monitoring-access
rehearsal when manual checks resume, without replacing an existing good link.

## App-prepared monitoring sessions — 2026-11-11

Patient can now use **Prepare monitoring session** instead of running
`--prepare-patient-monitoring` for each new app-managed session. The existing
18275 bearer endpoint accepts exact `prepare_session` and read-only
`preparation_status` actions; it derives Patient/Caretaker/link from verified
identity and the current active relationship, including the exact accepted
source request for app-managed links. No client owner, actor, Caretaker,
destination, run allocator or fall-trigger grant is accepted.

Preparation reserves a durable `patientSessionPreparations/{patientUid}` job
with a server-generated run ID. Atomic create/version and authority guards
make repeated or overlapping requests reuse the winning job; retries across
changed approval contents are denied. Ordinary repeated preparation never
creates another run. Existing metadata and historical records are retained.
Queueing alone does not create an incident or promise monitoring readiness.

### Long-running local worker and readiness

The new explicit `ai.verification.patient_session_worker` process discovers
at most 20 Patient job documents, ordered by document name. It needs no new
HTTP port. It claims each queued job before executing the existing real
processor with synthetic demo input, saved family contact settings and the
approved exact link. It creates the usual local journal/manifest, hospital
workflow, incident mapping and active binding, tagged `appPrepared`. It
checks the prior binding snapshot rather than replacing a concurrently
changed binding. Source link/profile guards cover preparation mutations.
The existing CLI/manual runs remain compatible and are not automatically
claimed or converted.

The worker loads the existing automatic dispatch worker before publishing
`ready`, then advances routing/automatic dispatch and renews its run-bound
heartbeat every two-second loop. A competing worker cannot take a fresh
lease; a restarted compatible worker may attach to an already prepared run
after its heartbeat expires, preserving run/incident and existing attempts.
No second preparation is performed. Only explicit `fake` or `live` delivery
is supported, and a saved run cannot change between those modes. The UI
shows **Worker delivery: fake/live** and the session run ID for operator
release/inspection. Fake acceptance is not real delivery or receipt.

For app-prepared runs, authenticated session/view/location/monitoring calls
require a matching ready job with a heartbeat no older than 15 seconds.
Stale/missing worker readiness returns 409 and cannot mark monitoring ready;
the existing UI/native denial handling clears/stops the selected session on
its next check. This is a bounded liveness check, not instantaneous failure
detection. Worker stalls, including slow provider I/O, can expire readiness;
physical stop timing is not measured. Legacy operator-created runs keep their
earlier behavior. Current Android location permission/fix is still required
for initial **Start monitoring**. Location loss during monitoring continues
the established Caretaker/family flow and pauses hospital assignment.

The app disables preparation controls while awaiting a response, discards
late replies across account/menu/lifecycle changes, and polls only
`preparation_status` every three seconds while pending and foregrounded.
It opens the monitoring controls only after a validated worker-ready reply
and a fresh authorized `session` read. Failed or uncertain responses never
automatically repeat a preparation mutation. **Check session preparation**
can recover the result of a lost HTTP response without creating a new run.
On reopening, the normal session read reuses a ready saved binding.

After the selected session expires or has a saved dispatch report, reopening
Patient monitoring refreshes its status and shows **Prepare next demo session**.
It sends the exact previous run ID using
`prepare_next_session`. The backend verifies that selected run/binding/link
and permits rotation only after the three-minute monitoring session expires
or dispatch is reported. A stale repeat cannot rotate its successor; it
returns 409. The old workflow/clinical records remain in history, and a new
binding is published only during successful new preparation. A pending or
unresolved active session is not silently replaced by a normal repeated tap.

Preparation still preconstructs a synthetic processor case in the local demo;
it does not detect a physical fall, release it, acquire GPS or send providers.
Prepared waiting/ready cases remain hidden from recent-emergency history.
Fall release is still the explicit operator `--trigger-monitoring` command.
After release, the dynamic worker reuses the existing per-channel durable
single-attempt guards and saved destination/enrollment checks. Publication,
provider acceptance and actual receipt remain separate evidence categories.

### Startup and optional later manual rehearsal

Keep saved Firestore 8280, Caretaker backend 18273 and the identified 18275
`serve_authenticated_hospital --real-auth --all-runs` listener. Restart only
18275 when using the paired APK. Preserve the existing services/export; the
agent has not restarted them. App-managed sessions use 18275, so they do not
need a newly prepared per-run 18274 server. Existing 18274/manual runs remain
separate and untouched. Install the paired APK and retain its ADB mappings.

In a free CMD, start the fake session worker once:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.patient_session_worker --fake-delivery
```

Expected startup: `patient_session_worker_ready delivery=fake` followed by
local-emulator/synthetic-only labels. In Patient, use **Prepare monitoring
session** (or **Prepare next demo session** for an expired selected old run).
Repeated normal preparation must reuse the run. Worker pending must not show
monitoring ready. Once connected, check **Worker delivery: fake**, start
monitoring with location allowed, then lock the phone. Read the run ID from
the Patient screen and release that run from the existing free operator CMD:

```cmd
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.shared_emergency_demo --trigger-monitoring --run "RUN_ID_FROM_PATIENT_SCREEN"
```

This fake worker never sends real FCM/email. Optional worker-loss check:
stop only this identified worker, wait more than 15 seconds, then check the
session; it must not authorize new readiness. Restart the same fake worker
and check preparation/session again; the same prepared run should resume.
These are pending manual steps, not performed emulator/phone results.

A later explicitly authorized live rehearsal uses the same worker command
with `--real-delivery --fcm-credentials "C:\Users\muham\.efrps-secrets\efrps-development-fcm.json"`
instead of `--fake-delivery`. It prompts for sender/App Password once with
hidden password input. Stop only an identified fake session worker before
selecting a new live session: existing fake runs cannot be upgraded to live.
Use a fresh queued session and verify real enrollment/saved enabled family
contact before release. Credentials remain external and are never saved by
the app/job. No live worker or send was started for this milestone.

### Focused evidence, artifact and limits

Six new offline Python checks and two affected legacy identity/link/shared
flow checks passed across focused runs. Tests use blocked sockets, fake
identity/storage/transports and temporary processor journals. They cover
overlapping/repeated tap reuse, exact accepted approval, role/owner injection
denial, approval revocation racing reservation, absent/stale worker refusal,
restart takeover without duplication, explicit expired-session renewal with
old records unchanged, and uncertain preparation not being repeated. The
managed case is absent from history before release and readable afterward;
fake push/email each receive the same incident once. The adapter's bounded
fixed-root query rejects foreign resources. These are not live emulator,
Firebase Auth, physical location, delivery or receipt checks.

Three new mocked Flutter tests plus three affected Patient native-start,
revocation and history checks passed across focused runs. They cover pending
readiness without start controls, double-tap suppression, transition through
the actual managed reply/fake label, denied preparation and discarded late
response after sign-out. Scoped Dart analysis is clean. The named presentation
debug APK built once and package metadata was checked offline:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `bbb57208ac11e427c90a80685ce4806400560a5d1fc78f97f6e202804308ebba`.

No new installation, live app preparation, worker restart, locked-phone check
or provider receipt is claimed. No agent credential read, real Auth/OAuth,
FCM/email send, emulator/production write, export/reset, billing/IAM change or
service restart occurred. Generated APKs, manifests and exports are excluded
from the checkpoint; unrelated changes and hardware pause are preserved.

Crash recovery is deliberately conservative: a failed or interrupted
`preparing` job is not regenerated automatically because processor/journal
writes may be partially complete. It remains not ready and requires operator
inspection. There is no repair/delete endpoint, automatic provider retry,
unbounded/fair production queue, approved production timing policy or
hardware inference in this milestone. Historical journal files must remain
available for same-run worker resume. Next boundary is a short manual fake
preparation/reuse/worker-loss rehearsal with the paired APK/backend, followed
by a separately authorized fresh live rehearsal.

### Fake session preparation phone result — 2026-11-11

The user reported successful paired APK installation, restarted 18275
`--all-runs` readiness and explicit fake worker startup. The supplied phone
screenshot shows the real Patient account, accepted app-link selector,
**Worker delivery: fake**, an available **Start monitoring** button and
**Waiting for monitoring to start**. Its session run is
`47a4726add124f12907a7d2e433d6bac`; the incident is
`96b9ec4db3550765c67060bab6a5a2d030971c887738f8f6c6f2d81d78202797`.
This screenshot supports the initial prepared-session display, not started
monitoring, a GPS fix, fall release or provider receipt.

The subsequent results are user-reported manual evidence, without additional
screenshots or agent-observed emulator/phone reads:

- Returning to the menu and reopening Patient monitoring retained the same
  run and incident ID.
- After stopping only the fake worker and waiting for its lease to expire,
  the expected worker-pending message appeared and Start monitoring was absent.
- Restarting the fake worker restored the same run/incident, the fake delivery
  label and Start monitoring, without another preparation mutation.

The user then closed these checks and requested further software work. This
completes the instructed fake preparation/reopen/worker-loss/recovery rehearsal.
It does not add physical double-tap/concurrent-request evidence (those remain
mocked), current-location readiness, locked-phone fall, fake provider attempts,
new real FCM/email receipt or hardware evidence. The agent did not operate
the phone, read credentials, restart services, write the emulator or send
providers. Hardware remains paused; existing automated evidence and the APK
hash above are reused without rerunning unchanged checks or rebuilding.

Next software boundary: distinguish backend/USB connection failure from a
denied link or an unready worker, and recover using bounded foreground reads
without automatically repeating preparation mutations or restoring stale
account data. A lost connection should not tell the Patient that their link
is necessarily missing.

### Patient connection recovery — 2026-11-11

Patient session lookup/preparation now distinguishes unavailable service from
denied access and unready session. A 5xx/unavailable-client failure shows
**Monitoring service unavailable**, with phone connection/backend guidance;
it does not imply that an approved link was removed. A session 401 points to
sign-in verification; 409 points to session preparation/worker readiness.
403 keeps the existing access/link guidance. A service failure may also be a
server authentication/dependency failure; this UI does not claim it diagnosed
the USB cable or a particular missing port.

After service unavailability, the active foreground Patient screen makes at
most three automatic saved-status requests on its existing three-second timer,
one at a time. Exhaustion leaves manual status-check controls available. A
fresh account/menu/lifecycle entry is a new check; inactive/background or
signed-out screens cannot continue the old recovery or display a late reply.
No authorized details are reconstructed from a cached result. Successful
session validation clears the recovery message and pending preparation poll.
Recovery opens existing controls, but does not automatically start Android
monitoring or acquire a new location.

An uncertain `prepare_session` / `prepare_next_session` response recovers with
`preparation_status`, never by replaying a preparation mutation. Once the
status confirms worker readiness, a fresh `session` authorization is required
before showing details. If no preparation reached the backend, a denied/unready
status stops the automatic recovery; the user can make a deliberate new
preparation request. Healthy worker-pending status retains the earlier
foreground status polling, separately from the bounded failure retries.
401/403/409 do not trigger connection retries or new session allocation.

These are existing read actions, not a new backend repair or send path. The
backend's existing `session` workflow view can still advance automatic hospital
routing as before; this change does not claim all session requests are
storage-write-free. Native/background transport recovery and active child
workflow error handling are unchanged. Existing stop-on-session-failure
behavior remains; no physical native-stop or reconnect timing is claimed.

Four new mocked Flutter tests and three affected preparation/revocation/history
checks passed across focused runs. They verify the three-request retry cap,
manual saved-session recovery after exhaustion, lost preparation reply with
only one preparation write request, late reconnect reply after sign-out, no
retry of denied/unready authority, and retained worker/preparation/history
fences. Scoped analysis is clean. Python/runtime/provider behavior did not
change, so existing evidence was reused without rerunning those suites.

The presentation debug APK built once; its package metadata was checked
offline. Named artifact remains
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `c95abe040f399ae67de5003d6510e1d988c41b778d4d6c3ebe364bf4580b5c5d`.
The earlier user-run fake worker rehearsal belongs to the preceding APK;
there is no new installation or physical reconnect result for this change.
No agent credential read, real Auth/OAuth, provider send, emulator write/reset,
service restart or hardware work occurred. Unrelated files, saved data and
running services were preserved; generated artifacts stay outside Git.

Optional later phone check: install the paired APK, retain saved emulator and
fake worker, stop only the identified 18275 backend, then reopen Patient.
Verify service guidance and no readiness, restore that backend, and use a
status read if the automatic budget expired. The same prepared run should
reopen after fresh authorization. Do not prepare another run or send providers
to populate this check. This manual check remains pending and need not block
the next software milestone.

Next planned core boundary: reuse the existing recorded-sensor/model path
with app-prepared sessions under explicit recorded/fake evidence labels,
reducing reliance on manual fall-release commands. Physical sensor integration,
new live delivery, new model validation and hardware remain outside that
planned boundary until separately performed.

## Recorded model event in an app-prepared session — 2026-11-11

An explicit fake-only session-worker mode now connects the existing recorded
SisFall inference to an app-prepared Patient run:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.patient_session_worker --fake-delivery --recorded-replay
```

Startup reports `patient_session_worker_ready delivery=fake` with
`event_source=recorded_sisfall hardware=paused`. This mode is rejected with
live delivery before any credential/provider factory is used. The ordinary
manual-synthetic worker and earlier CLI remain available; their event source
is `manual_synthetic` and they still use explicit operator release. No running
service was restarted or switched by the agent.

The new mode calls the same extracted `infer_recorded_fall` helper as the
existing offline recorded shared demo. It loads the catalogued training trial
`sisfall_F01_SE06_R01_complete` and reuses canonical preprocessing, frozen
TFLite/Flex inference, output bridge and decision engine. Models, thresholds,
dataset selection and preprocessing contracts are unchanged. Missing assets,
incomplete inference, non-real replay evidence, no fall, multiple falls or an
already resolved event refuse preparation; no synthetic event is substituted.
The existing unresolved live UCI/paired-activity gates remain in effect.

Preparation uses the model-produced engine/event in the existing processor
and allocator, then stores `patientSessionReplayEvidence/{runId}`. The
create-only evidence binds the run, Patient, original accepted link, allocated
fall/incident ID and runtime event ID. It includes the existing replay identity
(source SHA, assigned recording clock, catalog/split, model and contract
fingerprints), sample/window counts, initial possible-fall state and explicit
`scripted_call_for_help` response. This is provenance for a local demonstration,
not production identity/role authority or hardware evidence. The expected
exact link is checked again when entering shared preparation, so a same-
Caretaker relink during model inference cannot publish under a new approval.

The usual run-bound worker heartbeat is published only after preparation and
evidence validation. Session lookup adds `eventSource=recorded_sisfall` for
this mode, with fake worker delivery. The paired app validates that combination
and displays **Recorded SisFall replay. Scripted Call for Help; hardware
paused.** Unknown source or recorded-plus-live replies are rejected. Older
manual/legacy reply shapes remain compatible.

### Automatic recorded-event release

Inference occurs during preparation. A prepared case remains hidden from
completed emergency history and sends nothing while waiting for monitoring.
After Android location/start readiness, the worker releases the saved model
event at the first healthy tick at least 10 seconds after `monitoring.readyAt`.
This delay is explicit presentation timing so the operator can lock the
phone; it is not recorded fall-onset alignment, real-time playback or a
production detection/response policy. Existing three-minute session bounds
still apply. No fall-trigger CMD is needed for this recorded mode.

Before release, the worker checks the stored replay/Patient/link/run/incident
binding and matching clinical runtime event. Those observations join the
conditional trigger guards. A mismatched evidence binding or revoked exact
link cannot release the case. The existing trigger operation is idempotent;
later ticks and worker resume do not allocate another incident or infer the
same prepared run again. The dispatcher then uses the existing independent
durable one-attempt channel guards and saved destinations/enrollment checks.
Current post-fall phone location still controls nearest approved hospital
assignment; the recording's coordinates are never treated as Patient GPS.

A restarted recorded worker resumes the saved event and evidence after lease
expiry. It does not replay the input into a new event or replace old evidence
with current model output. The source and delivery modes are fixed for that
run; a manual worker cannot take over/relabel a recorded run, and a recorded
worker does not convert an existing manual run. Missing journal/evidence or
uncertain preparation stays blocked for operator inspection, with no automatic
preparation/provider retry.

### Focused evidence and artifact

Seven distinct focused Python checks passed across focused runs: five new
recorded app-session cases plus two affected manual-session/no-fall checks.
Each recorded-focused run performed genuine on-disk inference once on the
fixed local recording, with network connects blocked. Independent guard cases
reuse deep copies of that real result, not a fake interpreter or invented
positive prediction. They use fake identities, in-memory storage, fake GPS,
fake FCM, composed fake email and temporary processor journals. Simulated
missing/no-event and altered-approval/evidence cases are refusal checks,
not additional model-validation recordings.

Observed replay: 3,000 samples, 29 SisFall inferences, one `PFE_0001` event.
The latest isolated integration example allocated incident
`44040e213b0b1e9f4f18fce35f63287229f76378234d2805824d36143774bdea`.
That exact ID matched the app-selected run, fake caretaker push payload,
composed family email, nearest approved hospital's assigned case and Patient
history. The other Hospital login was denied; acknowledgement, preparing and
dispatch actions succeeded in the fake fixture. Repeat ticks produced one
push/email each. Waiting and the first nine readiness seconds produced no
release/send; release occurred at the checked 11-second tick. Resume preserved
the same event/evidence without inference, and a manual worker could not
relabel it. A changed evidence binding, revoked link, or relink during
inference blocked release/preparation. These temporary IDs are not saved
manual-emulator runs or proof of provider/phone/ambulance receipt.

Two new mocked Flutter projection/label checks and two affected preparation/
reconnect checks passed; scoped analysis is clean. The presentation debug APK
built once and package metadata was checked offline. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `b0d07de72569b12a60d604b462706a8263ef313d785747d07efbbd5d6637742e`.
No new installation, physical app replay, locked-phone GPS, emulator execution,
live Auth/OAuth, credential read, real FCM/email send, production write,
service reset or billing/IAM change occurred. Saved services/data/unrelated
work are preserved; generated artifacts/evidence/exports are excluded from Git.

### Optional later phone sequence and next boundary

Use the paired APK and restart only the identified 18275 backend when ready.
Keep saved Firestore 8280. Start the recorded fake worker for a **fresh queued
app session**, with the old manual worker stopped before it can claim that
new job. Do not overwrite/relabel the previous manual session, such as
`47a4726add124f12907a7d2e433d6bac`, as recorded evidence. If the old session is
still waiting, its unchanged manual mode can first Start monitoring with
location, reach the existing three-minute expiry, and be reopened to expose
**Prepare next demo session**. With that ended-session screen available, stop
only the identified old manual worker and select the explicit next session;
then start the recorded worker. This preserves saved data and avoids resets.

Wait for the recorded label, fake delivery and ready worker, then start
monitoring with location allowed and lock the phone within 10 seconds. Do not
run the manual trigger or live send commands for this mode. The worker releases
the saved event automatically; normal phone location and Hospital login can
then display that same incident. Fake delivery produces no inbox/Android
notification receipt. This rehearsal is planned, not performed. Preparation
and send TTLs are unchanged, so finish setup before creating the fresh case.

Next boundary: a brief paired-APK recorded-mode phone rehearsal, then final
dashboard/navigation and remaining integration work. Physical sensor
assembly/calibration/streaming and actual live sensor detection remain paused
and separate; recorded training replay does not establish those results or
model accuracy on unseen users.

## Readable Patient dashboard — 2026-11-11

The authenticated Patient screen now uses one scrollable dashboard. Monitoring
status is the first card: preparation/worker pending, ready to start, monitoring
ready, location unavailable, stopped, ended or connection/access unavailable.
Preparing a case does not claim monitoring has started. The active emergency
card appears only after the saved monitoring case is triggered (or for a legacy
released emergency), and shows the friendly assigned Hospital, latest reported
response, readable response/dispatch time and incident location/Maps action.
Hospital-reported dispatch still does not prove vehicle arrival.

Patient/Caretaker UIDs, approved-link ID, session run, incident/Hospital IDs,
exact saved timestamps, response history and coordinates are in the collapsed
**Details** panel. Older instructions/screenshots showing these IDs inline
remain historical evidence; expand Details to obtain them in this APK.
The account name, linked Caretaker name, fake/live worker label and recorded
replay/scripted-response label remain visible. Link, family contact and recent
emergency actions are retained, alongside a saved-status dashboard refresh.

The existing native Start/Stop methods, owner/run payloads, current-account and
menu/lifecycle fences, exact-link backend checks, worker readiness policy and
quiet polling are reused. A pending quiet read keeps the current emergency
visible; denial/failure removes its details. Fresh polled session expiry or a
saved dispatch report can offer the existing explicit next-session action
without reopening the page. Its request still names the selected previous run;
backend renewal authorization remains authoritative. No session is allocated,
Android monitoring started or provider operation retried by this layout.

### Focused verification and boundary

Ten distinct mocked Flutter checks passed across focused runs: three dashboard
checks plus affected replay labels, exact-link/native owner/run binding,
lost-preparation-response recovery, reopened Patient history, legacy locked-phone
start and two presentation navigation checks. New checks cover a 360 x 740
logical viewport, collapsed IDs and sign-out clearing, location-loss/readiness
display, active-emergency persistence during a pending read, fresh response and
access-denial clearing, and next-session eligibility from a fresh expired view
with the exact previous-run request. These are widget/fake-transport results,
not phone/GPS/provider evidence. Scoped Dart analysis of the three changed
source/test files is clean. Backend/runtime/model behavior did not change;
previous Python/model evidence is reused without repeating those suites.

The presentation debug APK built once; offline metadata reports package
`com.example.efrps_mobile`, minimum SDK 24, target SDK 36. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `be2193b0de2510c0719954a7672f8e870536bb2d9ba52840b2dc32b3d059e548`.
No installation or new physical-dashboard/manual rehearsal is claimed. Manual
checks are deferred at the user's request. No credential read, live Auth/OAuth,
real push/email, emulator execution/reset, production write or billing/IAM
change occurred. Existing services, saved data and unrelated work are preserved;
generated APKs and exports remain outside Git. Hardware stays paused.

Optional later layout check: use the paired APK with existing services/worker,
confirm the status card, expand Details for IDs, and reopen the existing history.
No fresh incident or live send is necessary solely to inspect this layout.
The recorded-mode physical rehearsal also remains pending, as recorded above.
Next planned software boundary: a readable Caretaker dashboard centered on linked
Patients, recent emergencies and latest Hospital response, preserving the same
backend authorization and evidence labels. That work has not started here.

## Expired demo with no Hospital acceptance — 2026-11-12

### User-supplied rehearsal observations

The earlier saved app run `47a4726add124f12907a7d2e433d6bac` was ready/fake
with no explicit eventSource and a stale worker timestamp, while the user's
worker startup selected recorded_sisfall. Legacy jobs default to manual_synthetic;
the recorded worker intentionally does not relabel/resume them. After the
manual-worker recovery/expiry instructions, a supplied phone screenshot showed
a new prepared run `2a33ec3af0374ebba715710ca31692d2`, incident
`9342c9a115fbdb3a2440dfef231d2028a95790d7cbf3eef4fa9b576ec83dea59`.
The screenshot did not include the source/delivery labels at the top.

The user later supplied inspection output for that new run: triggered,
locked_phone, location captured, no assigned Hospital, no acknowledgement,
preparation or dispatch timestamp, no_hospital_accepted, unavailable monitoring
location health and monitoringSessionExpired=True. This is user-supplied live
emulator evidence, not an agent query or a complete rehearsal pass. Their
reported Ambulance Dispatched dashboard entry was not accompanied by its ID;
it cannot be attributed to this run, whose inspected dispatch timestamp is null.
No successful Hospital response or fake channel acceptance is established for
this attempt, and no real provider receipt is claimed.

### Confirmed renewal blocker and bounded fix

The existing explicit next-session guard accepted a three-minute-expired
untriggered monitoring session or a saved dispatch report. It refused a
triggered incident even after all Hospital offers were exhausted. The Patient
screen also omitted its next-session button. This blocked a fresh rehearsal
without changing/deleting the earlier incident.

The same explicit **Prepare next demo session** action now also accepts an
expired triggered demo with captured incident location, no assigned Hospital,
no active acknowledgement/preparation/dispatch timestamp, no routing deadline
and every stored candidate excluded as no-response, skipped or unable-to-respond.
A stored candidate list is required. An active offer/response, unexpired
session, untried candidate, changed owner/link or mismatched previous run is
still refused. Existing same-document version preconditions prevent an
assignment race from reserving a replacement. Ordinary preparation/status
checks still reuse the old run; this is never automatic renewal or a retry of
its delivery attempts.

The Patient header says **Session ended without Hospital acceptance**, keeps
the previous emergency visible, and offers the explicit next-session button.
The backend independently checks the complete eligibility conditions. The new
queued job names a fresh run; old case, runtime/history, response state and
attempt records are preserved. No acknowledgement, resolution, dispatch or
successful delivery is fabricated on the old incident. Failed/uncertain jobs,
source-mode ownership and current link/worker checks are unchanged.

Three focused offline Python checks passed: two new end-to-end renewal/guard
checks and the existing untriggered-expiry renewal check. They use fake identity,
in-memory storage, the synthetic processor fixture and blocked networking. The
new case advances two approved Hospitals past their offer windows, checks
explicit-only renewal, old-state/attempt preservation and stale-run refusal;
guard cases include active offers/responses, premature expiry, untried
candidates, wrong owner/link and assignment during commit. Two mocked Flutter
checks passed: one new exhausted-case button/exact-run request check and the
existing expiry button check. Scoped Dart analysis is clean. Recorded model
inference and provider suites were not repeated because those paths are unchanged.

An initial debug build succeeded; the final paired APK was rebuilt after
correcting the label from no-response to no-acceptance, since explicit declines
can also exhaust offers. The affected widget check passed again after that
wording correction. Offline metadata confirms com.example.efrps_mobile,
minimum SDK 24, target SDK 36. Named presentation APK SHA-256:
`a7c28b4754390c9ee6a8d8ab6c750f160fb60aa1c016a24059c3156cd3370df8`.
No agent installation, credential read, live Auth/provider request, emulator
mutation/reset or service restart occurred. Saved data/unrelated work remain
preserved; generated APKs and exports are excluded from Git. Hardware is paused.

Next manual step: install this paired APK, restart only the identified 18275
backend to load the new renewal guard, and keep the recorded/fake worker running.
Reopen the inspected ended run and explicitly prepare the next demo session;
verify the new recorded label and run before starting monitoring. Recovery and
the restarted full rehearsal are pending, not passed by these fake tests.

## Recorded/fake phone rehearsal result — 2026-11-12

The user reported installing the paired recovery APK and pasted the restarted
18275 backend readiness line. A subsequent screenshot showed the new prepared
run `b2db2882bf484c2385dd9b681cfb2bde`, incident
`5fa3929711aed8387fb78df65d81dd5cb43b94b0bcb69ae01e8b623974a6652e`.
That new identity supports the explicit fresh-session recovery journey after
the preceding expired/no-acceptance run; no old incident was repurposed as the
new result. Screenshot support is for the displayed prepared identity, not
the actual button sequence or every backend precondition.

### Earlier delivery-expired attempt remains separate

For b2db2882bf484c2385dd9b681cfb2bde the user supplied captured/locked_phone
and Hospital A assignment, with acknowledgement at 14:39:37.106660Z,
preparing at 14:39:55.947336Z and reported dispatch at 14:40:01.077857Z UTC.
Both fake channel attempts were refused. Their later timestamp inspection
showed alert creation at 14:32:59.564598Z and emergency completion at
14:32:59.089000Z; push was attempted at 14:38:34.454746Z and email at
14:38:34.750135Z, all on 2026-11-12. Both attempts were outside their existing
five-minute delivery age bounds. This establishes the expired timing, not an
audit ruling out every other preflight failure. The old refused attempts were
not reported retried or deleted. Hospital response evidence for this attempt
does not make its fake-delivery portion a pass.

### Completed fresh rehearsal

The next supplied screenshot shows a distinct prepared run:

- Run: `72bbcf1010f749a8adf95d4c4258a1c9`.
- Incident: `b1d389e6c1c819898ee3d46b43c9e5e105e8747de48e816afebb6f8b11903d49`.
- Patient: `z85trbZrttQTJX1PVNjvM556r2m1`.
- Caretaker: `bWjyfEbwrdUZcqE7Rm1831NcXA12`.
- Link: `rel_applink_929e9eb4975543c895c1657a89e7f900`.

User-supplied local-emulator inspection for this run reports:

- monitoringStatus=triggered; monitoringLocationSource=locked_phone;
  locationStatus=captured.
- assignedHospital=`hreg-submit-1793979424862684` (Hospital A).
- acknowledgedAt=`2026-11-12T18:02:02.187994Z`.
- preparingAt=`2026-11-12T18:02:03.977198Z`.
- dispatchedAt=`2026-11-12T18:02:05.365318Z`;
  dispatchStatus=ambulance_dispatched.
- monitoringLocationStatus=unavailable; monitoringSessionExpired=False at
  inspection. Current monitoring health is separate from the saved captured
  incident fix and reported Hospital response; no cause of health loss is
  established by this output.

The matching --inspect-auto output reports that same incident with push
status=accepted delivery=fake and email status=accepted delivery=fake.
These are the worker's local fake-attempt results, not FCM/SMTP acceptance or
Android/inbox receipt. The user then explicitly confirmed that Caretaker and
Patient screens both matched the incident, Hospital A and dispatch timestamp,
and that the recorded replay label was present. Those final screen/label
comparisons are user-reported, without a new matching response-screen screenshot.
The earlier screenshot supports only the prepared run/incident/account/link.
The agent did not operate the phone or query the live emulator independently.

This closes the requested recorded/fake presentation rehearsal: one prepared
app session, locked-phone incident location, assigned Hospital response, fake
push/email outcomes and matching Patient/Caretaker saved views. It does not
establish a physical IMU fall, fresh independent model/provenance audit,
production relationship authority, new real notification/email receipt,
ambulance movement/arrival, fresh Maps-pin accuracy, or close/reopen/reboot
persistence for this particular run. Roles/links/bindings/incidents remain
local emulator fixtures. Earlier physical/live and automated checks retain
their original evidence boundaries; the earlier unsuccessful runs remain so.

This checkpoint changes documentation only. Existing focused tests, clean
analysis and recovery APK build evidence are reused without rerunning suites
or rebuilding. No credential read, provider request, emulator write/reset,
service restart, deployment, billing/IAM or phone action was performed by the
agent. Unrelated local changes and saved data are preserved; hardware is paused.

Next planned boundary is to update the daily CMD guide for the current five
windows/app-prepared recorded worker and provide a read-only current-run lookup,
so the next rehearsal uses the actual run without a typed placeholder. Setup
must finish before fresh preparation and the five-minute delivery window.
That tooling/runbook improvement has not started in this checkpoint.
