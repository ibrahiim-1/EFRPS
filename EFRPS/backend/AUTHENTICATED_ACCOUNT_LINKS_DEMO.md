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
