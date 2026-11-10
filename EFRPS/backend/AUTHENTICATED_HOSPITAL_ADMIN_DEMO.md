# Authenticated Hospital / Admin local demo

Daily Windows command reference: [WINDOWS_CMD_STARTUP.txt](../WINDOWS_CMD_STARTUP.txt).
Use this runbook for one-time account/binding setup and evidence boundaries.

## Current milestone — 2026-11-09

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

Original phone checklist (partial results are recorded below): sign out the current caretaker if switching roles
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
