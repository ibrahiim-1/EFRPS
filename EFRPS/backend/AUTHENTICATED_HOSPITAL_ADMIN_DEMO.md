# Authenticated Hospital / Admin local demo

Daily Windows command reference: [WINDOWS_CMD_STARTUP.txt](../WINDOWS_CMD_STARTUP.txt).
Use this runbook for one-time account/binding setup and evidence boundaries.

The 18275 `--all-runs` launcher now also exposes the separate bearer-only
[Patient monitoring API](AUTHENTICATED_PATIENT_MONITORING_DEMO.md). Hospital
role permissions are unchanged; saved account-owned incidents can appear in
the assigned-emergency inbox without a synthetic patient-name assumption.

For the current assigned-emergency inbox, use `--all-runs` as documented in
the November 10 implementation record below. The older `--run` mode remains
available for reproducing a selected-case rehearsal.

Current APK login: Hospital/Admin now has its own `efrps-hospital-access`
Firebase session. Keep Caretaker signed in separately; see the independent
login implementation record at the end of this document. Older single-session
phone evidence below is retained with its original boundary.

## Original authenticated-access milestone — 2026-11-09

The presentation menu's **Hospital / Admin** entry now uses existing Firebase
login and the bearer-only `127.0.0.1:18275/v1/hospital-access` backend. It has
no hospital/Admin actor picker or fallback to the older actor API. The one
Firebase account session is shared with Caretaker; changing tabs keeps that
account, rather than signing in a second identity automatically.

Identity uses the existing real Firebase token verifier with revocation/user
checks. Authorization reads active `users/{verifiedUid}` roles and
`hospitalAccountBindings/{verifiedUid}` from **demo-efrps-accounts on 8280**.
Those are operator emulator fixtures, not server verification of production
Firestore roles. The Flutter shell additionally requires a server-confirmed
live profile with the matching Hospital/Admin role; it never creates one.
Missing role/profile/binding and inconsistent owner/role observations deny.

An active hospital binding has exactly `schemaVersion: 1`, `ownerUid`, an
existing approved `hospitalId` (`hreg-...`), and boolean `active: true`.
The verified UID selects it; caller-supplied `actor`, owner and arbitrary
hospital overrides are refused. Only the currently assigned bound hospital
can view the selected incident/location or acknowledge, prepare, decline and
report dispatch. After declining it receives only its own receipt, without
the next hospital's assignment/location, and loses incident access. A repeated
dispatch preserves its saved timestamp. Inactive directory availability stops
new offers; it does not itself remove access to an already assigned case.

Only Admin can list/manage registrations, submit a pending registration for
this demo, review approval/rejection and change approved availability. Admin
cannot report a hospital response or manually assign incidents. Binding
creation and role provisioning have no HTTP endpoint.

Role/binding versions join each mutation's atomic preconditions. Conditional
no-op guards update only their selected fields; profile role/status use a
[Firestore update mask](https://firebase.google.com/docs/firestore/reference/rest/v1/Write)
so unrelated metadata and timestamp types are preserved. Reads recheck
authority before returning. Revocation observed after a successful commit
can hide its response; that does not roll back the committed action.

The client fences credentials/account/context, releases credentials on every
path, rejects redirects, validates the response owner/project/role/binding,
limits responses to 64 KiB and has no automatic mutation retry. Account,
profile, lifecycle and tab changes remove protected UI; a private nested
navigator also removes an open directory on sign-out. A denied refresh clears
the incident. Following an unassigned-hospital denial, use **Check Hospital/
Admin access** after assignment to reopen; there is no new hospital push or
multi-incident hospital inbox in this single-run milestone.

## Trust boundary and preserved services

18275 authenticates every exposed operation; GET and `/v1/hospital-demo` are
not exposed there. The launcher takes one explicit run and a separate existing
Auth-reader key, and loads it only on operator opt-in after local preflight
and port binding. It has no FCM/email transport or production write path.
The older **18274 patient/shared/operator fixture remains unauthenticated**,
as does privileged local emulator access. It is preserved for the existing
monitoring/delivery rehearsal, not a secure public application API. These
fixtures must not be exposed to untrusted users or represented as production
access control over every path to that same local data.

No service, saved export, live account, credential or billing/IAM/rules setting
was changed during implementation. Patient monitoring is still a fictional
operator-triggered fixture; hardware remains paused.

## Focused verification

Eleven Python fake checks passed: verified binding/owner, actor spoof refusal,
Hospital-versus-Admin permissions, same-incident handoff/dispatch, binding and
profile denial, role revocation racing with response/approval, late binding
change discarding a read, bearer-only routing, explicit launcher arguments,
missing-only setup, and metadata-preserving masked guard writes. Storage is
in memory and HTTP/wire boundaries are mocked; no real Auth, emulator, key,
provider or phone operation occurred. Early fake fixtures were corrected to
include the authoritative completed workflow record; invalid binding IDs
were normalized to access denial. The guard-mask correction was then verified
with the focused eleven-check set. Python compilation passed.

Nine distinct Flutter checks passed across scoped runs: five new client/UI
checks, two affected presentation checks and two legacy widget regressions.
They cover credentials/context/redirects, no actor picker, role blocking,
denied-refresh clearing, late session after sign-out, Admin review and clearing
its nested directory. One test selector was corrected to the existing
**Manage hospital registrations** label; only that check was rerun. Scoped
analysis is clean. No unchanged broader suite was repeated.

The presentation debug build passed and the existing named APK was updated:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256: `92e5b6c89396ed904d4ba89c5d20359a274463121bb7ea4d901dcc9d39398a1a`.
Offline aapt confirmed package `com.example.efrps_mobile`, MainActivity,
debug flag, minimum SDK 24 and target SDK 36. APKs/exports/keys/logs are not
committed. The real-login phone test and actual Firestore masked-guard commit
remain pending; prior operator-phone results do not prove this new path.

## Manual setup boundary and CMD reference

First identify **three distinct existing test accounts**: Admin, assigned
hospital A and another approved hospital B. Their real Firebase Auth UIDs and
server-confirmed live profiles must exist; profiles need the existing
`displayName`, `email`, string `role` (`admin` or `hospital`), string
`status: active`, and actual Firestore timestamp `createdAt`/`updatedAt` fields.
Provisioning those live accounts/profiles is a separate operator step, not
performed by this milestone. Do not share passwords or JSON contents. No new
service account/key is expected: reuse the separate Auth-reader selection.

Use the saved Firestore 8280 data and an existing completed registered-hospital
shared run. No new push/email is necessary. In an operator CMD:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_PYTHON=C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe"
"%EFRPS_PYTHON%" -m ai.verification.setup_hospital_access_profile --list-hospitals
```

Match the assigned hospital ID using the run's existing `--inspect-monitoring`
command. Replace placeholders before running these **local missing-only**
fixture commands; conflicting profiles/bindings are refused, not overwritten:

```cmd
"%EFRPS_PYTHON%" -m ai.verification.setup_hospital_access_profile --create-missing-emulator-account --uid ADMIN_UID --role admin
"%EFRPS_PYTHON%" -m ai.verification.setup_hospital_access_profile --create-missing-emulator-account --uid HOSPITAL_A_UID --role hospital --hospital-id ASSIGNED_HREG_ID
"%EFRPS_PYTHON%" -m ai.verification.setup_hospital_access_profile --create-missing-emulator-account --uid HOSPITAL_B_UID --role hospital --hospital-id OTHER_APPROVED_HREG_ID
```

Open a new CMD for 18275; preserve existing 8280/18273/18274 windows. Replace
the run ID. `--shared-run` selects shared `emu_emergency_...` data; omit only
for a standalone `emu_hospital_...` fixture:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_authenticated_hospital --real-auth --shared-run --auth-credentials "C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json" --run REPLACE_WITH_SHARED_RUN_ID
```

Wait for `authenticated_hospital_ready port=18275`. In the operator CMD,
after the phone is listed as `device`, install the named presentation APK
with the existing `adb install -r` procedure and add this unused port mapping:

```cmd
"C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe" -s R5CRC06R39Y reverse --no-rebind tcp:18275 tcp:18275
```

Original single-session APK checklist (historical): sign out the current caretaker if switching roles
(this deactivates its notification registration). Sign in as Admin through
**Hospital / Admin**, register/review a pending fictional hospital and verify
approval/availability. Sign out and use A to read the matching assigned
incident/dispatch report with no picker or approval controls. B must not read
or respond to A's case. On a fresh synthetic run, also verify A decline/B
handoff with separate logins, and that sign-out/background removes protected
details and directory pages. Keep provider receipt, actual API/masked-commit
output and user-observed phone results separate from the fake evidence above.

After switching back, Caretaker **Recent emergencies** can reopen authorized
cases without enrollment; a future notification test needs its active binding
checked/re-enrolled separately. Hardware stays paused.

## Admin account/profile setup evidence — 2026-11-09

The user supplied Admin Auth UID `ZXRHAqDOevOYsOHe4826ALXvhEk1` during
manual console account creation. Their subsequent screenshot shows the
saved live Firestore `users/{uid}` document with displayName **EFRPS Demo
Admin**, email `efrps.pk+admin@gmail.com`, role `admin`, status `active`,
and createdAt/updatedAt both November 9, 2026 at 4:53:56 PM UTC+5.
The UID report is user-supplied; the profile fields and saved timestamp
display are screenshot-supported. No actual sign-in, token verification,
local Admin fixture or 18275 access result is established by this screenshot.

This documentation-only checkpoint reuses the existing fake verification
and APK build; no unchanged test/build or agent live operation was repeated.
No password or credential contents were received/read or committed. Next:
manually create Hospital A and B accounts/live profiles, then provision the
missing local role/binding fixtures and perform the authenticated access
check. Existing accounts, local changes, running services and saved emulator
data are preserved; hardware remains paused.

## Hospital A account/profile setup evidence — 2026-11-09

The user supplied Hospital A Auth UID `6svwmfvv1lesmkRPflmoKuVxdQ62`.
Their screenshot shows the saved live Firestore `users/{uid}` profile with
displayName **EFRPS Demo Hospital A**, email `efrps.pk+hospitala@gmail.com`,
role `hospital`, status `active`, and createdAt/updatedAt both November 9,
2026 at 5:00:42 PM UTC+5. The UID is user-supplied, while the saved profile
fields and timestamp display are screenshot-supported. This does not yet
establish sign-in, verified token, local hospital binding or 18275 access.

This documentation-only checkpoint reuses the existing fake checks and
APK build; no unchanged suite/build or agent live operation was repeated.
No passwords or key contents were received/read or committed. Admin and
Hospital A live-profile setup are now recorded; next create Hospital B's
account/live profile, then the missing local role/binding fixtures and the
authenticated access phone check. Unrelated local work, running services
and saved emulator data are preserved. Hardware remains paused.

## Hospital B account/profile setup evidence — 2026-11-09

The user reported creating Hospital B's Firebase account and supplied UID
`1XLWW6E369hHOXS5vbXUXGxYnZN2`. Their screenshot shows the saved live
Firestore `users/{uid}` profile: displayName **EFRPS Demo Hospital B**,
email `efrps.pk+hospitalb@gmail.com`, role `hospital`, status `active`, and
createdAt/updatedAt both November 9, 2026 at 5:05:51 PM UTC+5. Account
creation/UID are user-reported; the saved profile fields/timestamp display
are screenshot-supported. Sign-in, verified token and authenticated hospital
access are not established by this screenshot.

All three live-profile setup records are now present. Next inspect the saved
emulator's hospital IDs/current assignment, create only missing local Admin
and Hospital role/binding fixtures, then run the 18275 and phone access check.
No bindings are inferred from display names or account labels alone.

This is a documentation-only checkpoint, reusing the previous fake checks,
analysis and APK build without repeating unchanged checks. No password/key
contents were received/read or committed, and no agent live operation occurred.
Unrelated work, running services and saved emulator data are preserved;
hardware remains paused.

## Reusable Windows startup reference — 2026-11-09

At the user's request, `../WINDOWS_CMD_STARTUP.txt` now groups the repeatable
CMD 1–5 setup, saved-state startup/export, phone forwarding, optional APK
installation and explicitly optional fresh/live-send rehearsal. Run/request/
wireless identifiers remain placeholders rather than stale fixed values.
The emulator block stops if saved export metadata is missing; it does not
silently start an empty database. Existing services are reused/identified,
not killed. Password/key contents are not stored in the guide.

Static verification checked eleven Python command lines against five current
launcher modules, the 8280 configuration and both runbook links. No actual
CMD startup, emulator query, key read, OAuth/provider send, install or phone
operation was performed. Existing suites/build were reused for this guide-only
checkpoint. The next live setup step is still listing local hospitals/current
assignment before creating missing account bindings. Hardware remains paused.

## Authenticated phone checkpoint — 2026-11-10

User-pasted emulator CLI output identified the preserved shared run
`377b016225c04878b0504ba449938e96`, incident
`a486d20fffb58f5a7d8c3b34c8c118ae73edcb9e8eff8c3fcad73d5d0ee51388`,
and assigned hospital `hreg-submit-1793979424862684`. It showed saved
acknowledgement, preparation and ambulance-dispatch timestamps. Its old
monitoring session was expired; this check did not create a fresh fall.
The user-pasted directory output showed hospitals A and B approved/active.
Missing-only local fixture commands reported `created_missing` for the Admin
and both Hospital roles, binding A to that assignment and B to
`hreg-submit-1793979515275431`. These remain operator emulator grants.

The user reported backend readiness on 18275 and successful APK installation.
They then reported real Admin login with **Manage hospital registrations**,
submitting **Approval Test Hospital**, seeing **Pending review**, approving it,
and seeing **Approved and active** persist after reload. Deactivation changed
it to **Approved and inactive**, excluding the fictional addition from future
routing. The original A/B registrations were left active. These are user-
reported physical-device/emulator results, not an agent-observed HTTP trace
or independent masked-commit inspection.

The user subsequently reported Hospital A login, a matching incident ID and
saved dispatch details, and absence of **Manage hospital registrations**.
They explicitly stopped further manual testing to prioritize remaining work.
Hospital B's negative access check, authenticated A-to-B handoff, lifecycle
clearing and live revocation checks were not performed in this session;
their existing fake evidence must not be described as phone evidence.

This documentation checkpoint reuses the existing focused fake checks,
analysis and APK build; no unchanged suite or rebuild was repeated. No agent
credential read, real Auth request, provider send, installation or emulator
mutation occurred. Running services, saved state and unrelated work are
preserved. Hardware remains paused. The next development boundary is a
hospital assigned-emergency list, removing the need to select one run in
the launcher for normal hospital case discovery, with backend authorization
on list and open. Manual tests remain paused at the user's request.

## Assigned-emergency inbox implementation — 2026-11-10

The 18275 launcher now accepts explicit `--all-runs` instead of a selected
`--run`/`--shared-run`. With this mode, the presentation Hospital/Admin entry
opens **Assigned emergencies** for Hospital and **Emergency overview** for
Admin. No backend restart is required to discover a different saved run.
Admin can manage pending registrations independently of any selected case.
The old selected-run mode, existing patient/shared backend and live services
are preserved; the agent did not restart them.

The fixed `cases` action queries at most 20 `hospitalDemoRuns` candidates,
filtering `assignedHospital` by the verified UID's binding for Hospital.
Undispatched cases sort first, followed by dispatched timestamps, with
document-name tie breaking. This is a bounded overview, not a full history
or a chronological incident feed. Candidate workflow and completed-emergency
validation still run, and waiting/ready monitoring fixtures are not incidents
in the list. Invalid or no-longer-assigned candidates are omitted. Role/binding
and included run versions are rechecked before returning. The summary contains
run/incident IDs, assignment and saved response timestamps, without coordinates
or contact details.

`view_case` takes a validated run ID; its patient namespace is resolved from
the saved run rather than caller paths. Opening and every hospital response
reuse the current role/binding/assignment checks and guarded mutations.
Selecting an old list row never grants access following handoff. Admin still
cannot issue a hospital response or manually assign a case. Run-independent
directory actions remain Admin-only with atomic role guards.

The list polls every 15 seconds only while it is the current foreground route,
and has **Reload emergencies** / **Open emergency** controls. Successful refresh
retains the existing list while loading; failures clear it. Account/profile,
tab and app-lifecycle changes discard the protected navigator. Open case
details continue their existing access refresh. There is no new hospital
background push, audible alert or ambulance telemetry in this milestone.
The patient/shared worker still owns ongoing location and automatic routing;
case reads can also advance expired offers. Starting 18275 alone does not
replace the patient monitoring worker.

Focused evidence: 16 Python fake checks passed, including five additions for
multi-run assignment filtering, fresh-open denial after reassignment, late
binding/assignment changes, run-independent Admin approval guards, bounded
REST query shape and explicit launcher modes. The query check was rerun alone
after adding undispatched-first ordering and a greater-than-20 candidate
fixture; it passed. Eight mocked Flutter client/widget checks passed, including
three additions for opening the selected case, denial clearing protected
details, Admin directory without a selected case and late replies after
sign-out. Scoped analysis of the four affected Dart files is clean after
fixing three brace-style notices. None of these are real Firebase/emulator
or physical-phone observations. Existing unrelated suites were not repeated.

The updated presentation debug APK built once for these code changes and was
copied to `frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256: `dc40cdb11305c46674278a6e074793925f509944b5e2071279ec350ec7698d92`.
Offline aapt confirmed package `com.example.efrps_mobile`, MainActivity,
debug flag, minimum SDK 24 and target SDK 36. The agent did not install it.
Generated binaries remain excluded from Git.

When manual checks resume, restart only the known 18275 window with:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_authenticated_hospital --real-auth --all-runs --auth-credentials "C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json"
```

Expected: `authenticated_hospital_ready port=18275 run_id=all`. Install the
updated named presentation APK manually and retain the existing 18275 phone
mapping. An assigned Hospital account should discover the saved case in its
list and reopen its ID/dispatch details. A second hospital should see only
its own cases; do not interpret an empty list as a complete history. These
new physical-device checks are pending, not required from the user now.
No new real Auth request, credential read, send, install, production write,
service change or saved-data mutation was performed by the agent.

Next development boundary: connect the presentation patient's existing real
account/profile and caretaker relationship to monitoring, replacing the
remaining fictional patient identity step. Hardware stays paused. Hospital
background delivery and production-wide authorization remain separate work.

## Independent Hospital/Admin login — 2026-11-10

Hospital/Admin now owns named Firebase app **efrps-hospital-access** in the
same development project. Caretaker retains the default app; Patient retains
**efrps-patient-monitoring** and its existing persisted login/native service
binding. A hospital can be signed in and ready before the next demo fall while
Caretaker remains eligible for notifications. Hospital/Admin sign-out clears
only its own protected pages/session; it does not run caretaker enrollment
cleanup or sign out Patient. Admin and Hospital still switch within this one
Hospital/Admin area, with the normal server role gate and no actor picker.

The shared `DemoAccountSession`/`DemoAccountEntry` implement the existing
read-only profile/existing-account authentication policy for fixed enum-selected
app names. Project, Android app ID, live profile endpoint, UID and role checks
remain in place. Named role sessions have no messaging/enrollment controller.
Hospital bearer credentials are taken from its own explicit Auth instance.
The existing backend binding/assignment rules, all-runs inbox, response windows,
provider policies and local authority fixtures are unchanged. No expired offer
is restored and no manual assignment is introduced.

The presentation menu explains the independent logins. The Hospital sign-out
button says **Sign out of Hospital/Admin**. The reused Patient workflow heading
now says **Patient monitoring** and its description refers to the Patient link,
instead of displaying a Hospital/Admin heading/binding description.

On the next install, sign in once in each relevant area. A Hospital/Admin
account left in the old default session is not copied to the new named app.
If the Caretaker area still has that older wrong-role account, sign it out
there and use the existing caretaker account once. Subsequent Hospital login
changes are isolated. No extra Firebase project, account, service key, IAM or
billing change is required. Existing profiles, local grants and data remain
unchanged. Services were not restarted by the agent.

Verification was kept short as requested: five affected mocked Flutter checks
passed, including one new Hospital sign-out isolation check, existing Patient
owner/native arguments, Hospital role/action gating and the two presentation
navigation/notification checks. The isolation check uses independent fake
controllers, not a physical named Firebase SDK persistence test. Scoped
analysis of seven affected Dart/test files is clean. Backend checks were reused
because backend code did not change; no manual or real-provider test was run.

The presentation debug APK built once and offline aapt confirmed the expected
package/MainActivity, debug, min SDK 24 and target SDK 36. Named APK:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256: `e0a5391ea1e09013bc181c25aefaab7dda1f26860b0e6f69f82fd98e9f5a2776`.
It is not installed by the agent and no new phone result is claimed. Manual
rehearsals remain paused at the user's request; the earlier failed/time-limited
hospital response is not relabelled as passed. Hardware remains paused and
unrelated files, services and emulator data are preserved.

Next planned boundary: give the signed-in Patient an authorized recent-emergency
history and saved hospital-response view, including older account-owned cases
after preparing a new monitoring run or reopening the app. This is planned,
not part of the independent-login implementation or its verification.

## Readable Hospital/Admin flow — 2026-11-12

The authenticated presentation entry now identifies **Hospital dashboard** or
**Admin dashboard**, with the account name and real-login/local-demo/hardware
pause label. Existing independent login, sign-out, account/menu/lifecycle fences
and server role/binding checks are retained. No actor picker or manual incident
assignment is added. Both the all-runs inbox and older selected-run authenticated
mode use the readable case view; the original operator demo keeps its layout.

### Assigned emergencies and response

The Hospital inbox prioritizes Awaiting response, Acknowledged, Preparing
Response or Ambulance Dispatched, with readable device-local saved times.
Open emergency still selects the exact listed run and obtains fresh access.
The displayed count is the returned bounded list, not a count of every stored
incident. Admin sees an Emergency overview plus a prominent Registration
approvals entry, available even without a selected case. The list protocol
does not supply Patient/Hospital names for each row; it does not invent those
names. References, run and assigned Hospital ID are under **Case details**.
Existing undispatched-first ordering, 20-case bound and 15-second list refresh
remain unchanged. A failed list read clears its rows as before.

The case view now places emergency status and **Response actions** before
technical references. Only the assigned Hospital sees the existing permitted
Acknowledge incident, Save Preparing Response, Record Ambulance Dispatched and
Unable to Respond controls. They call the same authenticated operations with
the selected run. A mutation waits for the backend reply before displaying a
saved result; it does not optimistically acknowledge, auto-retry or allocate
another case. Admin has no Hospital response controls. The existing decline
receipt/access-closing behavior is reused without changing routing policy.

Current incident location and **Open patient location in Maps** remain directly
accessible, using the same latitude/longitude channel arguments. Missing
location is reported explicitly. Exact saved acknowledgement/preparation/
dispatch times, raw coordinates, response history, run and incident IDs are
under Case details. Readable times do not replace saved values. Dispatch is
still a Hospital report and does not prove vehicle arrival. The existing
three-second quiet case refresh retains information while pending and removes
it on failure; server assignment/access remains authoritative.

### Registration approvals

The authenticated directory shows pending-review and approved-active counts
for the returned list. **Needs approval** comes before **Reviewed registrations**.
Hospital name, address, review/availability state and permitted Approve/Reject
or Activate/Deactivate controls are prominent. ID and coordinates are under
**Registration details**; the existing coordinate-based registration form is
retained. Controls are disabled while a directory operation is pending.
Approval/rejection/availability still use the same Admin-only backend actions;
no role, grant, binding or production registration is created by this layout.

Source review found that failed directory requests retained the previous cards
and controls. The shared directory now clears those displayed registrations on
failure and offers the existing explicit reload, instead of presenting stale
approval state for another action. This failure clearing also applies to its
legacy layout. No automatic retry was added.

### Focused evidence and artifact

Eight distinct mocked Flutter checks passed across focused runs: two new
readability/response/approval cases, existing authenticated selected-case
Admin review, inbox exact-run/denial clearing, late inbox reply after sign-out,
one affected Patient dashboard check and two presentation navigation checks.
The new Hospital check uses a 360 x 640 logical viewport and 1.3 text scale,
scrolling real lazy-list content before taps. It checks collapsed references,
one selected run through acknowledgement/preparing/dispatch, no optimistic
saved status while a reply is pending, unchanged Maps coordinates and exact
dispatch time under Details. The Admin fake returns an approved row before a
pending row; the UI prioritizes pending review, saves explicit approval and
deactivation, and clears cards after a failed reload. These checks use fake
accounts, clients, replies and native channels, not real Hospital decisions,
GPS fixes, Firebase authority or provider delivery.

Scoped analysis of four source files and one test file is clean. Backend,
Python runtime/model, protocols, response windows and provider delivery policy
did not change; unchanged suites were not repeated. The presentation debug
APK built once and offline metadata confirmed `com.example.efrps_mobile`,
minimum SDK 24 and target SDK 36. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `8e11540c3c0b1820b9b69c9c497f29e0c3d9ec148f3e32a8f209bcec4ba24659`.

No new APK installation, phone/emulator rehearsal, live Auth/OAuth request,
credential read, real FCM/email, production write, service restart/reset or
billing/IAM change occurred. Prior user-reported/manual evidence remains
separate; this APK's physical check is pending. Saved data, services and
unrelated files are preserved. Generated APKs/logs/exports are excluded from
Git. Hardware remains paused.

### Next boundary

Patient, Caretaker and Hospital/Admin readability passes are now implemented.
Next planned boundary is one consolidated final-APK software rehearsal with
existing services: prepare an approved-link app session using the recorded
fake worker, start monitoring, open the resulting Hospital case, save its
response, and compare that same incident/history in Patient and Caretaker.
Fake delivery does not establish inbox/notification receipt; any later live
provider rehearsal needs its own explicit user-run steps. Recorded-mode phone
and new dashboard checks remain pending, not completed by these widget tests.
Physical IMU assembly/calibration/streaming remains a separate paused boundary.
