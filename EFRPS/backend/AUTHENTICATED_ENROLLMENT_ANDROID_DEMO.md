# Controlled Android real-login enrollment demo

## Manual foreground confirmation checkpoint — 2026-11-05

User-performed test, reported in chat: after resuming the dedicated emulator
and backend, the local fixture command returned `profile_setup=left_existing`
on Firestore 8280. The user reported backend readiness and the phone browser
returned the listener's fixed `{"error":"not_found"}` response. This supports
phone-to-listener reachability, separately from authentication or delivery.

The user then reported local enrollment Registered, no last error, and active
generation 1. Their pasted read-only inspector output for that request reports
`challenge present=True status=confirmed deliveryAccepted=True`,
`registration_count=1`, and `bindingGeneration=1 active=True
matchesChallengeInstallation=True`. Account and request identifiers are omitted.
This is user-provided app/command evidence supporting real-login foreground
proof-of-receipt enrollment with the existing real-Auth/FCM composition and
local emulator registration. It is not an independent agent query, screenshot,
production registration, or verification of production caretaker authorization;
the backend role source remains the operator-provisioned emulator fixture.

The earlier attempt had reported uncertainty and no stored challenge or
registration at inspection time. Its cause remains unresolved; this successful
resumed attempt does not establish a code fix. The user clarified that the
error initially quoted during resumption came from old chat, not the current
phone screen. No diagnostic code was added.

This documentation-only checkpoint reuses existing automated/mocked tests,
analysis and APK evidence; no suites or build were repeated. The agent did not
read credentials, send OAuth/FCM, operate the phone, or reset services/data.
Next: retain the same UID/request in CMD 3, sign out manually, inspect that
the same generation 1 becomes inactive, then force-stop/reopen only after
cleanup is verified. Cleanup, restart behavior, durable emulator export,
background receipt and token rotation are not established by this checkpoint.
Earlier dated sections below retain their historical evidence boundaries.

### Same-generation cleanup inspection — 2026-11-05

Following the manual sign-out instruction, the user pasted read-only inspector
output for the retained UID/request: the challenge remains confirmed with
deliveryAccepted=True, registration_count=1, bindingGeneration=1, active=False,
matchesChallengeInstallation=True. Compared with the preceding active=True
inspection, this supports deactivation of the same generation without deleting
the historical challenge/registration. Evidence is user-provided live-emulator
command output; the post-sign-out phone screen was not separately reported or
shown. No agent query, code change, test rerun, rebuild, credential access,
FCM send, service reset or data reset occurred. Identifiers remain omitted.

Next is manual force-stop/reopen after this cleanup verification, without
clearing app data or enrolling again: report the login/local enrollment screen,
then rerun the same read-only inspector to verify generation 1 stays inactive.
Restart behavior and durable export remain pending; existing mocked test/build
evidence is reused for this documentation-only checkpoint.

### Reopen-after-cleanup checkpoint — 2026-11-05

Following the manual force-stop/reopen instruction, the user confirmed the
phone still displayed Not registered. Their subsequent pasted read-only
inspection for the retained UID/request reports a confirmed challenge with
deliveryAccepted=True, registration_count=1, and the matching generation 1
still active=False. This supports the controlled demo's reopen-after-cleanup
check without re-enrollment. Phone behavior is user-reported, with no new
screenshot; emulator state is user-provided command output, not an agent query.

The manually exercised sequence now covers foreground confirmation, matching
active generation, same-generation sign-out deactivation and inactive state
after reopening. It does not establish recovery after process death while
active, background receipt, token rotation, durable emulator export/restore,
or production caretaker authorization/registration. The earlier uncertain
attempt's cause remains unresolved. No code or configuration changed; existing
automated/mocked tests, analysis and APK evidence were reused without reruns
or rebuild. Credentials, tokens, proofs and personal identifiers remain omitted;
running services, saved data and unrelated local work are preserved.

At the user's request, record and commit/push this checkpoint only, then stop.
No next development task or additional manual test is started. The remaining
boundaries above are future work, not completed or scheduled actions.

## Prepared checkpoint — 2026-10-27

Dedicated target: `frontend/lib/main_authenticated_enrollment_demo.dart`.
This uses existing real Firebase login and read-only live account-profile
observations from `efrps-development-35b58`. Only an existing active caretaker
with a server-confirmed profile can enroll. The backend independently verifies
the real ID token and checks an explicitly provisioned **local** caretaker
fixture. This is not production role authorization or production registration.

The controlled shell exposes login, foreground enrollment, diagnostics, and
sign-out. It hides account creation, password reset, profile editing, hospital
registration, previews, and the normal dashboards. Service wrappers also refuse
account/profile write operations. Normal entrypoints retain their prior behavior.
The login Auth instance is explicitly reused for enrollment credentials; no
mock identity or implicit default-Auth fallback is selected by this composition.

The Android-debug-only build validates the exact development Firebase app,
explicit push flag, policy, installation label, and HTTP destination before
creating the session. It refuses Auth/Firestore emulator build configuration
and non-live profile endpoints. Its only enrollment HTTP destination is
`http://127.0.0.1:18272`; old demo/harness and Firestore ports are rejected.
FCM auto-init is disabled at startup. Permission/token acquisition and enrollment
require the button. Receipt is foreground-only; there is no emergency dispatch,
background handler, notification-tap route, or automatic enrollment on login.

The build uses the explicit stable label `auth-enroll-R5CRC06R39Y-v1` for this
single phone. This label is not hardware attestation or a general durable
installation system. Keep it unchanged for this same-phone/same-caretaker demo;
do not change it or delete a token to evade retained ownership.

## Prerequisites for the user-performed test

- An existing real caretaker login with an active **live** `users/<uid>` profile.
  This shell will not create a missing profile or change a role.
- The existing FCM sender JSON and a **different existing principal's JSON**
  already authorized to read Auth users for revocation checks. Both must be
  outside the whole Git checkout. Do not share their contents, reuse the FCM
  key for Auth. New key/IAM setup requires separate explicit authorization;
  the limited user-authorized setup is recorded below. Billing is unchanged.
- An Android phone with internet, connected by authorized USB debugging or
  Android 11+ Wireless debugging. Confirm the target using `adb devices -l`.
  USB uses `R5CRC06R39Y`; wireless uses its currently connected ADB identifier.
- No unresolved binding from an earlier test. Sign out and inspect cleanup
  before switching APKs. A cold phone screen showing Not registered does not
  establish that an old emulator binding is inactive.

The separate Auth credential's availability is not established by this code
checkpoint. If it is unavailable, stop before starting the real backend or
pressing enrollment. Firebase Spark/free remains unchanged.

### Credential prerequisite inspection — 2026-10-27

Screenshot-supported evidence from the user's manual inspection:

- The `.efrps-secrets` CMD filename listing showed only the existing FCM JSON.
- The selected development project's Service Accounts page showed an enabled
  FCM test sender with a key, a disabled older FCM sender with no keys, and a
  disabled Firebase Admin SDK service account with no keys.

The screenshot does not establish the enabled sender's IAM roles or the contents
of any key. No separate enabled Auth-reader principal/key was shown. A limited
agent-side filename-only search in common Downloads/Desktop/Documents locations
(at most two nested levels, EFRPS/firebase-adminsdk names) found no matching
additional JSON. This is not an exhaustive disk inventory or proof that no
credential exists elsewhere. No credential contents or live IAM APIs were read.

The current prerequisite remains unresolved: a distinct authorized Auth-reader
JSON is not available from the inspected evidence. Do not reuse the sender key,
enable either disabled account, or start enrollment to test guessed permissions.

Proposal at the inspection checkpoint, then pending authorization: the user creates
a dedicated service account named `efrps-auth-verifier` in
`efrps-development-35b58`, grants only the predefined **Firebase Authentication
Viewer** role (`roles/firebaseauth.viewer`), and creates one JSON key stored
outside the checkout as
`C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json`.
This role contains `firebaseauth.users.get` for the verifier's existing
`check_revoked=True` user-state lookup. It grants project-level Auth read access,
not a UID-scoped permission, and includes other read-only project/config metadata
permissions. It does not grant Auth user creation/update/deletion or FCM sends.
The listener still allowlists the selected UID, but that is an application guard,
not a restriction on the service account's underlying read permission.

Reference: [Google's Firebase Authentication role permissions](https://docs.cloud.google.com/iam/docs/roles-permissions/firebaseauth)
and [Admin Python token verification](https://firebase.google.com/docs/reference/admin/python/firebase_admin.auth).
The proposal itself did not authorize execution. Existing accounts, FCM permissions,
Firebase Spark plan, billing, and emulator state were unchanged. The agent
will not read the downloaded credential or perform OAuth/FCM operations under
this proposed setup authorization. No setup, permission verification, real-login
enrollment, emulator inspection, or cleanup result has passed at this boundary.

Documentation-only checkpoint: no code changed, tests/build were not repeated,
and the earlier 75 mocked test cases/analysis/APK evidence is reused separately.

### Authorized manual account creation checkpoint — 2026-10-27

The user explicitly authorized one new Auth verifier account, only the Firebase
Authentication Viewer role, and one JSON key, with step-by-step manual console
instructions. This authorization supersedes the pending-approval state above
only for that limited user-performed setup. It does not authorize agent browser
automation, credential-content reads, OAuth/FCM calls, billing changes or changes
to existing accounts.

Screenshot-supported: the Service Accounts list now shows
`efrps-auth-verifier@efrps-development-35b58.iam.gserviceaccount.com` as **Enabled**,
with the intended read-only-verification description and **No keys**. The earlier
wizard screenshot showed the permissions step completed, but neither screenshot
displays the selected role or effective project IAM grants. Therefore account
creation is supported; `roles/firebaseauth.viewer` selection/effective access is
not independently verified, and no Auth request has been made.

Next manual steps: select this new account, open Keys, and use Add key > Create
new key > JSON > Create once. Store the downloaded file outside the checkout at
the planned Auth-reader path. Do not share its contents or generate a second key
merely to retry a download. Verify the new principal's project IAM role before
starting the live backend/enrollment. Key creation/download/storage and role
verification remain pending at this account-creation checkpoint.

This documentation-only checkpoint records user authorization and screenshot
evidence, not an agent IAM operation. No code changed or tests/APK were rerun.
Existing automated/build results and earlier phone-demo evidence remain separate.

### JSON download checkpoint — 2026-10-27

The user's Explorer screenshot now shows a downloaded project-prefixed JSON
file after the authorized key-creation workflow. An agent filename-only check
located that exact filename in the user's Downloads folder, confirmed the
`.efrps-secrets` directory exists, and found the planned Auth-reader destination
absent at inspection time. No file contents or hashes were read, and the agent
did not move, rename, copy or upload the credential. Neither the screenshot
nor filename metadata establishes its embedded principal/project or IAM role.

Next is the user-performed move/rename into
`C:\Users\muham\.efrps-secrets\efrps-development-auth-reader.json`, preserving
the FCM file. The CMD instruction checks for an existing destination first and
uses `move /-Y` to prevent automatic replacement; an existing destination must
be inspected rather than overwritten. Then list filenames only. Storage at the
planned path and exact Firebase Authentication Viewer grant are still pending.
Do not open/share the JSON, generate another key for this step, start the real
backend, or press enrollment before completing those prerequisites.

This is screenshot-supported download and read-only filesystem metadata
evidence, not credential validation or successful real Auth/FCM access. No
application code changed and no tests/build, emulator or phone operation was
performed by the agent. Prior automated/build evidence is reused separately.

### External credential storage checkpoint — 2026-10-27

The user's subsequent CMD screenshot shows both expected filenames under
`C:\Users\muham\.efrps-secrets`: `efrps-development-auth-reader.json` and
`efrps-development-fcm.json`. This is screenshot-supported presence at the
planned external paths after the user-performed storage step. It does not
establish their contents, identities, key validity, permissions or original-file
removal. No credential was opened, hashed or moved by the agent.

Next: the user opens the development project's **IAM** page, locates the exact
`efrps-auth-verifier` principal, and provides its displayed project Role column.
Expected grant: **Firebase Authentication Viewer** (`roles/firebaseauth.viewer`)
only. This is a read-only inspection, not a request to add or edit access. Role
evidence and real Auth access remain pending. Backend startup/enrollment has not
been reported for this composition. This docs-only checkpoint reuses prior
tests/build results and makes no application, service, data or billing changes.

### Project IAM role screenshot checkpoint — 2026-10-27

The user's filtered IAM screenshot shows the exact Auth verifier principal
without a UID suffix and the displayed role **Firebase Authentication Viewer**.
This provides screenshot-supported configured-role evidence, separate from
successful credential use or effective access through the real verifier.
The local JSON's embedded identity, key validity, Google access and real-login
enrollment remain untested; no credential has been read by the agent.

The same screenshot also shows a crossed-out principal with the same email
and a `?uid=` suffix. This is consistent with Google's documented deleted service
account binding representation; it is a distinct historical identity, not a
second grant to assume belongs to the current account. No account/binding was
removed or changed. See [Google's deleted principal documentation](https://docs.cloud.google.com/iam/docs/service-accounts-delete-undelete).
That service-account numeric ID is not the caretaker's Firebase Auth UID.

Next: the user checks the phone app's exact real-login demo banner. Installation
of this new named APK has not yet been reported; avoid assuming that the earlier
mock-identity APK is the new target. Once the correct target is confirmed, use
the existing caretaker login and obtain Signed-in UID from the app before the
separate emulator fixture/backend steps. No enrollment button press yet.
This docs-only checkpoint reuses prior tests/build evidence without a rebuild,
live emulator query, OAuth, FCM send, phone automation or IAM mutation.

## 1. Install the prepared APK manually

Run these in Windows CMD. These commands have not been run against the phone
by the agent. Choose USB or wireless below, then use the shared install steps.

### USB connection

Skip this block when using wireless. First confirm the selected serial appears
as `device`:

```cmd
set "EFRPS_ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe"
set "EFRPS_DEMO_SERIAL=R5CRC06R39Y"
"%EFRPS_ADB%" devices -l
```

### Wireless connection without a USB cable — Android 11+

The user reported that the old FCM demo remains installed and a USB cable is
currently unavailable. The new APK has not been reported installed. Android
11+ Wireless debugging supports pairing without an initial USB connection;
Android 10 and older normally need initial USB setup, so this is not a
universal cable-free method. If the option is absent, first establish the phone's
Android version instead of assuming that `adb tcpip 5555` can enable it remotely.
Reference: [Android ADB Wi-Fi documentation](https://developer.android.com/tools/adb#connect-to-a-device-over-wi-fi).

1. Connect the phone and PC to the same trusted Wi-Fi network.
2. On the phone, open Developer options > Wireless debugging, enable it, and
   allow the current network. Choose **Pair device with pairing code**.
3. Keep that dialog open. Replace the pairing endpoint placeholder below with
   its actual **IP address and pairing port**. Enter the six-digit code only
   into the local CMD prompt, not chat or a command argument:

```cmd
set "EFRPS_ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe"
set "EFRPS_PAIR_ENDPOINT=REPLACE_PHONE_IP:PAIRING_PORT"
"%EFRPS_ADB%" pair %EFRPS_PAIR_ENDPOINT%
```

Continue only after `Successfully paired`. On a failure, record its sanitized
error; do not create a different trust setup or restart the shared ADB server.
If already paired to this PC, keep that pairing and use the connection step.

4. Return to the main Wireless debugging page. Its **IP address & Port** is the
   connection endpoint, usually different from the pairing dialog's port. Set
   that actual endpoint below; do not use the USB serial or assume port 5555:

```cmd
set "EFRPS_DEMO_SERIAL=REPLACE_PHONE_IP:CONNECTION_PORT"
"%EFRPS_ADB%" connect %EFRPS_DEMO_SERIAL%
"%EFRPS_ADB%" devices -l
```

5. Confirm the intended phone's exact identifier is listed with status `device`.
   If discovery lists an mDNS identifier instead, use that verified phone entry
   as `EFRPS_DEMO_SERIAL` in the same CMD. Do not guess a target or proceed with
   `offline`/`unauthorized`. The endpoint can change after Wi-Fi/debugging changes;
   reconnect using the phone's current connection endpoint when necessary.

Keep Wi-Fi and Wireless debugging enabled during this demo. A network that
blocks device-to-device traffic can prevent pairing/connection; do not change
firewall policy, reset debugging authorizations or kill shared ADB services as
a default remedy. Do not change the app's pinned loopback HTTP URL to a LAN IP.
The shared reverse/install commands below use the selected wireless target.

### Shared HTTP mapping and installation

Inspect existing reverse mappings. If `tcp:18272 tcp:18272` is already present,
keep it and skip the add command. If 18272 maps elsewhere, stop and inspect.
Otherwise add the new mapping without rebinding anything:

```cmd
"%EFRPS_ADB%" -s %EFRPS_DEMO_SERIAL% reverse --list
"%EFRPS_ADB%" -s %EFRPS_DEMO_SERIAL% reverse --no-rebind tcp:18272 tcp:18272
"%EFRPS_ADB%" -s %EFRPS_DEMO_SERIAL% install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-authenticated-enrollment-debug.apk"
```

Do not remove earlier mappings or reverse Firestore 8280. The package remains
`com.example.efrps_mobile`, so this updates the installed demo while retaining
app data. On a signing/package conflict, stop; do not uninstall or clear data.
The old named enrollment-demo APK remains available separately on disk.

Wireless-guide preparation evidence: local `adb version` reported platform-tools
36.0.0; local `adb help` confirmed pair, connect and `reverse --no-rebind` syntax.
Those commands do not pair/connect/list/install on a phone. No wireless pairing,
connection, reverse mapping, installation or device inspection was performed by
the agent; phone support and all live results remain pending. No APK was rebuilt
and unchanged behavioral tests were reused for this documentation-only change.

User-performed wireless connection checkpoint: the user reported successful
Wireless debugging and pasted `adb devices -l` output with one mDNS TLS-connect
identifier for serial `R5CRC06R39Y`, model `SM_G998U1`, status **device**. This is
user-reported output, not an agent device query or screenshot-supported result.
Use the exact current mDNS identifier as `EFRPS_DEMO_SERIAL` for the manual
install; pairing and connection need not be repeated while it remains connected.
The named APK's local presence was checked without a rebuild. No installation
success, reverse mapping, new-app banner, real login, Auth verification or FCM
confirmation has yet been reported. Next is manual `install -r`, preserving app
data, followed by the new banner check. No tests/build or live agent operations
were performed for this docs-only connection checkpoint.

Subsequent user-reported installation checkpoint: the user reported successful
APK installation after the exact wireless-target/named-APK `install -r`
instructions. No installation-output screenshot or new-app screen was supplied.
This is a user-reported install result, not an agent install or verification of
the running entrypoint, retained data, real login, reverse mapping, Auth access
or FCM receipt. Next is the manual exact-banner check below before enrollment.
No code changed and tests/build were not repeated. This checkpoint is a local
Git commit only; the agent has not pushed these checkpoints to GitHub. Push
remains outside current authorization.

Subsequent banner/workflow checkpoint: the user reported that the running app's
banner matches **Authenticated enrollment test — real login, real FCM**. This is
user-reported evidence without a phone screenshot, not confirmation of real
caretaker login, live profile eligibility, backend token verification, reverse
mapping or FCM receipt. Next is existing caretaker sign-in and the app's
Signed-in UID; enrollment remains deferred until backend setup is complete.

The user also explicitly authorized pushing every milestone commit to GitHub,
superseding the earlier no-push boundary for checkpoint commits only. Root
`AGENTS.md` and the Cursor milestone rule now persist this workflow. The remote
is `https://github.com/ibrahiim-1/EFRPS`, branch `main`. A live fetch confirmed
its initial head at baseline `5777107`; the 13 local backlog commits were a
fast-forward extension. A bounded outgoing-content scan covered 38 changed
paths and 62 unique changed blob versions across those commits: no deletions,
excluded generated/credential file paths, binary blobs or scanned secret-token/
private-key patterns were found. This is a pattern-based preflight, not proof
that arbitrary secrets cannot exist. External credentials and unrelated local
changes were not read or staged. Ordinary push and remote-head verification
follow the checkpoint commit, with actual results reported separately.
No application code changed, tests/APK were not rerun, and no new live phone,
Auth, OAuth, FCM, emulator, production, billing or IAM operation was performed
by the agent for this documentation/rule milestone.

### Real-account availability and login prerequisite — 2026-10-28

The user supplied a real-project Firebase Authentication Users screenshot with
four accounts and reported creating them but forgetting their passwords. This
is screenshot-supported account availability plus user-reported password loss;
it does not identify a caretaker role or demonstrate a successful real login.
Account emails and truncated UIDs are intentionally not copied into this project
runbook. No credential files or account password hashes were read by the agent.

Read-only retrieval of accessible text in **2 frontend with Cursor** recovered
earlier demo login details explicitly verified against Auth emulator 9260 in
`demo-efrps-accounts`, not this live project. No recorded passwords for the
real-project emails were found in the accessible chat text. The original
**Frontend with Cursor** tool view exposed only a few short recent messages,
not a complete older transcript; attachments/images were not exhaustively
searched. Do not treat this as proof that no saved password exists anywhere.
No real login guesses, password reset, reset-email send, user creation,
profile edit, Firebase API/OAuth call or IAM expansion was performed.

Next is user-performed read-only inspection of the live Firestore `users/<uid>`
profile documents: identify the account with `role=caretaker`, `status=active`,
and its email/UID. Confirm whether the user controls its mailbox before planning
recovery. Password reset/account mutation needs its own explicit authorization;
the Auth verifier stays Viewer-only. Never change another account's role just
to obtain a caretaker login. The controlled APK keeps signup/reset/profile
writes unavailable, as designed. Relevant reference: [Firebase account recovery](https://firebase.google.com/docs/auth/flutter/manage-users#send_a_password_reset_email).

The earlier banner/workflow commit `867587f` and its 13 backlog predecessors
were successfully pushed to GitHub main, and the remote head was verified at
that commit. This follow-up remains documentation-only, with prior tests/build
evidence reused and unrelated local changes preserved; no new live test passed.

### Fresh caretaker account reported; profile provisioning prepared — 2026-10-28

The user chose to create a fresh caretaker instead of recovering an old test
login, and supplied its email and full Firebase Auth UID after the manual Add
user step. This is user-reported account creation, not an Auth API verification
or successful phone login. The email, UID and password are not written into this
runbook. The password was not requested/read. Older account deletion is deferred
until the new flow works and dependent profiles/links/records are reviewed;
no old account or document has been deleted or migrated.

The authorized new caretaker needs its own live profile; Authentication alone
does not assign an app role. For this selected new UID only, manually inspect
the default Firestore database first. If `users/<new-uid>` already exists, inspect
it instead of overwriting it. Otherwise add exactly these fields to that path:

- `displayName`: string, the selected trimmed display name.
- `email`: string, the exact newly created Auth email.
- `role`: string, `caretaker`.
- `status`: string, `active`.
- `createdAt`: Firestore timestamp, the current creation date/time.
- `updatedAt`: Firestore timestamp, initially the same creation date/time.

The UID is the document ID, not an additional `uid` field; never store the
password in Firestore. The parser rejects unknown fields and string-valued
timestamps. The controlled shell reads this profile but cannot create it.

After the profile step, create a matching `caretakerDirectory/<same-new-uid>`
document to preserve normal caretaker discovery/name-update consistency. Use
exactly `caretakerId` (new UID), `displayName` (same trimmed name), `nameKey`
(trimmed/lowercase name), `disambiguator` (first six UID characters), `status`
(`active`), and timestamp-valued `createdAt`/`updatedAt`. Do not overwrite an
existing directory document. This mirrors `buildCaretakerDirectoryData` and
the normal profile service's paired creation; the two manual console writes
are not atomic, so finish and verify both before using the new account in the
demo. The separate emulator role fixture still comes later and is not replaced
by this live profile.

Preparation evidence: source inspection of account parsing/schema/models, the
normal profile service, directory builder, account-session freshness checks,
and Firestore rules, plus [Firebase's console guide](https://firebase.google.com/docs/firestore/using-console).
No code changed; tests/build were reused. No credential read, live Firestore
read/write, account mutation, role grant, reset email, OAuth/FCM or phone action
was performed by the agent. Both profile documents, real login, backend access
and enrollment remain unverified. Next is the user's first `users/<new-uid>`
document creation/screenshot, then the directory document and manual login.

### Live caretaker profile screenshot checkpoint — 2026-10-28

The user first showed the new UID's saved profile with four string fields and
a trailing space in the role, then reported correcting that space. The latest
Firestore console screenshot in the default database shows all six planned
fields: the intended display name/email, exact `caretaker` role, `active` status,
and timestamp-rendered `createdAt`/`updatedAt`. The update time is slightly later
than creation; that is compatible with the parser and subsequent field edits.
No timestamp correction is needed merely to make the two times equal.

This is screenshot-supported live profile state, not an agent Firestore read,
phone login/profile-freshness result, emulator fixture, Auth verification or
FCM confirmation. No identifying field values/passwords are copied into Git.
The existing root `caretakerDirectory` collection is visible, but the matching
new-UID directory document has not been shown. Next is user-performed creation
or inspection of that exact root directory document, following the seven-field
builder specification above; do not use Start collection under the user profile
or overwrite an existing directory entry. Then test real login before enrollment.

The source schema/builder was rechecked; no code changed, unchanged tests/APK
were reused, and no agent credential/Firebase/phone operation occurred. Existing
accounts, links, services and saved emulator state remain outside this checkpoint.

### Matching directory screenshot checkpoint — 2026-10-28

The latest user screenshot shows the saved new-UID document in the root
`caretakerDirectory` collection of the default database. All seven expected
fields are visible: the matching `caretakerId`, same display name as the profile,
trimmed/lowercase `nameKey`, first-six-UID-character `disambiguator`, exact
`active` status, and timestamp-rendered creation/update metadata. The slightly
later update time is compatible with manual field entry. Identifying values
are not copied into Git. The source directory builder was checked against the
displayed values; this is screenshot-supported state, not an agent Firestore
query, directory-search/relationship test, or successful phone login.

Both intended new live documents now have screenshot evidence. Next is the
user's real sign-in on the installed controlled APK, using the newly selected
email and the password saved privately. Confirm Signed-in UID matches the new
Auth UID, Local enrollment remains Not registered, and the enrollment control
appears after a server-confirmed active caretaker profile. Keep internet on and
do not press enrollment until the 8280 fixture, 18272 listener and selected
device's HTTP reverse mapping have been prepared. Report a sanitized error
instead of changing rules or roles if login/profile readiness fails.

No code changed or tests/APK were rerun; prior evidence is reused. No password,
credential read, agent Firebase/phone operation, backend Auth check, emulator
query, FCM send or old-account cleanup occurred for this docs-only milestone.

### User-reported real-login readiness checkpoint — 2026-10-28

After the manual sign-in instructions, the user reported that all expected
results appeared: the selected new Signed-in UID, Local enrollment Not registered
and the enrollment button after the profile check. This is user-reported
real-login/live-profile-readiness evidence without a phone screenshot, not an
agent login or independent Firebase SDK trace. It does not establish that the
separate backend verifier can use its credential, that a token/challenge was
requested, or that registration/cleanup works. Enrollment has not been reported
started; keep it deferred until local backend setup is complete.

A read-only local `netstat` inspection found no listeners on 8280/4473/4573/18272
at that inspection time. Filename/path metadata checks found neither the
dedicated emulator state folder nor its export metadata. No emulator was queried,
started, stopped or reset and no saved contents/credentials were read. These
observations can change before startup; an unexpected occupant or altered port
must be inspected rather than killed/rebound.

Next: the user starts the dedicated 8280 Firestore emulator using the existing
saved-state-aware CMD block below, confirms the exact configured ports, and
keeps that terminal open. Then create only the missing selected-UID emulator
fixture, start the separate-key 18272 backend, and prepare the verified wireless
device's HTTP mapping before pressing enrollment. No application code changed;
tests/APK are reused, and old accounts/services/data remain untouched.

### User-reported dedicated emulator startup — 2026-10-28

The user reported the expected All emulators ready/Firestore 127.0.0.1:8280
output after the saved-state-aware startup instructions. This is user-reported
startup evidence without a screenshot, not an agent storage query or proof of
export/restore durability. The first CMD should remain open; no shutdown/export
or reset is part of this checkpoint. It does not establish that the selected
caretaker fixture exists or that the backend/FCM path is ready.

Next: in a second CMD set `FIRESTORE_EMULATOR_HOST=127.0.0.1:8280` and the exact
new Auth UID, then run `setup_authenticated_enrollment_profile` with the explicit
create-missing flag. Expected outcome is `profile_setup=created_missing`, or
`profile_setup=left_existing` for an already eligible fixture. Other roles/status
refuse rather than being promoted. This is local emulator role data for the
backend test; it neither creates an Auth account nor edits the live profile.
The helper's outcome strings were checked in source, not by running it against
the live emulator. Fixture setup, separate-key listener, reverse mapping and
enrollment remain pending. No code changed, tests/APK were reused, and no agent
Firebase/emulator/credential/phone operation was performed.

### User-provided local fixture result — 2026-10-28

The user pasted `profile_setup=created_missing` output for the selected new UID,
with storage labeled firestore_emulator, host 127.0.0.1:8280 and role source
operator_emulator_fixture/not_production_role_verification. This is user-provided
command output, not an agent emulator query or production role authorization.
It supports local fixture creation in the running stack, not export/restore
durability, backend credential access, real ID-token verification or FCM receipt.
The actual identifying UID is not copied into this checkpoint.

Next: keep CMD 1 running and use the same CMD 2 environment (8280 host and
selected UID). Clear only its Auth-emulator variable, select the two distinct
external Auth-reader/FCM sender JSON paths, and start `serve_authenticated_enrollment`
with both real flags and `--policy proposed_default`. Manual startup reads those
files locally after the bind/profile guards; the agent does not read them.
Expected ready line retains `auth_access=not_yet_verified`; readiness is not
proof of successful Google Auth permission or a real enrollment. Reverse mapping,
explicit enrollment, inspection and exact-generation cleanup remain pending.
No code changed or tests/APK were rerun; no agent live operation occurred.

### User-provided authenticated backend ready output — 2026-10-28

The user pasted the startup evidence/policy/ready lines for the selected UID:
HTTP 127.0.0.1:18272, Firestore 127.0.0.1:8280, production_token_verifier,
operator_emulator_fixture, FCM delivery selection, and proposed_default with
300-second lifetime. The ready line explicitly says auth_access=not_yet_verified.
This supports user-performed listener startup/composition, not successful token
verification, Auth permissions, an FCM send/receipt or activated registration.
Per source ordering, this manual process loads the two external credentials
after the bind/profile checks; the agent did not read or receive their contents.
Actual account identifiers remain omitted from Git. Both CMDs should stay open.

Next is the user-performed read-only ADB device-list check in a third CMD to
identify the currently connected wireless target; a previous mDNS identifier
may change. Then inspect its existing reverse mappings and add only missing
HTTP 18272 with `--no-rebind`, preserving old mappings and loopback-only backend
binding. Do not reverse Firestore, change the app URL to a LAN address, or press
enrollment before the correct mapping is confirmed. No agent device/network
probe or live HTTP request was performed; tests/build were reused for this
docs-only checkpoint. Real confirmation/inspection/cleanup remain pending.

### User-provided wireless reconnection result — 2026-10-28

The next pasted device list initially showed the prior wireless mDNS target
offline. The user then supplied the phone's current connection endpoint from
Wireless debugging and ran the explicit reconnect instruction. The subsequent
device list shows both that IP endpoint and the known mDNS identifier with
status device and the expected phone model. This is user-provided output, not
an agent device query, independent identity check or HTTP connectivity test.
The temporary LAN endpoint is not copied into Git.

Use the selected current IP target explicitly with `-s` in CMD 3; do not use
an untargeted reverse command while two entries are listed. Inspect existing
reverse mappings first. Preserve an existing correct 18272-to-18272 mapping;
add it with `--no-rebind` only when that phone port is unused. An existing
different mapping must be reported instead of replaced. Keep other mappings
and both backend terminals intact. Mapping verification, enrollment, Auth/FCM
confirmation and cleanup remain pending. No code, tests/APK, ADB server reset,
agent phone/HTTP/credential operation or existing service/data changed here.

### User-provided HTTP reverse mapping — 2026-10-28

The user pasted the selected wireless target's reverse list showing
`host-29 tcp:18272 tcp:18272`. This supports the configured phone-to-host HTTP
mapping, not an independently tested request, backend Auth access or FCM delivery.
The transport label is not the Firebase identity. No mappings were changed or
queried by the agent, and no Firestore/LAN fallback is needed.

Next is the user's first explicit enrollment attempt in the foreground app
while both backend terminals, Wi-Fi and Wireless debugging remain available.
The button starts real token verification and FCM challenge delivery; registration
still persists only in emulator 8280 with the operator role fixture. Tap once,
allow notification permission if requested, keep the app foreground while it
waits, and report the status/request/generation/active display. Expected success
is Device enrolled for notifications and Local enrollment Registered with an
active generation, not permission granted or send acceptance alone. Remain
signed in for the subsequent read-only emulator inspection before cleanup.
If waiting/error/uncertainty persists, preserve state and report the sanitized
display rather than repeat, restart or sign out to clear it.

Enrollment has not yet been reported performed. No code changed or tests/APK
were rerun; no agent credential read, Google/Auth/FCM request, emulator query
or phone operation occurred. First confirmation, inspection, same-generation
sign-out cleanup and restart-after-cleanup remain pending.

Open EFRPS manually. Confirm the banner **Authenticated enrollment test — real
login, real FCM** and the real-Auth/read-only-live-profile/local-8280 source text.
Sign in with the existing caretaker. A cached session may already be signed in;
confirm the account. Copy **Signed-in UID**. Do not press enrollment yet.
Missing/non-caretaker/cache-only profiles must block enrollment without offering
profile creation. Retry live profile check can refresh the observation.

## 2. Start or reuse the separate emulator — CMD 1

Check listeners first. Reuse an already-running expected 8280 emulator and
its saved data; stop for unknown occupants. Do not kill processes or restart
the old 8270/18270/18271 services.

```cmd
netstat -ano -p tcp | findstr LISTENING | findstr /C:":8280 " /C:":4473 " /C:":4573 " /C:":18272 "
```

Only when 8280/4473/4573 are free, start this dedicated configuration. Paste
the complete conditional block; do not import earlier demo data:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set "EFRPS_AUTH_ENROLLMENT_STATE=D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\ai\evaluation\FallResponse\authenticated_enrollment\emulator_data"
if exist "%EFRPS_AUTH_ENROLLMENT_STATE%\firebase-export-metadata.json" (
  firebase emulators:start --config firebase.authenticated-enrollment.json --only firestore --project demo-efrps-accounts --import="%EFRPS_AUTH_ENROLLMENT_STATE%" --export-on-exit="%EFRPS_AUTH_ENROLLMENT_STATE%"
) else if exist "%EFRPS_AUTH_ENROLLMENT_STATE%\" (
  echo STOP: State folder exists without export metadata. Inspect it before starting.
) else (
  firebase emulators:start --config firebase.authenticated-enrollment.json --only firestore --project demo-efrps-accounts --export-on-exit="%EFRPS_AUTH_ENROLLMENT_STATE%"
)
```

Keep CMD 1 open. Graceful shutdown exports this dedicated state; a crash does
not guarantee a checkpoint. Never reset or overwrite another export.

## 3. Local fixture and real backend — CMD 2

Replace `REPLACE_WITH_REAL_UID` with the app's UID. These commands create only
a missing local role fixture; existing role/status is never overwritten:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_CARETAKER_UID=REPLACE_WITH_REAL_UID"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.setup_authenticated_enrollment_profile --create-missing-emulator-caretaker --caretaker-uid "%EFRPS_CARETAKER_UID%"
```

Continue only after setup succeeds. Replace both credential placeholders with
the distinct existing authorized files. Use direct `set` commands, not `set /p`.
Clear the Auth-emulator variable only in this dedicated terminal:

```cmd
set "FIREBASE_AUTH_EMULATOR_HOST="
set "EFRPS_AUTH_CREDENTIALS=C:\outside\existing-auth-user-read.json"
set "EFRPS_FCM_CREDENTIALS=C:\outside\existing-fcm-sender.json"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_authenticated_enrollment --real-auth --real-delivery --auth-credentials "%EFRPS_AUTH_CREDENTIALS%" --fcm-credentials "%EFRPS_FCM_CREDENTIALS%" --caretaker-uid "%EFRPS_CARETAKER_UID%" --policy proposed_default
```

This manual startup reads the two selected files. Do not proceed on an error.
Expected ready line:

```text
authenticated_enrollment_ready port=18272 auth_access=not_yet_verified
```

Ready does not verify Auth privileges. Real ID-token verification, user lookup,
OAuth and FCM delivery occur when the user subsequently enrolls. Keep CMD 2
open. The policy is the explicitly selected proposed 300-second demo lifetime,
not an approved production lifetime. Full backend safeguards are documented in
[AUTHENTICATED_ENROLLMENT_BACKEND.md](AUTHENTICATED_ENROLLMENT_BACKEND.md).

## 4. Foreground enrollment and inspection — phone and CMD 3

1. Keep the phone online, unlocked, and this app in the foreground.
2. Confirm the expected UID, live active caretaker profile, and source banner.
3. Tap **Enroll this device for notifications** once; allow notifications if
   requested. Do not switch accounts, close the app, or tap repeatedly.
4. Wait for **Device enrolled for notifications** and local **Registered**.
   Record Request, Generation and Active. Permission granted, token acquisition,
   FCM acceptance or a pending request alone do not establish registration.
5. In a third CMD, replace UID and request placeholders with the app's values:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_CARETAKER_UID=REPLACE_WITH_REAL_UID"
set "EFRPS_AUTH_REQUEST=REPLACE_WITH_REQUEST_ID"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.inspect_authenticated_enrollment --caretaker-uid "%EFRPS_CARETAKER_UID%" --request "%EFRPS_AUTH_REQUEST%"
```

Expect challenge `status=confirmed`, `deliveryAccepted=True`, and the matching
registration with `matchesChallengeInstallation=True`, `active=True`, and the
phone's generation. Generation need not be 1 if this saved store was used before.
The inspector is read-only and omits tokens/proofs. Share only sanitized
status/generation results or screenshots; do not paste keys, tokens or proofs.

## 5. Sign-out cleanup before restart

Tap **Sign out** on the phone. Expect login and local **Not registered**.
Rerun the same inspector command in CMD 3, retaining the same UID/request.
The matching **same generation** should now have `active=False`; the historical
challenge can remain confirmed. Only after this verification, manually force
stop/reopen the app without enrolling again: local Not registered should remain,
and the old generation should remain inactive on inspection.

If cleanup is uncertain, it remains visible even on the login screen. Stop and
record the sanitized state. A timeout does not cancel a server mutation, and
restarting loses local confirmation/recovery state. Do not use a restart, new
installation label, token deletion, data reset, or ownership-rule change as a
fix. Recovery across process death and token rotation remain later work.

## Build and verification evidence

Automated/mocked: **75 distinct tests passed across development runs**: the
initial 74-test run (31 new Android composition tests, 31 existing authenticated
enrollment tests, 12 existing authenticated-flow tests), then the added Auth
stream-error/sign-out regression passed individually after reproducing the gap.
The updated narrow-screen/1.5-text-scale regression also passed individually.
Auth, live-profile metadata, FCM permission/token/messages, credentials, and HTTP
transport are synthetic. The scripted flow exercises the actual login form,
controlled session, HTTP enrollment adapter, foreground confirmation, and exact
generation cleanup. It does not verify real Auth tokens or FCM delivery.

Affected-file Flutter analysis: **No issues found**. The unused-import correction
after the behavioral runs did not change behavior. Unchanged Python launcher,
earlier phone-demo, and other Flutter suites were not rerun for this checkpoint.

Build-only: the dedicated target is built with cached dependencies using:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
flutter --no-version-check build apk --debug --no-pub -t lib/main_authenticated_enrollment_demo.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true --dart-define=EFRPS_PUSH_ENVIRONMENT=efrps-development-35b58 --dart-define=EFRPS_AUTH_ENROLLMENT_HTTP_BASE=http://127.0.0.1:18272 --dart-define=EFRPS_AUTH_ENROLLMENT_INSTALLATION_ID=auth-enroll-R5CRC06R39Y-v1 --dart-define=EFRPS_AUTH_ENROLLMENT_POLICY=proposed_default
```

The build passed. Its output was copied without overwriting an existing named
artifact to `frontend/build/app/outputs/flutter-apk/app-authenticated-enrollment-debug.apk`
(166,366,744 bytes). SHA-256:

```text
fbd13e9c9ba217d2622bcccb186493dd0ae45aa53061f675d7a3a61a7ff3356f
```

Offline `aapt dump badging` verified the package, debug flag, and launcher.
The earlier named `app-enrollment-fcm-demo-debug.apk` remains unchanged with
SHA-256 `a8d6e58f95c0c6e4addeb897d28207f40e2dbc0dba60fb4373ac5cddcf060b64`.
Generated APKs remain outside Git. No phone install/launch, real login, credential
read, OAuth, FCM send, live emulator start/query/reset, production write, push,
or billing/IAM change is evidence from this implementation checkpoint.

Live emulator: **not performed for this composition**.
Screenshot-supported/user-reported real-login result: **pending**.
Earlier `careDemoA` physical-demo results remain separate in
`ai/runtime/CARETAKER_EMERGENCY_ALERT_PUSH.md`.

Next boundary: the user performs the controlled real-login enrollment,
read-only inspection, exact-generation sign-out cleanup, and restart-after-cleanup
check above. Record each evidence source separately before the next checkpoint.
Background receipt, token rotation, active-binding process-death recovery and
production registration remain outside this milestone.
