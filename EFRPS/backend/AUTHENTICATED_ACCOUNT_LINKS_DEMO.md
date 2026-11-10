# Patient–Caretaker request/accept linking — 2026-11-10

## Implemented scope

The presentation APK adds **Patient monitoring → My caretaker link** and
**Caretaker alerts → Patient link requests**. Caretaker shares the UID shown
on the latter screen. A free Patient enters that UID and sends a request;
the addressed Caretaker can accept or reject it. This slice uses exact UID
entry, not directory/name search. Both areas retain their independent existing
login sessions and local role checks. No additional account, messaging or
enrollment controller is created by the links screen.

The existing 18275 `serve_authenticated_hospital --real-auth --all-runs`
listener now includes bearer-only `/v1/account-links`. Exact actions are
`overview`, `request` with `caretakerUid`, and `accept`/`reject` with `requestId`.
The verified token UID and active local profile determine the acting role;
clients cannot choose an owner/actor/Patient, grant a role, supply display
names or write relationship state. Hospital/Admin cannot use this endpoint.
No fallback to the unauthenticated operator endpoint is used.

The adapter follows the existing main-app `linkRequests`, `relationships`
and `patientLinkState` model but operates only on the configured local emulator.
It does not connect the main app's production Firestore link service to the
demo. Requests use server-generated `applink_<uuid>` IDs; an acceptance creates
`rel_<requestId>`, records its source request and atomically changes pending
state to linked. Rejection atomically marks the request rejected and frees
the Patient. A pending request never grants monitoring access. Conditional
request/state versions and both role-profile versions protect every decision.
Masked writes preserve unrelated metadata and native Firestore timestamps.

The Caretaker overview queries at most 20 newest pending request candidates
filtered to that verified UID, then checks each participant, request and exact
Patient pending state. It exposes no global request list. Patient overview
returns only their own free/pending/current linked state. Manual **Reload link
status** refreshes either view; there is no background link notification or
automatic polling. Account, role, menu and lifecycle changes clear protected
data and reject late replies. Unconfirmed actions require a status reload;
the UI never automatically retries a mutation.

Duplicate requests to the same currently pending Caretaker are idempotent.
Another pending/active relationship refuses replacement. Repeating an accepted
decision requires the same still-active relationship; a rejected/ended link
cannot be revived by replay. Existing relationships, requests, incidents and
monitoring bindings are preserved. This checkpoint adds no unlink/replacement
flow; existing linked Patients see their link rather than a send control.

For app-managed links the monitoring backend requires the exact accepted
source request, matching Patient/Caretaker and relationship ID. That request
version joins the existing atomic role/link/run guards on monitoring updates.
Changing/removing approval prevents subsequent authenticated monitoring access.
Explicit operator/synthetic fixture links retain their documented legacy
boundary; they are not relabelled as Caretaker-approved production grants.
Shared preparation labels new app-approved links
`link_source=authenticated_app_emulator_approval`; role profiles, records and
relationships remain emulator data, not verified production Firestore grants.

## Focused evidence

Seven new Python fake checks and two directly affected monitoring regressions
passed across focused runs. Coverage: request/pending denial/acceptance,
real processor preparation and native-ready API under that exact accepted link,
approval change and racing revocation denial, preserved typed request/profile
metadata, addressed-Caretaker/role/owner denial, idempotency and conflicts,
rejection and no revival of ended relationships, atomic disabled-profile race,
missing-only profile bootstrap, bounded owner query/foreign resource refusal,
and bearer-only HTTP routing. Sockets are blocked; no real Auth/providers or
saved emulator data are used. An initial pending-state helper exception was
corrected to explicit denial and that integration alone was rerun.

Eight selected Flutter/mock checks passed across focused runs: four new checks
cover the fixed bearer endpoint/role validation, Patient request/reopening an
accepted state, addressed-row acceptance/foreign-row refusal and late acceptance
after sign-out. Two affected checks cover family-contact persistence and the
native Patient owner binding. Two presentation checks cover entering/closing
links without account switching and notification navigation/cold start. The
native Start test now waits for its scroll layout before tapping. Scoped Dart
analysis is clean; the presentation debug APK built and was checked offline.

Artifact: `frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`
SHA-256: `0d3cadc5df7589c66a69c76826f4a06eab30545e7e3b10a01bf63d4d86499f52`.
Generated APK, logs, emulator state and manifests are excluded from the commit.
No new phone installation, real-login acceptance or live emulator/three-channel
receipt is claimed. Manual rehearsals remain paused. The agent did not read
credentials, request real Auth/OAuth, send FCM/email, mutate emulator/production
data, reset services, change billing/IAM or operate phone/browser UI. Hardware
and saved state stay preserved.

## Later manual setup/check boundary

Do not delete an existing relationship to force this test. Use a free existing
test Patient or a separately created test Patient Auth/live profile when ready;
the current earlier Patient's operator link is deliberately preserved.
The existing Caretaker local role/profile and account can be reused. For a new
Patient UID, an operator can create only a missing local role fixture without
creating a link, from application root in a free CMD:

```cmd
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"%EFRPS_PYTHON%" -m ai.verification.setup_patient_monitoring --create-missing-emulator-patient-profile --patient-uid "NEW_PATIENT_UID"
```

This refuses a conflicting profile and preserves any existing metadata/link.
It is a local operator bootstrap, not production registration. The earlier
`--create-missing-emulator-link` mode remains compatible for old fixtures but
should not be used to bypass the new request/accept rehearsal.

When checks resume, restart only the identified 18275 `--all-runs` backend,
retain its phone reverse mapping, and manually install the new named APK.
Open Caretaker link requests and copy its UID. In the free Patient's link
screen send to that UID; pending should not permit monitoring preparation.
Return to Caretaker, reload and accept the matching Patient/request. Return to
Patient and reload: linked state should survive app restart. Wrong Caretaker
must not see or accept the request; rejection should free the Patient instead.
No email/FCM send is required for these checks.

After acceptance, the existing `--prepare-patient-monitoring --patient-uid ...`
command derives the approved link and caretaker; it still needs a separate
operator preparation for a fresh synthetic incident and worker. Acceptance
alone starts no monitoring, dispatch or send. The usual family saved-contact,
location/readiness, five-minute delivery and one-attempt rules still apply.

Next planned boundary: Patient requests unlink, the current Caretaker decides,
and approval ends that exact relationship/revokes subsequent monitoring access
without deleting old incidents or changing the Patient's own history rights.

## Patient unlink request and Caretaker decision — 2026-11-10

The latest APK adds **Request unlink** under Patient **My caretaker link**.
The current Caretaker sees a separate **Unlink requests** section under
**Patient link requests**, with **Approve unlink** and **Reject unlink**.
Pending unlink retains the existing authorization policy; rejection restores
`linked` and keeps that relationship active. Approval ends that exact
relationship and makes the Patient free to send a later link request.

The same bearer `/v1/account-links` endpoint now accepts exact actions:

- `request_unlink` with `linkId`: verified Patient UID determines the actual
  current relationship; the displayed link ID is only a stale-screen check.
  A mismatched link returns 409 rather than targeting a later relationship.
- `approve_unlink` / `reject_unlink` with `requestId`: only the Caretaker
  recorded in that exact pending request can decide it. Neither Patient,
  another Caretaker nor a client-supplied owner/actor can decide for them.

Server-generated `appunlink_<uuid>` records use the existing `unlinkRequests`
model and typed timestamps. Request creation atomically records pending
unlink while keeping the current active link. Approval atomically marks the
request approved, marks the target relationship ended, clears Patient active/
pending pointers and disables only a monitoring binding with that Patient
and link. Every mutation conditions on observed state/request/relationship,
relevant account/approval versions and, when disabled, the exact binding
version. A racing rebind cannot produce a partial approval. Masked writes
preserve unrelated fields and history. Rejection changes only request/state
plus unchanged authority guards. Duplicate pending requests/decisions are
idempotent; replay of an old approval cannot end or disable a later link/run.

The overview now has `patientState`, `requests` and `unlinkRequests` fields.
The latter uses a separate owner-filtered, at-most-20 pending-candidate query
with the same participant/current-state validation. Patient pending-unlink
state carries its unlink request ID. The paired new APK and restarted 18275
backend are required; no new port/service, credentials or mapping is needed.
The screen retains existing lifecycle/account/menu fences, clears rejected
responses and never automatically retries uncertain mutations.

After the approval commit, subsequent authenticated monitoring session/view/
location/readiness calls deny access and the old binding is inactive. Native
monitoring already stops when its next backend contact reports 401/403/409;
this checkpoint does not add remote device-stop push or guarantee immediate
offline device UI changes. In-flight version changes fail closed. Patient's
active account and owner history rights remain: recent incidents and their
saved hospital response/dispatch timestamp can still be read. Clinical
documents, mappings and saved hospital runs are not deleted or rewritten.
Old Caretaker link authorization ends. Existing emergency responses are not
recalled, and no delivery attempt is reset or replayed by unlink approval.

This also supports an existing active operator-fixture relationship, so a
later deliberate user request/approval can end it without resetting emulator
data. It does not silently migrate/end any current link. Production roles,
production link writes and deployment remain outside this local demo scope.

### Focused evidence and artifact

Six new offline Python checks plus two directly affected approval/query
regressions passed across focused runs. The new integration uses the real
processor with fake identities/in-memory storage, publishes a completed case,
saves a hospital dispatch response, requests unlink, confirms pending access,
approves, checks monitoring denial/inactive binding and compares the entire
Patient incident/history projection and hospital run unchanged. Other checks
cover rejection, wrong Caretaker/role/owner, stale link denial, racing binding
change with no partial approval, approval replay after relink, legacy fixture
unlink and owner-bounded query shape. Its initial test-only hospital call
omitted the required run argument; that call was corrected and the integration
passed. The six new checks were rerun after adding the stale-screen guard.

Six selected mocked Flutter checks passed: three new cases cover Patient
request/pending/free reload, Caretaker approve/reject plus foreign-row refusal,
and late approval after sign-out. Three affected regressions cover existing
Patient/Caretaker linking and history reopening without a current run.
Scoped Dart analysis is clean. Native denial-stop behavior was inspected in
existing code; it was not exercised on a physical phone for this checkpoint.

The presentation debug APK built once and was checked offline. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`;
SHA-256 `7eb3c5df981074df160e3d8902213c9ef029a1593610ebe6961cf2d836748bd1`.
No installation, live Auth/unlink acceptance, device stop timing or physical
history reopening is claimed. No agent credential access, provider send,
emulator/production write or service reset occurred. Tests block sockets and
use temporary journals only. Saved data, running services and unrelated
changes are preserved; hardware stays paused. Generated APK/state/logs are
excluded from the checkpoint.

When manual checks resume, restart only the identified existing 18275
`--all-runs` backend and manually install the paired APK. On the currently
linked Patient request unlink; pending should keep its link, and only the
current Caretaker should see the request after reload. Reject once if checking
that path, then make a new request and approve. Reload Patient: it should be
free, old monitoring should be denied and **Recent emergencies** should still
open the same saved incident/response. No new emergency, email or FCM send is
required. Do not delete/reset old links or clear attempts to force the test.
These steps remain pending, not completed manual evidence.

Next planned boundary: a Caretaker list of currently linked Patients, verified
against exact active relationship/state, so accepted Patients remain visible
after the request disappears and an approved unlink removes their access.

## Caretaker active linked Patients — 2026-11-10

**Caretaker alerts → Patient link requests** now starts with **Linked
Patients**. A newly accepted Patient appears in the acceptance reply and
remains discoverable after reopening the screen/app. A pending link request
does not appear in this list. Pending unlink stays visible with **Unlink
pending**; rejection returns the row to **Linked**. Approval removes it from
the same reply and future reads. The list shows only Patient display name,
UID, exact current link and link phase. It adds no clinical-record, location,
monitoring-health or patient-selection access endpoint.

The existing bearer `/v1/account-links` overview now includes `linkedPatients`
alongside `patientState`, `requests` and `unlinkRequests`. Patient-role replies
always contain an empty linked list. For a Caretaker the backend queries at
most 20 active relationship candidates with that verified caretaker UID,
ordered by document ID. It reuses `patient_link` to validate both active
profiles, the exact current Patient state/relationship and the accepted source
request for app-managed links. Candidate versions must match observed records;
all authority versions are checked again before replying. Another Caretaker,
disabled profile, stale relationship/state or missing app approval cannot
expose the Patient through this list. Existing operator relationships retain
their explicitly local fixture boundary. This is not production link-role
verification or a full paginated roster; filtering may produce fewer than 20
rows. The read path makes no writes, starts no monitoring and sends no alerts.

While the Caretaker links screen is active and foregrounded, a 15-second timer
requests a fresh overview. Its pending read keeps existing rows displayed;
failed access/validation clears protected data. Manual reload remains. A link
or unlink action supersedes any pending refresh; older replies cannot restore
stale rows. Account, lifecycle and menu changes clear the list and invalidate
late replies; dispose cancels the timer. This is foreground refresh, not
background push or a promise of immediate offline display changes. Backend
access revocation remains immediate on the existing approval commit.

### Focused verification and boundary

Five new Python fake checks plus two directly affected approval/history
regressions passed. They cover accepted visibility after service recreation
with writes blocked, pending-link exclusion, pending-unlink retention/rejection
and approval removal, wrong owner/disabled profile/stale state/unapproved link,
relationship revocation before reply, and bounded owner-filtered query shape/
foreign resource refusal. The reused unlink integration still preserves the
saved incident/hospital dispatch response while revoking monitoring. Fake
identities, blocked sockets, in-memory storage and temporary journals were
used; no live emulator or real Auth result is claimed for this new list.

Five selected mocked Flutter checks passed: three new checks cover acceptance
through unlink removal/reopening, quiet refresh retaining rows then rejecting a
foreign-owner response, and late refresh after sign-out. Two affected checks
cover Caretaker link acceptance and unlink decisions. The acceptance test waits
for its scroll layout before tapping the control now below the roster.
Scoped Dart analysis is clean. The presentation debug APK built once and was
checked offline; no unchanged suite or extra rehearsal was repeated.

Named artifact: `frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`
SHA-256 `f4c8629bde411d965797a8fd4b7a59d915976c99f826cd22d4ad6220de6caedc`.
The generated artifact is ignored, not committed. No phone installation,
live-login roster, real acceptance/unlink or measured physical refresh latency
is claimed. The agent did not read credentials, call real Auth/OAuth, send
FCM/email, write emulator/production data or restart existing services. Saved
state and unrelated changes remain preserved; hardware stays paused.

When manual checks resume, restart only the identified 18275 `--all-runs`
backend and manually install the paired APK; no extra port/window/send is
needed. In Caretaker open the request screen and compare **Linked Patients**
against the current accepted link. A new acceptance should add that row;
pending unlink should retain it and approval should remove it. Reopen the
screen/app to reload saved state. Changes made elsewhere should appear on a
foreground refresh or **Reload link status**; wrong Caretaker must not see
the Patient. Do not reset/deactivate a saved link just to populate a test.
These are optional later checks, not completed manual results.

Next planned boundary: open a selected linked Patient's recent emergencies
and latest saved hospital response through a fresh exact-link access check,
reusing existing incident readers rather than granting access from list IDs.

## Selected linked Patient emergency history — 2026-11-10

Each **Linked Patients** row now has **Open Patient emergencies**. Caretaker
can open that Patient's recent completed emergencies, select an incident and
read its latest saved assigned hospital, response/status time and dispatch-
reported timestamp. The screen reuses the existing validated Patient history
view and hospital-response projection. It adds no monitoring controls,
location/contact display, acknowledgement, dispatch action or provider send.
Saved hospital reports do not prove actual ambulance movement or arrival.

The existing bearer `/v1/account-links` endpoint adds exact actions
`patient_recent` with `patientUid`/`linkId`, and `patient_history` with those
fields plus `fallDocumentId`. Token verification determines the acting UID;
only an active Caretaker may call them. Each request checks both profiles,
the exact current relationship/Patient state and accepted app-link approval
before reading, then rechecks all observed authority versions before replying.
Patient/link IDs are selectors, not grants. Responses echo the selected
Patient/link around the canonical history payload; the UI validates both as
well as the Caretaker owner/role envelope before displaying it.

History further requires the original validated emergency alert under that
same link for every incident. The adapter reuses the existing authorized
incident reader and completed-history reader, validates matching clinical
resolution fields and observes the alert/hospital/workflow versions. Thus
current access alone does not transfer a previous link's incidents: even the
same Caretaker with a newly accepted link cannot read the earlier link's
history through this view. Patient's own history policy is unchanged and
continues after unlink. Pending unlink still authorizes the original link;
approval revokes both new reads. No delivery attempt/active enrollment is
required to read a valid saved incident, and no attempt is created/reset.

The bounded query remains the latest 20 completed Patient workflow candidates,
filtered by original-link alert and record validation, so fewer than 20 items
may be shown. It is not a complete paginated archive. A prepared, untriggered
monitoring fixture remains hidden by the existing history validation. The
history path is read-only and never executes routing or restarts old monitoring.

Caregiver list/detail views recheck every five seconds while active and
foregrounded, preserving displayed rows/details while a read is pending.
Denied/malformed replies clear protected history. Selection, closing the
history, switching area/account and app lifecycle changes invalidate older
replies; the roster's polling pauses while the selected view is open. Returning
to the roster fetches it again. These are bounded foreground reads, not remote
push revocation or a guarantee of immediate offline screen changes. Patient
owner history continues to use its unchanged Patient endpoint/credentials.

### Focused evidence and artifact

Five new offline Python checks and two affected owner-history/roster checks
passed. The new fixture uses the real processor with fake identities/storage
and temporary journals. Checks verify exact incident/hospital response and
dispatch time, service recreation/read-only behavior with writes blocked,
wrong account/role/owner/Patient/link/fall denial, original-link history not
transferring after same-Caretaker relink, pending-unlink access then approval
denial while Patient history remains, mid-read revocation discarding a reply,
and altered alert exclusion. Sockets are blocked; no live Auth, emulator read
or provider receipt is claimed by these checks.

Six selected mocked Flutter checks passed: three new cases cover roster
selection through saved incident/response, quiet list and detail refresh
retaining content then clearing a changed-link reply, and late detail reply
after sign-out. Three affected cases cover Patient owner history reopening/
wrong-owner refusal and roster acceptance/unlink behavior. Scoped Dart
analysis is clean. The named presentation debug APK built once and was checked
offline: `frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `47cce9a5daf948c0b5b2133a4abc4420ae9a29337da52b717dd6ae72f3904777`.

No new phone installation, live-login selected history or physical refresh/
unlink check is claimed. Hardware stays paused. No agent credential access,
real Auth/OAuth, FCM/email send, emulator/production write or service reset
occurred. Saved state and unrelated changes were preserved. Generated APK,
logs, manifests and emulator exports are excluded from the checkpoint.

When manual checks resume, restart only the identified 18275 `--all-runs`
backend and manually install the paired APK; no new port/window/send is
needed. In Caretaker open **Patient link requests**, select **Open Patient
emergencies** for a currently linked Patient, then open an existing completed
case published under that link. Compare incident ID and saved hospital
response/dispatch timestamp where present. A new link may correctly have no
history even if the Patient owns old cases. Approved unlink should deny the
selected view on its next read, while Patient's own history remains. These
are optional later steps, not performed checks; do not reset or resend old
incidents to populate a list.

Next planned boundary: search/select an active Caretaker by name using the
existing directory model, reducing manual UID entry in Patient link setup.
That directory integration is not part of this checkpoint.

## Patient Caretaker name/email search — 2026-11-10

Patient **My caretaker link** replaces the manual Caretaker UID input with
**Caretaker name → Search Caretakers → Select → Send link request**. Each
result shows the published display name and account email, so two Caretakers
with the same name remain distinct. The selected UID stays an internal
selector; the request includes its directory revision. A changed/hidden
entry requires a new search/selection rather than silently targeting another
account. Editing the query clears results/selection. Account, lifecycle and
menu changes discard late replies. Existing link approval, monitoring,
unlink and history authorization are unchanged.

### Owner publication and local authority

Caretaker **Patient link requests** now offers **Publish name and email**
and **Hide from Patient search**. Publication is an explicit owner action.
The UI uses that signed-in account's read-only live profile name/email; the
backend requires the email to match the email from the fully verified ID
token. Only this publication action uses `verify_directory()` to project
UID plus email after the existing signature/project/issuer/expiry/revocation
checks. Ordinary `verify()` remains UID-only. No arbitrary token claims,
passwords or tokens are stored or returned, and no extra account lookup is
introduced. Signed account email is an account identifier, not proof of
mailbox ownership or a guarantee it remains current forever. It is the last
owner-published value; an email change requires republication.

This avoids presenting the local operator profile's synthetic placeholder
email as the real Caretaker account email. The new authenticated local
directory stores only the owner's projection in `caretakerDirectory/{uid}`
with `emailSource=verified_id_token`. Publishing merges known fields and
preserves existing metadata/timestamps. Hiding marks the entry inactive;
it does not delete an account or end a link. There is no automatic migration
or publication of existing name-only entries. Caretaker publishes once before
a Patient can find that entry; Patient cannot publish another account.

The existing bearer `/v1/account-links` API on 18275 adds exact actions
`search_caretakers` (`query`), `publish_directory` (`displayName`, `email`),
and `hide_directory`. Search requires an active Patient profile; publication/
hiding requires an active Caretaker profile. Search is a trimmed,
case-insensitive name-prefix query of 2–100 characters, bounded to 20 active
opted-in entries. Every row also requires an active Caretaker profile; versions
of the caller and returned entries/profiles are rechecked before replying.
This is a prefix directory, not an unrestricted account/email listing or a
paginated full archive. Generic account email domains are accepted, including
Gmail; passwords are never requested in a result.

The new `request` shape includes `caretakerUid` and `directoryRevision`.
The backend rechecks that selected published entry and atomically guards it,
both profiles and Patient state with the new request. Legacy UID-only API
requests remain for existing fixture compatibility; the Patient UI has no
manual UID input. Hiding controls discoverability, not an existing link or
the separate requirement that the addressed Caretaker accept a request.
The production public directory model/Firestore rules remain unchanged;
these email-bearing entries belong to the local emulator demo, not a newly
deployed public email directory or production role/link verification.

### Focused evidence and artifact

Nine focused offline Python checks passed: five directory checks cover
duplicate names/distinct emails and exact selected-account acceptance,
publication email/owner/role validation, hidden/disabled/unpublished entries,
stale selection refusal without a request write, read-only search, metadata
preservation, racing hide, and fixed bounded emulator query/resource validation.
The other four are affected UID-only verifier, local cryptographic signature/
email projection, invalid-signature/issuer/audience and addressed-link checks.
All identities, storage and transport are fake/local cryptographic fixtures;
there were no live Auth requests or emulator writes.

Six selected mocked Flutter checks passed: duplicate-name/email selection
sends the exact internal UID/revision, query editing/sign-out discard stale
results, a stale selected request requires reload/reselection, owner publish/
hide bodies, and affected Patient request/reopen and Caretaker unlink flows.
Scoped Dart analysis is clean. The presentation debug APK built once and its
package metadata was checked offline. Named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256 `cc931550eb86835a44bdb1ae139d4b3566e327f2360c3df6c38298a8c743b351`.

No new installation, live directory publication/search/link acceptance or
phone result is claimed. No agent credential read, real Auth/OAuth request,
provider send, emulator/production write, service reset or billing/IAM change
occurred. Saved state and unrelated changes remain preserved; hardware stays
paused. Generated APKs, logs, tokens and exports are excluded from Git.

When manual checks resume, restart only the identified 18275 `--all-runs`
backend and manually install this paired APK. Caretaker opens **Patient link
requests → Publish name and email** once. A Patient with free link state opens
**My caretaker link**, types at least two starting name characters, searches,
checks the email, selects and sends; the addressed Caretaker accepts normally.
An existing accepted link does not need replacing just to test discovery.
These steps are planned manual verification, not a completed result.

Next planned boundary: a short paired-APK/backend rehearsal of name/email
selection through Caretaker acceptance and Patient monitoring access, using
the existing link-authority checks. No new hardware work or sends are needed
to verify that boundary.

## Manual continuation checkpoint — 2026-11-10

Recovered the latest messages from **Review Android enrollment demo** after
the conversation stopped responding. Implementation baseline is `6b52185`.
The following results are user-reported, not agent-observed phone/emulator
checks or screenshot-supported evidence:

- APK replacement installation returned `Success`.
- Restarted backend reported `authenticated_hospital_ready port=18275 run_id=all`.
- Caretaker published name/email and saw the expected searchable-by-Patients
  confirmation.
- Patient **My caretaker link** displayed `Link status: linked`.

The last message also asked about showing name/email after two search letters.
Do not treat that question as confirmed live search/selection evidence.
Source inspection confirms a case-insensitive name-prefix search with at
least two characters, submitted using **Search Caretakers**. The current UI
renders search/selection only when Patient state is `free`. Directory
publication does not create a link; the reported existing `linked` state
does not establish that this new directory request/acceptance flow was tested.
Phone port mappings were instructed previously, but their exact output has
not been independently verified in this continuation.

Next manual boundary: preserve the existing link; open **Caretaker alerts →
Patient link requests**, use **Reload link status**, and check **Linked
Patients** for the intended Patient. If present, **Open Patient emergencies**
can inspect saved cases for that exact link. An empty history may be valid
when no completed incident belongs to that link. New directory selection and
acceptance remain pending for a free-state Patient; do not unlink the existing
Patient merely to populate that check. Monitoring execution, provider sends,
and physical hardware are not part of this read-only roster/history step.

This checkpoint changes documentation only. Existing automated/mocked
evidence above is reused; no test suite or APK build was rerun. No agent phone
UI action, credential read, service restart, emulator mutation, or provider
send occurred. Saved services/state and unrelated local changes are preserved.

### Linked Patients roster manual result — 2026-11-10

The user confirmed that the Patient is visible in the Caretaker's **Linked
Patients** list. This is user-reported manual evidence only; no screenshot or
agent-observed phone/backend verification was supplied. It completes the
existing-link roster visibility check, not a new directory request/acceptance
test or an unlink/revocation test.

Next manual step: select **Open Patient emergencies** on that Patient's card.
If cases appear, choose **Open saved emergency** and inspect the incident and
saved hospital response. **No completed emergencies available.** may be valid
for a link with no eligible completed cases; **Patient history unavailable.
Reload or check your account.** is a separate error to investigate. Selected
history and response display remain pending. Hardware remains paused.

Documentation-only checkpoint; source inspection verified the exact screen
labels. Prior automated/mocked evidence is unchanged, so no suites or build
were rerun. No credentials, sends, service changes, or emulator mutations.

### Manual-check closure and next development boundary — 2026-11-10

After the selected-Patient history instructions, the user reported that tests
were done and asked to move on. Record this as user-reported completion of the
manual checks; no exact incident, empty-list outcome, hospital response, or
dispatch timestamp was supplied. Do not infer those specific outcomes or claim
new directory acceptance, unlink revocation, or physical delivery evidence.

Source review confirms the next remaining usability gap: the authenticated
Patient `session` action requires an existing active `patientMonitoringBindings`
record and prepared workflow. The current preparation entrypoint is the
operator CLI `--prepare-patient-monitoring`. Proposed next development milestone
is authenticated app-managed monitoring-session preparation, with exact-link
verification, safe reuse/idempotency for repeated requests, preservation of
previous incidents, and explicit separation from fall triggering/provider
sends. Preparation must account for the existing per-run worker lifecycle;
creating a binding alone must not be presented as ready monitoring.

This is a planned boundary, not implemented functionality. Hardware remains
paused. This documentation checkpoint reuses prior test evidence; no suite,
build, service restart, credential access, emulator write, or send occurred.

### Approved link to app session preparation — 2026-11-11

The planned app-managed preparation boundary is now implemented. Patient
reserves/reuses a local demo session through the 18275 bearer endpoint; every
request requires the current active link and exact accepted source request
for app-managed relationships. Worker preparation guards the same authorities,
and fresh run-bound worker readiness is required for the new managed session.
Repeated/overlapping requests reuse the winner; uncertain preparation is not
regenerated. Explicit ended-session renewal preserves old case/history records.
Link request/accept/unlink authority and production-role boundaries are unchanged.

Six new and two affected offline Python checks, six selected mocked Flutter
checks and scoped analysis passed across focused runs; the paired APK built
once. No new live link, app preparation, physical worker-stop or provider
result is claimed. The [canonical preparation record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#app-prepared-monitoring-sessions--2026-11-11)
documents the dynamic worker, fake/live distinction, commands, artifact hash
and conservative crash-recovery limits. Hardware remains paused. Next planned
boundary is the brief manual fake session preparation/reuse/readiness rehearsal.
