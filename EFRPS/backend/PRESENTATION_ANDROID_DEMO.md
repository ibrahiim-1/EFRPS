# Single presentation APK

## Patient and Caretaker account tools

Patient and Caretaker sign-in now offers **Forgot password?** with Firebase
Auth reset links. The shared signup screen requires an exact password
confirmation before creating an account. Signing in to resume account setup
uses the existing email and password fields.

**Edit profile** saves the signed-in Patient or Caretaker's full name through
the local account backend. A verified-email token and active profile are
required. UID, login email, role, and account status remain read-only.
An existing Caretaker search listing uses the new name after save and keeps
its visibility setting. Linked account identities and active Patient
monitoring sessions keep the same identifiers.

All 115 focused Flutter tests passed with fake Auth and transports, checking signup mismatch
and success, both role entry points, reset requests, profile confirmation, and
the surrounding account flows. The final 67-test rerun also checked monitoring
readiness during a name edit. Dart analysis was clean. The focused Python suite covered
38 cases including authorization, field restrictions, and concurrent
deactivation. A separate Firestore emulator with synthetic records confirmed
the profile and directory writes are atomic and preserve an absent listing.

The debug APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-account-tools-debug.apk`.
Its SHA-256 is
`e62101bb354d2345822856f724eacca2efac27e424924440b57195469304ac5c`.
The APK label is **EFRPS** and its package ID and signing certificate match
the prior presentation APK. The next phone check is to restart the
authenticated backend on port 18275, install as an update, and verify both
profile editors and a reset email using accounts the operator controls.
Real reset-email delivery and physical phone verification are pending.

## Report-to-demo review

The operator reported testing the final branding APK on the phone. The
22 November 2026 review compared the 71-page report in `REPORT/` with the
presentation source at `842a4a5` and reused the recorded physical-device,
emulator, mocked, and offline evidence. The review covered the text, 13
diagrams, 18 interface panels, nine tables, and all 28 functional requirements.

The as-built flow uses MPU6500 over I²C, an ESP32-C3 BLE stream, and
Windows Python inference. The Android interface uses the local authenticated
backend and Firestore emulator. The phone demo covers a 20-second fall prompt,
controlled family email, Hospital routing and reported response, and
authorised Caretaker incident history. Caretaker push uses the fake delivery
path in that BLE run.

Update the report architecture and consent sequence first. The Patient
initiates the link and the Caretaker decides. Document daily activity and risk
summaries, the unavailable paired UCI/shuffling path, and the presentation
limits around password reset, profile editing, all-outcome history, and
Hospital/Admin review notes. Use the existing tests and recorded phone
checks to support the implementation and evaluation chapters. The report
PDF and application source were kept intact in this review.

## EFRPS launcher and splash

Android displays the app as **EFRPS**. The launcher uses the heart from
the supplied EFRPS artwork, with an adaptive icon and density-specific
fallbacks. Android shows the heart during launch. The presentation entry
point then displays the full EFRPS wordmark while startup runs, holding it
on screen for at least 700 ms on successful startup. Startup errors still
reach the existing error screen.

The updated launcher artwork and splash asset were visually inspected.
All 71 focused Flutter tests passed and analysis of the changed Dart files
was clean. The APK build verified the **EFRPS** label, adaptive launcher
icon, and bundled splash artwork. Its application ID and signing
certificate match the previous APK for an in-place update.

The debug APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-efrps-branding-debug.apk`.
Its SHA-256 is
`d74e16a0178524209cfd47645090e46faabebc279c7644d3492005f134d71119`.
The operator reported completing the preceding Caretaker recent
emergencies check. The next phone check is to install the branding APK as
an update, confirm the launcher is named **EFRPS**, and cold launch it to
verify the splash leads to the existing Demo menu.

## Notification shade and Android Back

Temporary Android focus loss keeps the current Patient, Caretaker, or
Hospital/Admin screen open. Returning after the app actually went into the
background still rechecks access, and account changes still clear protected
views.

Android Back closes the innermost screen. In Patient history, it goes from
**Saved emergency** to **Recent emergencies**, then to the **Patient
dashboard**, then to the **Demo menu**. Caretaker screens use the same
one-level behavior. Hospital/Admin Back continues to pop its nested routes.

Automated verification used mocked Android lifecycle and Back events.
All 141 focused Flutter tests passed and analysis of the changed Dart files
was clean. The next check is on the Android phone. Pull down and dismiss the
notification shade on the Patient dashboard and an open history page. Then
use the phone's Back gesture to verify the history sequence. Repeat the shade
check in **Admin → Manage accounts** with a search entered.

The debug APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-navigation-fix-debug.apk`.
Android build tools verified the package and launcher. Its SHA-256 is
`2c39d707fe9ab6dc736846444bc3780b5ad17c03834f9362a3d3934da0b027c2`.

## Admin pages stay open during account checks

The presentation client confirms the account profile every 15 seconds.
Equal, server-confirmed identities and profiles now retain the existing
ready session, so an open **Manage accounts** page keeps its navigation and
search text. A change in account eligibility still closes protected pages.

A Flutter regression reproduced the redirect with an unchanged Admin
profile. After the fix, **Manage accounts** and its search text survived two
15-second checks, and a subsequent inactive profile closed the page. All
82 focused Flutter tests passed and scoped analysis was clean. On the phone,
the operator confirmed that **Manage accounts** stayed open throughout the
35-second check with the 18275 port mapping in place.

As part of the operator-led cleanup, the user reported deleting the prior
Patient, Caretaker, and Hospital accounts. A read-only local emulator check
confirmed 18 Patient tombstones, three removed Hospital registry records,
and the existing active Admin in the prior state. It also found one inactive
Caretaker profile. After a laptop crash, the operator started a fresh local
emulator, recreated the existing Admin's local role, and reported a
successful fresh-state export. A read-only check confirmed one active Admin,
zero other profiles, and zero Hospital registrations in the new emulator.
Firebase Authentication was not read for these checks.

The debug APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-admin-refresh-fix-debug.apk`.
Its SHA-256 is
`899b48d0d8a45beb54ef472c9f259560d49998314d6dbd46f1b0e2b01df14a84`.
The operator reported completing Patient and Caretaker signup, email
verification, and sign-in on the phone. Read-only checks confirmed one
active Patient profile and one active Caretaker profile in the fresh
emulator. The operator accepted the first link and saw the Patient in
**Linked Patients**. A read-only check confirmed the active relationship.
The operator submitted the PAF Hospital Unit 2 registration, saw it pending,
and approved it from Admin. The operator then reported adding and approving
Shifa International Hospital. A read-only check confirmed exactly two
Hospital registrations. Both were approved and active, had valid
coordinates, and were bound to active Hospital accounts.

### Two-hospital BLE rehearsal — 2026-11-22

The operator triggered a controlled BLE incident and saw PAF Hospital Unit 2
assigned first. The operator received the family email in Gmail and matched
its Incident ID. The backend recorded the live email attempt as accepted
and the fake Caretaker push attempt as refused.

A read-only emulator check matched the operator's phone location to the
incident's saved coordinates. Recomputing the straight-line distances from
the saved Hospital coordinates ranked PAF first at 8.69 km and Shifa second
at 9.03 km, matching the incident's stored candidate order. PAF timed out,
then the demo workflow recorded Shifa's acknowledgement and dispatch status.
The checkpoint stores the test result without the Patient's GPS coordinates,
mailbox details, or incident identifiers. The next check is whether the
Patient and Caretaker views show the same saved Hospital outcome.

The operator then approved CMH as a third Hospital. A separate read-only
check confirmed that CMH is active, has valid coordinates, and is bound
to its Hospital account. All three registrations are eligible for fresh
incidents. The earlier incident retains its two-Hospital candidate order.

The operator exported the updated presentation state to
`%LOCALAPPDATA%\EFRPS\presentation-demo-20261122`. A read-only file check
confirmed the export manifest and Firestore metadata file. The snapshot has
yet to be restored in a rehearsal. The operator deferred incident testing
with all three Hospitals.

## Permanent account deletion

In **Admin → Manage accounts**, find a Patient or Caretaker by name or account
ID. Deactivate the account, then open **Delete account**. In **Registration
approvals**, the action is available in the details of a pending, rejected,
archived, or otherwise inactive Hospital request. An active Hospital must be
deactivated first. The confirmation identifies one exact account and shows
its current Firebase login email when present. Admin accounts are protected.

Firebase Auth deletion removes the login, allowing the same address to
register a fresh account with a new UID. Local-only records can be removed
after the reader confirms they have no Firebase login. In the emulator the
account is reduced to a tombstone that prevents reactivation, Hospital
bindings are disabled, and deleted Caretakers are detached from their
current Patient links. Historical incidents remain. This is account
management, with historical records retained.

The regular CMD 3 command with the Auth reader can remove local-only records.
For live deletion from the app, append the optional argument
`--auth-delete-credentials "C:\path\outside-repo\auth-delete.json"`
to the existing `--all-runs` command. Supply a separate credential for the
same development project with `firebaseauth.users.delete`. Keep the existing
reader for token verification and for checking the exact UID. Firebase
permissions are managed separately. The UI can finish local removal after a
project operator deletes the exact matching UID in Firebase Authentication.

If deletion is interrupted, the reserved account stays inaccessible and
appears with **Finish deletion**. Reload, preview the same account and confirm
again. If the login was already removed, the service finishes local removal.
Review one disposable account first, check that its old login fails, and
verify that the same address can register to a new account. Perform the
defense setup with controlled email addresses and meaningful display names.

The integrated in-memory test used mocked logins to verify active-account
refusal, exact confirmation, login removal, retry after a lost Auth response,
Hospital binding deactivation, and retained incident and relationship records.
All 54 focused Python checks and 89 Flutter checks passed. Flutter analysis
was clean. A physical-phone deletion and live email reuse are pending. No
existing account was removed during verification.

The debug APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-admin-delete-debug.apk`.
Its SHA-256 is
`f3b19b4496845f15f6d09e37e56b5f7b57cf9709b71cdad6e24dccca5d85e7dc`.

## Self-registration and Admin account management — 2026-11-21

The presentation menu and role sign-in screens open **Account registration**.
The setup screen uses its own Firebase Auth session. The operator creates an
account, requests and opens the email-verification link, then checks account
status and selects Patient, Caretaker, or Hospital. App profiles are written
to the existing local Firestore emulator by the authenticated port-18275
backend. The verifier requires a verified email for new profiles. Role
workspaces keep separate sign-ins and read the same local account status as
the backend. Existing fixture profiles stay in place.

- Patient and Caretaker can complete their own profiles. The existing
  approved Patient–Caretaker link still controls access to Patient records.
- A Hospital representative submits the existing form under their verified
  account email. The request stays pending until Admin reviews it. Approval
  updates the directory, account profile and account-to-hospital binding in
  one storage transaction. A rejected applicant sees the review status.
- Admin can use **Manage accounts** to deactivate or reactivate Patients and
  Caretakers. **Registration approvals** manages Hospitals. Inactive or
  rejected Hospitals can be archived and restored. A restored hospital
  remains inactive until Admin activates it. Past incident references remain
  available. Permanent deletion is outside this milestone.

The integrated in-memory rehearsal covered email-verification requirements,
role restrictions, reactivation, Hospital binding on approval, and archive
and restore. All 47 focused Python checks and 98 Flutter widget and account
checks passed. Scoped Flutter analysis was clean. A read-only check of the
running Firestore emulator confirmed the existing Patient, Caretaker and an
active Admin fixture. Physical-phone account creation, verification email
receipt and the full Admin rehearsal remain pending.

The debug build is
`frontend/build/app/outputs/flutter-apk/app-presentation-registration-admin-debug.apk`.
SHA-256:
`7b4c60ae41b0bbedd472bb05341e18717657cb956e985c2648f4ac0e45d70e0b`.

### One-phone rehearsal

Keep the saved Firestore emulator and existing ADB reverse for 18275. Install
the registration APK and restart the existing CMD 3 authenticated backend
with its usual `--real-auth --all-runs` options. The role screens require the
updated backend for their account-profile check.

1. Open **Create account or register a hospital**. Use controlled test inboxes
   with separate Firebase accounts for Patient, Caretaker, and Hospital. Link
   the Patient and Caretaker through the existing approval flow.
2. Submit the Hospital request and check that the Hospital account is pending.
   Switch the Hospital/Admin workspace to the existing Admin account, approve
   the request, and sign back into the Hospital account to check access.
3. Use the Admin workspace to deactivate and reactivate a test Patient or
   Caretaker. Deactivate and archive the test Hospital, then verify it appears
   under **Archived** and is outside the active directory. These checks do not
   require the wearable or a BLE emergency.

## Admin registration Back fix — 2026-11-21

The user reported a black screen after opening **Register a hospital** from
**Hospital requests** and going back. The registration form was closing the
presentation app's outer route. The form and submission receipt now return
through the navigator that opened them. Android Back closes the current
Hospital/Admin page first and returns to the demo menu from the dashboard.

A mocked presentation test reproduced the failure before the fix. It now
checks that both Back controls return to the same filtered requests list
without submitting a registration. The Admin, presentation, emulator and
registration suites passed 77 widget tests, and static analysis passed for the
four changed Dart files.

The debug build produced
`frontend/build/app/outputs/flutter-apk/app-presentation-admin-back-fix-debug.apk`
with package `com.example.efrps_mobile` and SHA-256
`60904b22fa709f6aa76d4f1debace5a58cbe60f6364091f4ac8acb81218f2996`.
The operator reported completing the phone retest after receiving the updated
APK and the **Register a hospital** Back checks. The next hardware check is
timed sitting, standing, and normal walking with the lower-back mount and
portable USB power, as described in the
[BLE Patient rehearsal](BLE_PATIENT_PHONE_REHEARSAL.md#physical-upright-bench-check-2026-11-20).

## FYP prototype layout refresh

The presentation frontend follows Chapter 4 figures 4.8–4.14 of the
[40% FYP report](../REPORT/EFRPS-Report-%2840%25%29.pdf). The existing login
and registration forms already follow the mock-up layouts. The workspace menu
and authenticated screens now use the same white, teal and navy palette.

- Patient monitoring, last recorded activity and risk each have their own
  panel. The risk card expands for contributing observations and coverage.
  History shows UTC daily totals and marks days with unavailable data. The
  active fall prompt has a dedicated view with the timer and response actions.
- Linked Caretakers see activity and risk alongside linked Patient names.
  Emergency history puts the event outcome and Hospital response first, with
  exact references and timestamps under Incident references.
- Hospital details group the emergency reason, response and location. The
  Admin list opens on Pending and offers Approved and Rejected filters. Review
  actions appear with the submitted request details.

The live views use existing application data. The prototype's example activity
timelines, per-factor point totals and free-text Hospital or Admin notes would
require additional endpoint data. The app continues using the existing
response actions and relationship workflow.

Verification covered 145 Flutter widget tests across the role screens,
presentation menu, Hospital emulator, registration and standard app widgets.
Static analysis found no issues in the changed Flutter source. Local phone-size
renders checked Patient monitoring, the fall prompt and Admin review with
test fixtures. The debug build produced
`frontend/build/app/outputs/flutter-apk/app-presentation-prototype-debug.apk`
with package `com.example.efrps_mobile` and SHA-256
`2e3ac3f211659cdf9f2b869a4f5da84a36c7b8b6a2fc876ea41dc20ae645f4dc`.
Install over the existing presentation app and verify the screens with the
current demo services. Physical phone verification is pending.

## Caretaker linked Patient cards — 2026-11-21

The Caretaker dashboard shows one card for each linked Patient with their name
and link status. Open a card to see that Patient’s last wearable activity,
fall risk estimate, expandable 7-day history, and recent emergencies. The
screen validates the selected Patient and link before requesting activity or
emergency data, and clears the details when a refresh finds the link is gone.

The user reported that Patient monitoring, activity, risk, and the expandable
7-day history worked on the installed prototype APK. The Caretaker changes
passed 60 Flutter widget tests across the authenticated role and presentation
suites. Mocked responses verified that the roster issues only an overview
request, the selected card reads data for the matching link, and a stale or
revoked link cannot display Patient details. Static analysis passed for the
three changed Dart files.

The debug build produced
`frontend/build/app/outputs/flutter-apk/app-presentation-caretaker-details-debug.apk`
with package `com.example.efrps_mobile` and SHA-256
`d30719831f2bc2cace476190929e785cac1ea7c23a7196af0492b2513bf64bb0`.

The user reported completing the phone check for the named APK after the
Linked patients, Patient details, 7-day history, and return-to-roster steps.
The user then reported that the incident ID and dispatch time for the saved
case matched in the Hospital and Caretaker views on the phone. The next check
opens **Admin dashboard → Registration approvals** to verify the request
list, status filters, and request details on this APK.

## Inactive session recovery APK — 2026-11-16

The first BLE install was user-confirmed, but an ended recorded/fake run with
stale worker heartbeat kept Patient Prepare waiting/checking. Read-only emulator
diagnosis and source review confirmed a client deadlock hiding the existing
backend-checked next-session action. Fixed the inactive preparation selector/
explicit renewal UI without granting monitoring readiness or auto-relabeling.
TWO focused widget regressions passed; affected page/test analyze clean (25.5 s).
No backend/source contract, saved history, firmware or sender change.

Recovery presentation build passed (11.1 s), saved as
`frontend/build/app/outputs/flutter-apk/app-presentation-ble-recovery-debug.apk`,
166606289 bytes, SHA256
`4e67c479e2715ff1a311cd02dd2d85ecab78004d0ffe102b5cadbe63bc870e0e`.
aapt confirms same package/version, previous named BLE/presentation APKs remain.
Agent did not install/open phone, reset data, restart services, read credentials,
send messages or mutate emulator state. Recovery installation/UI/BLE/model
results remain pending. CMD 1/3/4 can stay running; install with -r and explicitly
Prepare next demo session after the inactive-worker message. Updated guide:
[BLE_PATIENT_PHONE_REHEARSAL.md](BLE_PATIENT_PHONE_REHEARSAL.md).

## BLE-capable build prepared — 2026-11-16

Built the existing presentation entry with the documented debug flags below
and --no-pub, including the previously analyzed Patient ble_sensor whitelist/
label that had not yet been built. Gradle assembleDebug passed (42.9 s).
Preserved older named presentation APK; new named artifact:
`frontend/build/app/outputs/flutter-apk/app-presentation-ble-demo-debug.apk`,
166606675 bytes, SHA256
`178205cbe28fc43c29567e35a86b3bd913b8e7c0d0d8cb6783a1b37d2d3e32fd`.
aapt confirms com.example.efrps_mobile, versionCode=1/versionName=1.0.0.
No APK is committed, agent install/device/radio/credential/service operation or
manual UI success claimed. Previous affected analyze/policy test evidence reused;
no unchanged suites rerun or firmware upload. User installation is next.

During CMD preparation, confirmed old inspect_patient_session rejected sensor
sources/reservations. Added read-only BLE/USB pending/released selection with
exact link/binding/sensor/absence-version checks; a reservation is explicitly
incidentPublished=False. ONE focused fake-storage check passed in 0.007 s,
including ownership/state/live-delivery/revocation/version rejection and safe
run-only output. Existing CMD export helper can now select a ready BLE session;
no fall, auth grant, emulator mutation or sender operation added.

Use [BLE_PATIENT_PHONE_REHEARSAL.md](BLE_PATIENT_PHONE_REHEARSAL.md) for four
Windows CMD windows: saved emulator, free install/checks, authenticated 18275,
and explicit fake-only BLE worker. No send-capable 18273/18274 listener needed
for initial Patient monitoring readiness. Physical/model/phone results pending.

For repeatable, numbered Windows CMD startup and shutdown, use
[WINDOWS_CMD_STARTUP.txt](../WINDOWS_CMD_STARTUP.txt). It separates saved-data
startup from optional fresh/live-delivery rehearsals and APK installation.

The debug entry point `frontend/lib/main_presentation_demo.dart` opens one
menu for Patient monitoring, caretaker alerts and Hospital/Admin. It uses
one default Firebase account scope for Caretaker and independent named
Patient and Hospital/Admin sessions (see the November 10 updates below). Changing menu
screens preserves the signed-in account and caretaker alert listeners.
Patient now uses real login with local role/link/run authority. The Hospital/Admin entry
uses existing Firebase login and the separate authenticated backend on 18275;
its role/binding authority and incident data are still local emulator fixtures.

Patient and authenticated Hospital/Admin reuse the existing workflow page.
Only the selected page polls the hospital backend or starts a foreground
location request. A started Android monitoring service continues when the
user returns to the menu. A notification tap opens the caretaker screen,
including a notification that launched the app. A foreground caretaker
alert appears above the current page with an action to open it. The
caretaker reader continues to verify account and incident access.

The [current routing policy](HOSPITAL_ADMIN_DEMO.md#current-location-and-automatic-routing-policy--2026-11-08)
requires a location fix before monitoring is ready. A later loss pauses
hospital routing while the shared caretaker and family alerts remain enabled.
Capture retries can route the same incident once location recovers within the
demo session. Admin incident assignment has been removed. The assigned
hospital can see the received location and open its Maps pin.

## Build and install

From `EFRPS/frontend`, build with the same caretaker Firebase and backend
configuration as the earlier authenticated emergency APK:

```cmd
flutter build apk --debug --no-pub -t lib/main_presentation_demo.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true --dart-define=EFRPS_PUSH_ENVIRONMENT=efrps-development-35b58 --dart-define=EFRPS_AUTH_ENROLLMENT_HTTP_BASE=http://127.0.0.1:18273 --dart-define=EFRPS_AUTH_ENROLLMENT_INSTALLATION_ID=auth-enroll-R5CRC06R39Y-v1 --dart-define=EFRPS_AUTH_ENROLLMENT_POLICY=proposed_default
```

The prepared named build is
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
Install from `EFRPS` with the known USB serial, after checking that the phone
is still listed as `device`:

```cmd
set "EFRPS_ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
"%EFRPS_ADB%" devices -l
"%EFRPS_ADB%" -s R5CRC06R39Y reverse tcp:18273 tcp:18273
"%EFRPS_ADB%" -s R5CRC06R39Y reverse tcp:18274 tcp:18274
"%EFRPS_ADB%" -s R5CRC06R39Y install -r "frontend\build\app\outputs\flutter-apk\app-presentation-demo-debug.apk"
```

## Manual rehearsal

Reuse the saved Firestore emulator on 8280, caretaker backend on 18273 and
shared Hospital backend on 18274. Follow the
[shared monitoring procedure](SHARED_EMERGENCY_DEMO.md#shared-locked-phone-monitoring-run)
with the presentation APK installed throughout.

1. Open **Caretaker alerts**, sign in if required, and check that the
   backend registration is active. Use the home icon to return to the menu.
2. Open **Hospital / Admin** to register, approve or review demo hospitals.
   Prepare and serve a fresh shared monitoring run after all setup is ready.
3. Open **Patient monitoring**, start monitoring, wait for readiness and
   lock the phone. Trigger the run from CMD and inspect the locked location
   result using the existing shared commands.
4. Unlock and use **Hospital / Admin** to acknowledge the assigned incident.
   Return to **Caretaker alerts**, then press Home on the phone before the
   shared push command if checking background notification delivery.
5. Run each shared send command once within five minutes of preparation.
   Tap the Android notification and confirm it opens the caretaker view.
   Match the incident ID there, in the hospital acknowledgement and in the
   family email.

The shared synthetic fall, explicit send commands, expiry and single-attempt
rules are the same as in the previous shared rehearsal. Physical sensor work
is paused. This APK combines the emulator demonstration screens. Real
Patient/Hospital/Admin authentication and automatic production delivery
remain separate work.

## Verification

Scoped Flutter analysis and 27 checks across the presentation, hospital and
authenticated emergency test files passed. The two new presentation widget
tests used mocked Android and HTTP transports. They verified menu navigation,
the retained caretaker identity, no monitoring-stop command on menu
changes, and notification taps opening the caretaker view from another
screen and at startup. The foreground-banner opening path also passed its
targeted widget rerun.

The debug APK built successfully. Offline inspection verified the EFRPS
package, launcher, debug flag, the non-exported monitoring service and FCM
auto-init disabled in the manifest. SHA-256 is
`fa174b8b9f5b59d0d82a9a08e6b7f5a46d9d062c2b2b5607af13363adb897a7b`.
The earlier shared-run receipt result belongs to the previous separate
APKs. The presentation run result is recorded below.

## Presentation phone result — 2026-11-07

The user reported that the hospital, caretaker notification and family
email incident IDs all matched during the shared run using the presentation
APK. This is user-reported physical-device and inbox evidence. The user also
reported that the caretaker incident details disappeared on every periodic
access check while **Checking current incident access…** appeared.

The refresh fix retains the last authorized incident while the scheduled
access read is pending. A successful read updates that view. A failed read
clears it, and sign-out, account/profile changes and backgrounding still
clear it immediately. Opening another incident starts with a fresh access
check. Scheduled reads run every five seconds with a 12-second HTTP timeout.

The user subsequently reported that the flicker was fixed on the phone.
This is user-reported evidence for the corrected presentation APK. The
previous receipt result belongs to the earlier presentation build.

Scoped analysis and 23 checks across the affected emergency and presentation
test files passed. The new mocked tests kept the periodic read pending,
verified that details stayed visible, then verified that a failed read
cleared them. A sign-out during a pending refresh also cleared the view and
prevented the late result from restoring it. The corrected debug APK built
successfully at the same named path. Its SHA-256 is
`f6b5b835a14cfbff1de8cdcb06107e7d510bd2cd5cb7ff4b4b6d2f0f51a4f28c`.

The shared backend now supports
[automatic caretaker push and family email dispatch](SHARED_EMERGENCY_DEMO.md#automatic-dispatch-for-the-shared-monitoring-demo)
after the monitoring fall is released. Its live physical-device rehearsal
with this presentation APK is recorded below.

## Automatic shared phone result — 2026-11-08

The user supplied live-emulator inspection output showing locked-phone
location captured, a registered hospital assigned, and both automatic push
and email marked accepted with live delivery for the same synthetic incident.
They separately confirmed receiving the notification and family email,
matching the incident ID in all three views, and saving the hospital
acknowledgement. The dispatch records and user-reported receipt evidence are
distinguished in the [shared rehearsal record](SHARED_EMERGENCY_DEMO.md#automatic-live-phone-result--2026-11-08).

The existing presentation APK was reused. This is a documentation-only
checkpoint; the previous automated checks and build evidence remain unchanged.
Hardware remains paused. Next, use the same automatic flow with location
unavailable and verify Admin manual assignment alongside actual notification
and email receipt for one incident.

## Location recovery update — 2026-11-08

The agreed missing-location policy now supersedes the manual-fallback plan
above. The updated Android service obtains a preflight fix before readiness,
reports location health while monitoring, and retries a fresh incident fix
after an unavailable result. Location failure pauses hospital offers while
caretaker and family dispatch remain independent. Manual assignment is
refused in the backend and removed from the presentation and legacy Admin UI.
The assigned hospital receives coordinates, accuracy and the backend receipt
time, with an Android Maps-opening action.

Twenty focused Python checks passed with fake senders and eleven Flutter
checks passed with mocked HTTP/Android channels; scoped analysis is clean.
The Android debug build passed, including compilation of the changed Kotlin
location service and Maps bridge. The updated named presentation APK has
SHA-256 `b4244094698925d39c4617d4f60d9fef392266127fd1a9adf2fa5075b58021e4`.
Offline APK inspection confirmed the EFRPS package/launcher, debug flag and
non-exported location foreground service.
The timed live-emulator check was skipped. The subsequent shared delivery
rehearsal on this updated build is recorded below, separately from automated
evidence. Hardware remains paused.

### Location recovery phone result — 2026-11-08

The user reported successful startup blocking with Location OFF and readiness
with Location ON. During the following fall rehearsal, no hospital was
assigned while location was unavailable; enabling Location automatically
assigned the same incident. The user confirmed saved acknowledgement, a
correct patient Maps pin and no manual assignment button. These are
user-reported physical-device results, with no new screenshot or inspect
output supplied. See the [hospital rehearsal record](HOSPITAL_ADMIN_DEMO.md#location-recovery-phone-result--2026-11-08).

The existing updated APK and automated evidence above were reused. This
documentation-only checkpoint does not claim new push/email receipt: the
standalone Hospital backend used for this test has no real delivery path.
The following shared rehearsal adds actual notification and inbox receipt
while hospital routing waits for location.

### Shared location recovery phone result — 2026-11-08

The user reported that caretaker notification and family email arrived with
Location OFF while the hospital remained unassigned. Location ON then
automatically assigned the same incident, and hospital acknowledgement was
saved. They confirmed that the hospital, caretaker and family-email incident
IDs matched. This is user-reported physical-device/inbox evidence; final
inspection output and timestamps were not supplied. The preparation IDs and
evidence limits are in the [shared live record](SHARED_EMERGENCY_DEMO.md#shared-location-recovery-live-result--2026-11-08).

The APK and prior automated/build evidence were reused; that checkpoint
changed documentation only. The subsequent hospital response implementation
is described below. Hardware remains paused.

### Hospital response update — 2026-11-08

The Hospital/Admin emulator page now records **Unable to Respond** and
**Ambulance Dispatched** through the shared backend. Declining even after
acknowledgement immediately offers the same incident to the next eligible
hospital. The old hospital loses access; the UI displays its response receipt
without retaining the next hospital's incident details. Response history
preserves earlier hospital acknowledgement and preparation when the current
offer changes. Only the assigned hospital can record either response.

After acknowledgement, **Record Ambulance Dispatched** stores a persistent,
hospital-reported timestamp. Patient and Admin can read it. The UI prevents
later decline/preparation and distinguishes this report from vehicle
arrival. Caretaker push/email are not repeated for these response updates;
the authenticated caretaker reader has not gained hospital-status fields.

Fifteen focused Python checks passed using fake providers, in-memory storage
and loopback HTTP; one timed Firestore check was skipped. Ten mocked
Flutter/presentation checks passed, and scoped analysis is clean. New phone
decline, dispatch and restart results are recorded below. The updated debug build
passed and was copied to the existing named presentation APK path. SHA-256:
`0ac1ae8cc539b46024ec676d2b9408b814a55207258323601f5c4e49259c8bed`.
Offline APK inspection confirmed the EFRPS package, launcher and debug flag.
No installation or real send was performed by the agent. Use the focused
[manual rehearsal](HOSPITAL_ADMIN_DEMO.md#hospital-response-updates--2026-11-08)
with a fresh standalone location run before another live shared rehearsal.
Hardware remains paused.

### Hospital response phone result — 2026-11-09

The user reported that the planned response journey passed on the updated
presentation APK: first-hospital inability handed off the same incident,
the next hospital saved a dispatch report, prior responses remained in
history, Patient could see the report, and the previous hospital was denied
access. After restarting both app and Hospital backend with the same run,
they explicitly confirmed matching incident ID, assigned hospital, dispatch
timestamp and history.

These are user-reported device/local-emulator results, not new automated
checks. No screenshot or timestamp value was supplied. This standalone run
did not send real push/email, and emulator restart was not tested. See the
[hospital record](HOSPITAL_ADMIN_DEMO.md#hospital-response-phone-and-restart-result--2026-11-09)
for the preparation IDs and evidence limits. The previous tests and APK
build were reused for this documentation-only checkpoint.

The following reader update adds that hospital information. Its new phone
verification remains separate from the completed hospital-only rehearsal.
Hardware remains paused.

### Caretaker hospital response view — 2026-11-09

The authorized caretaker incident now displays the assigned hospital name,
routing state, latest hospital-reported response and its reporting hospital,
response time, and dispatch-report timestamp in UTC. During handoff the new
assignment and previous hospital's inability report remain distinct. Missing
hospital data is explicitly unavailable, rather than an invented assignment
or dispatch. Dispatch remains a hospital report, not evidence of vehicle arrival.

The existing five-second authorized refresh updates these fields without
clearing the view during a pending scheduled read. A denied read or session
change still clears the incident. This is a read-only shared-demo projection;
it adds no sends, hospital controls, coordinates or contact details.

Automated/fake evidence: 28 focused Python checks passed, including one
real-processor/fake-provider shared integration. Across focused Flutter runs,
27 distinct reader/UI/presentation checks passed; two nullable/typed fixture
errors were corrected and only the affected tests rerun. Scoped analysis
reported no issues. That implementation checkpoint collected no new
physical-phone, live-emulator or provider-receipt result for these fields;
the later manual result is recorded below.

Build-only evidence: the updated debug APK built successfully and was copied
to `frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256: `be68de0675708e09e90fd2326dd1a35b4b1eb4ab4a572f443a260f70cd40ebc1`.
Offline aapt inspection confirmed `com.example.efrps_mobile`, MainActivity,
debug flag, minimum SDK 24 and target SDK 36. The APK is generated/ignored,
not committed or installed by the agent. No credentials were read or real
messages sent, and no running services or saved emulator data were changed.

The initial manual procedure was to install the updated presentation APK,
restart only the caretaker backend in CMD 2 with the existing configuration to load
the version-2 reader, and verify a shared incident's hospital updates in
Caretaker alerts. Preserve Firestore 8280 and the active registration. See the
[shared checklist](SHARED_EMERGENCY_DEMO.md#caretaker-hospital-response-check--2026-11-09).

### Caretaker response comparison phone result — 2026-11-09

The user reported successful installation and caretaker backend restart,
followed by a shared locked-phone rehearsal with captured location,
notification/email receipt and saved hospital acknowledgement. They confirmed
that Caretaker displayed **Acknowledged**, **Preparing Response**, and
**Ambulance Dispatched**, with the same incident ID and exact dispatch
timestamp as the Hospital view. The preparation identifiers and evidence
limits are in the [shared phone record](SHARED_EMERGENCY_DEMO.md#caretaker-hospital-response-phone-result--2026-11-09).

This is user-reported physical-device/local-emulator evidence, with no new
screenshot or timestamp value supplied. Existing fake tests, analysis and
APK build were reused; no suites or build were repeated for this
documentation-only checkpoint. Hospital dispatch remains a reported action,
not confirmed ambulance movement or arrival. Hardware remains paused.

The next proposed check was caretaker handoff visibility on a fresh shared run:
hospital A's inability must remain attributed to A while B becomes assigned
to the same incident, followed by B's saved response/dispatch. That proposed
check reused the existing APK and was separate from the comparison above.

### Caretaker handoff follow-up — 2026-11-09

The user reported independently completing that proposed handoff test and
said it passed. The [shared handoff record](SHARED_EMERGENCY_DEMO.md#caretaker-handoff-phone-result--2026-11-09)
records the intended A-to-B assignment/report attribution and B dispatch
comparison, and distinguishes the general user pass report from direct
observations. No new identifiers, timestamps, screenshot or raw output were
supplied. This documentation-only checkpoint reused the existing fake tests,
analysis and APK; no tests/build or provider operations were repeated.

The next milestone below adds recent-incident discovery with fresh account/
link authorization. The handoff report above does not establish phone
restart recovery. Hardware remains paused.

### Recent emergencies update — 2026-11-09

The Caretaker page can now load recent authorized incidents from the saved
emulator and reopen one without a new notification, including after a fresh
app start. Opening reuses the existing authorized incident/hospital view
and its periodic access checks; no incident snapshot is restored from phone
storage. Loading does not send messages or require a fresh enrollment.
Backend query/authorization limits and focused fake evidence (34 Python,
33 Flutter/presentation, clean analysis) are in the
[reader record](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md#recent-emergencies-implementation--2026-11-09).

Phone checklist; the subsequent user-reported result is recorded below.
Preserve Firestore 8280 and the completed shared run:

1. Install the updated named presentation APK with `adb install -r`. Restart
   only the known caretaker backend in CMD 2 with its existing startup
   configuration so 18273 exposes the new recent endpoint. Keep Firestore
   and its saved data; no new shared run or provider send is needed.
2. Confirm the phone mapping for 18273. Open Caretaker alerts with the same
   account, scroll to **Recent emergencies**, and tap **Load recent
   emergencies**. Find the completed shared incident and tap its **Open
   incident** button. Scroll back to **Emergency incident / Hospital
   response** if needed and compare its full incident ID, assigned hospital,
   latest response and exact dispatch timestamp with the prior result.
3. Fully close and reopen the app (do not uninstall, clear app data, sign out
   or deactivate). If sign-in is required, use the same account. Load recent
   emergencies again and reopen the same incident without tapping an Android
   notification. Verify its saved hospital response/time again. This is the
   new physical-device restart check; fake recreated-scope evidence is separate.
4. A normal sign-out should hide the list and details; it also deactivates
   registration, so leave it until after any required notification tests.
   Account/link-revocation races were tested with fakes, not by changing live
   roles or production records. The recent list is manually refreshed and
   bounded, rather than a complete offline history.

The implementation checkpoint did not collect a phone result. Hardware
remains paused; existing services, emulator data and unrelated local work
were preserved during implementation.

Build-only evidence: the updated presentation debug APK built successfully
and was copied to the existing named path
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
SHA-256: `8a4bf99c8f05bd577add479c823c96dcbe202056528b7f491b7a97d7c04edced`.
Offline aapt inspection confirmed `com.example.efrps_mobile`, MainActivity,
debug flag, minimum SDK 24 and target SDK 36. No APK installation, credential
read, real Auth/OAuth request, send or production write was performed by the
agent. APKs, logs, credentials and emulator exports are excluded from Git.

### Recent emergencies phone result — 2026-11-09

The user confirmed that closing/reopening the app and using **Recent
emergencies** opened the same incident, with matching incident ID, assigned
hospital and dispatch timestamp. This is user-reported physical-device/local-
emulator evidence, with no new screenshot, identifier or timestamp value
supplied. See the [reader evidence record](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md#recent-emergencies-phone-result--2026-11-09)
for the limits; backend/emulator restart and offline recovery were not tested
in this report. It does not add new provider-delivery evidence.

This documentation-only checkpoint reuses the existing 34 Python fake
checks, 33 mocked Flutter/presentation checks, clean scoped analysis and
APK build. No unchanged test/build or live operation was repeated. Unrelated
work, running services and saved emulator data were preserved; hardware is paused.

Next planned development boundary: authenticated Hospital/Admin access.
The demo still lets the operator select fictional actors. Start by reviewing
the existing account-role/login flow and introducing backend-verified role
and hospital-account binding with focused fake-identity tests. A hospital
must read/respond only for its assigned hospital identity, and only Admin
may approve/activate registrations; a caller-supplied actor must not grant
access. Preserve automatic assignment and the current working demo. Real
account provisioning, credential use and live manual verification are a
later explicitly scoped step; no IAM/billing/deployment or production writes
are authorized by that documentation checkpoint. At that point access
integration was planned; its implementation is recorded below.

### Hospital/Admin login implementation — 2026-11-09

The planned access milestone now has a bearer-only backend on **18275** and
a role-gated Hospital/Admin entry in the presentation APK. The signed-in
hospital identity comes from the backend's UID binding, with no actor picker
or fallback to 18274. Only Admin sees/manages registration review. Protected
screens and nested directory routes are discarded on sign-out/account or
lifecycle changes. Patient monitoring retains the existing 18274 fixture.

Eleven Python fake checks and nine distinct scoped Flutter checks passed;
analysis is clean and the updated debug APK built. Its SHA-256 is
`92e5b6c89396ed904d4ba89c5d20359a274463121bb7ea4d901dcc9d39398a1a`.
The APK was not installed by the agent. Real login, emulator masked commits
and physical-device access checks remain pending. Backend roles/bindings
are operator fixtures, not verified production Firestore grants; 18274 is
still an unauthenticated operator/patient fixture. See the
[new access runbook](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md) for the precise
boundary, focused evidence and reviewable manual setup.

Next: identify separate test Admin/Hospital accounts and live profiles,
provision only their missing local role/binding fixtures, then start 18275
and perform the assigned-hospital/other-hospital/Admin phone check. No new
FCM/email is needed for an existing completed case. Hardware remains paused.

### Hospital/Admin phone checkpoint — 2026-11-10

The user reported installation, authenticated Admin login, pending hospital
submission, approval persisting after reload and successful deactivation of
the fictional addition. Hospital A login opened the matching assigned case
and saved dispatch details without registration-management controls. Pasted
CLI output separately records saved run/assignment and local role/binding
setup in the [access checkpoint](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md#authenticated-phone-checkpoint--2026-11-10).
Hospital B denial and authenticated handoff were not manually checked; the
user stopped further manual tests to prioritize remaining development.
Existing automated checks/build are reused. Hardware remains paused.

Next development boundary: discover assigned hospital emergencies through
an authorized list, rather than restarting the backend with a selected run.

### Hospital assigned-emergency inbox — 2026-11-10

With the 18275 backend's new `--all-runs` mode, Hospital/Admin opens an
authorized bounded case list instead of one operator-selected incident.
Hospital sees its own current assignments and opens each through a fresh
access check; Admin can manage registrations without selecting a case.
The overview prioritizes undispatched cases, is limited to 20 candidates
and refreshes every 15 seconds while open. It adds no background hospital
push or new provider send. Existing single-run startup remains compatible.

Sixteen Python fake checks and eight mocked Flutter checks passed; affected
Dart analysis is clean. User-reported Admin/Hospital A phone results above
apply to the prior single-run build, not this new inbox. Manual checks are
paused at the user's request. Startup, limits and the next patient-account
integration boundary are recorded in the [inbox runbook](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md#assigned-emergency-inbox-implementation--2026-11-10).
The named presentation APK was rebuilt once; SHA-256 is
`dc40cdb11305c46674278a6e074793925f509944b5e2071279ec350ec7698d92`.
It has not been installed or phone-tested by the agent.

### Real Patient UID and caretaker-link monitoring — 2026-11-10

Patient monitoring now requires an existing Patient login/live profile and uses
a separate named Auth session, keeping the caretaker login/enrollment intact
on the same phone. Its fixed bearer API shares 18275 in `--all-runs` mode and
rechecks Patient/Caretaker profiles, exact active local link and current run.
The processor incident belongs to the actual Patient UID; it is no longer a
new fictional patient created for each run. A saved incident mapping connects
caretaker hospital-response reads and the Hospital inbox to that same case.

Roles/links/incidents are still operator emulator fixtures, not production
relationship verification. Hardware stays paused and falls remain synthetic.
Seven new Python fake checks, 22 affected Python checks and 14 scoped mocked
Flutter checks passed; scoped analysis is clean. The APK built after resolving
missing direct native Firebase Auth compile references with the existing SDK
version. New SHA-256: `3724b3b898ceed0b41f8ba4a5994ea28dae4711ce9107d22b962e718f6f52274`.
No new phone/live delivery result is claimed. Setup, independent-session
limitations and concise manual steps are in the [Patient monitoring runbook](AUTHENTICATED_PATIENT_MONITORING_DEMO.md).

### Independent Hospital/Admin login — 2026-11-10

Hospital/Admin now uses its own named Firebase session; Patient's existing
named session is preserved and Caretaker keeps the default session. A hospital
can be logged in before the fall while Caretaker remains signed in. Only that
area signs out when **Sign out of Hospital/Admin** is used; server roles and
assignment checks remain required. The Patient workflow heading is corrected.
On first use after upgrading, sign in once in Hospital/Admin and restore the
correct caretaker in its own area if the old default session contains Admin/
Hospital. Credentials are not copied between sessions.

Five affected mocked Flutter checks passed, scoped analysis is clean and the
debug APK built once; no Python suite or manual rehearsal was repeated. SHA-256:
`e0a5391ea1e09013bc181c25aefaab7dda1f26860b0e6f69f82fd98e9f5a2776`.
Physical role-session independence and the new build's live hospital response
remain untested. See the [scope and migration record](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md#independent-hospitaladmin-login--2026-11-10).
Next planned development is Patient recent-emergency history; hardware is paused.

### Patient recent emergency history — 2026-11-10

**Patient monitoring → Recent emergencies** now loads the signed-in Patient's
saved incidents, independently of the current monitoring run/caretaker link.
Opening an item freshly checks owner access and shows its saved assigned
hospital, latest response and dispatch-reported time. App restart reloads from
the backend rather than relying on an in-memory incident. History does not
start monitoring, advance hospital routing or send alerts; detail rechecks keep
the previous display during a pending refresh and clear it if access fails.

The existing 18275 Patient endpoint adds the two read-only actions; restart
that backend when ready to use the new APK. No new port/run/send is required.
Six new and two affected Python fake checks plus four selected mocked Flutter
checks passed; scoped analysis is clean. A separate write-blocked local
emulator read returned one matching historical case with no hospital accepted;
this is not live Auth or phone evidence. The bounded list examines 20 recent
completed workflow candidates and can display fewer after validation.

Presentation APK SHA-256:
`fd2f670a9da9770c08e8036a3889989f406efffeecc89618d58029142bb419f3`.
No new installation or physical restart/history test is claimed. Manual checks
and hardware remain paused. Full ownership policy, evidence and optional
later steps are in the [Patient history record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#patient-recent-emergency-history--2026-11-10).
Next planned work is app-managed Patient family email contacts and validated
saved alert destinations; that work has not started.

### Patient family email contact — 2026-11-10

**Patient monitoring → Family email contact** now loads/saves the owner's
primary address and email opt-in through the authenticated 18275 backend.
Settings work without a current monitoring run; saves validate the address,
active Patient role and loaded revision. Stale/uncertain saves require reload,
and late replies cannot restore contact data after sign-out. Saving does not
send mail or reset an attempt. Account-owned shared preparation no longer asks
for an inbox or replaces saved settings. The worker uses the current enabled
saved contact, with its existing fresh-incident/one-attempt/recheck rules;
opting out of email leaves caretaker/hospital flow independent.

Six new and three affected Python fake checks, five selected mocked Flutter
checks and scoped analysis passed. The presentation debug APK built; no new
phone/live contact-save or email receipt is claimed. No extra port, provider
setup or billing change is required. Hardware remains paused. The canonical
[family email record](FAMILY_EMAIL_ALERT_DEMO.md#patient-owned-contact-settings--2026-11-10)
contains final artifact hash and optional later manual steps. Next planned
development is Patient–Caretaker request/accept linking for monitoring.

### Patient–Caretaker request and approval — 2026-11-10

**Patient → My caretaker link** sends a request to a shared Caretaker UID;
**Caretaker alerts → Patient link requests** accepts/rejects only addressed
requests. The existing 18275 `--all-runs` listener now hosts the fixed bearer
link API. Pending grants no monitoring; a new active app-managed link requires
its exact accepted request, with versions guarded on monitoring updates.
Existing local fixture links/data are preserved. This uses emulator roles and
relationships, not production Firestore link grants; directory search, unlink
and automatic incident preparation are not added by this checkpoint.

Nine focused Python fake checks and eight selected mocked Flutter/navigation
checks passed across focused runs; scoped analysis is clean. The presentation
APK built, SHA-256
`0d3cadc5df7589c66a69c76826f4a06eab30545e7e3b10a01bf63d4d86499f52`.
No new physical acceptance/login/restart or live send is claimed. Hardware
stays paused. Current linked accounts are deliberately not reset for testing;
the [linking record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md) explains profile-only
bootstrap for a free test Patient and the optional later manual sequence.
Next planned work is unlink request/approval and exact-link access revocation.

### Patient unlink and preserved history — 2026-11-10

Patient can request unlink from **My caretaker link**; only its current
Caretaker can approve/reject the addressed request. Pending/rejected retains
the link; approval atomically ends it and disables that link's monitoring
binding. A stale screen or replay cannot target a later link. Backend
monitoring then denies access, while the Patient's own saved emergencies and
hospital response/dispatch timestamp stay readable. The existing native stop
on authority denial remains; physical stop timing was not measured.

Eight focused Python fake and six selected mocked Flutter checks passed across
focused runs; scoped analysis is clean and the presentation APK built.
SHA-256 `7eb3c5df981074df160e3d8902213c9ef029a1593610ebe6961cf2d836748bd1`.
Restart the identified existing 18275 `--all-runs` backend when using the new
APK; no new port/send is required. No installation/live unlink result is
claimed. The [canonical unlink record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#patient-unlink-request-and-caretaker-decision--2026-11-10)
separates mocked evidence and pending manual steps. Hardware stays paused;
next planned work is the Caretaker's authorized list of linked Patients.

### Caretaker linked Patients — 2026-11-10

**Caretaker alerts → Patient link requests → Linked Patients** now lists only
that Caretaker's verified current active links. Acceptance adds a row, pending
unlink retains it, and approval removes it. Reopening reads saved state from
the backend. Foreground refresh runs every 15 seconds and keeps rows visible
while waiting; invalid/unauthorized responses clear the list. Rows show link
metadata only and grant no clinical access by themselves.

Seven focused Python fake and five selected mocked Flutter checks passed;
scoped analysis is clean and the presentation APK built once. SHA-256:
`f4c8629bde411d965797a8fd4b7a59d915976c99f826cd22d4ad6220de6caedc`.
No installation/live roster or physical refresh latency is claimed. Use the
paired APK and restarted existing 18275 `--all-runs` backend when ready; no
new port, provider setup or send is required. The [canonical roster record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#caretaker-active-linked-patients--2026-11-10)
separates mocked evidence and optional later manual steps. Hardware remains
paused. Next planned work is opening a linked Patient's recent emergencies
and hospital response through fresh exact-link checks.

### Selected linked Patient emergencies — 2026-11-10

**Caretaker alerts → Patient link requests → Linked Patients → Open Patient
emergencies** now opens recent completed cases and the latest saved hospital
response/dispatch time. Both reads require the current exact active link plus
the incident's original validated alert for that link. New links cannot inherit
previous-link history. Unlink approval revokes Caretaker access while Patient
owner history stays available. Five-second foreground rechecks retain content
while pending and clear it on failed access/validation. No send/routing mutation
or location access is introduced.

Seven focused Python fake and six selected mocked Flutter checks passed;
scoped analysis is clean. The presentation debug APK built once; SHA-256:
`47cce9a5daf948c0b5b2133a4abc4420ae9a29337da52b717dd6ae72f3904777`.
No installation/live selected-history result is claimed. Use the paired APK
and restarted existing 18275 `--all-runs` backend when ready; no new port or
send is needed. The [canonical selected-history record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#selected-linked-patient-emergency-history--2026-11-10)
records limits and optional later steps. Hardware stays paused. Next planned
work is Caretaker name search/select to simplify Patient link setup.

### Patient Caretaker name/email selector — 2026-11-10

**Patient monitoring → My caretaker link** replaces the UID input with name
prefix search, name/email result cards, selection and **Send link request**.
Same-name accounts remain distinguishable by email. **Caretaker alerts →
Patient link requests → Publish name and email** opts that Caretaker into the
authenticated local directory; **Hide from Patient search** removes discovery
without ending links. The backend requires the owner's verified-token email,
active profiles and the selected directory revision. Link acceptance and
monitoring/history authorization are still separate checks.

Nine focused offline Python and six selected mocked Flutter checks passed;
scoped analysis is clean. The presentation debug APK built once, with offline
package metadata verification. SHA-256:
`cc931550eb86835a44bdb1ae139d4b3566e327f2360c3df6c38298a8c743b351`.
No new installation or live search/publication result is claimed. The
[canonical search record](AUTHENTICATED_ACCOUNT_LINKS_DEMO.md#patient-caretaker-nameemail-search--2026-11-10)
contains exact scope and evidence. Manual use needs the paired APK and
restarted existing 18275 `--all-runs` backend; no new port, credential, provider
setup or send is needed. Caretaker publishes once, then a free-state Patient
searches/selects by name/email. Do not unlink an existing accepted Patient just
to populate a test. Hardware remains paused; the next planned boundary is a
short search/acceptance/monitoring-access rehearsal, still manually pending.

### App-prepared Patient monitoring session — 2026-11-11

Patient now has **Prepare monitoring session** / **Check session preparation**
when no ready session is selected. Backend verifies the current exact approved
link and durably reserves/reuses a server-generated run; overlapping/repeated
requests do not create another session. A long-running explicit fake/live
session worker discovers queued jobs without a new HTTP port or per-run
prepare command. Only its matching fresh readiness allows the app-managed
session to open/start; Android location remains separately required.
The selected screen shows its run ID and **Worker delivery: fake/live**.
Expired/dispatched cases can explicitly **Prepare next demo session**, with
stale-run refusal and retained history. Operator fall release remains separate.

Six new plus two affected offline Python checks and six selected mocked Flutter
checks passed across focused runs; scoped analysis is clean. The presentation
APK built once, SHA-256:
`bbb57208ac11e427c90a80685ce4806400560a5d1fc78f97f6e202804308ebba`.
No installation, live emulator worker, phone preparation or real sends/receipts
are claimed. Hardware stays paused. The [canonical session-preparation record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#app-prepared-monitoring-sessions--2026-11-11)
contains worker startup commands, exact readiness/renewal limits and pending
manual rehearsal. Keep existing services/data; restart only the identified
18275 listener with the paired APK and start one new explicit fake worker CMD.
Next planned boundary is a brief manual preparation/reuse/worker-loss check.

### Fake preparation and same-run recovery phone result — 2026-11-11

The supplied Patient screenshot shows the prepared session, fake worker label
and Start monitoring before any location start. The user then reported the
same run/incident after menu reopen, worker-loss pending with Start monitoring
absent, and the same run/incident plus fake label and Start monitoring after
worker restart. The [canonical phone result](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#fake-session-preparation-phone-result--2026-11-11)
separates screenshot-supported initial display from user-reported transitions.
The fake preparation rehearsal is closed. No new fall/location/provider
receipt is claimed; hardware remains paused. This documentation checkpoint
reuses existing tests/build. Next software work is clearer backend connection
errors and read-only reconnect recovery without replaying preparation writes.

### Patient service connection recovery — 2026-11-11

Patient session lookup/preparation now shows service/connection guidance for
unavailability, distinct from sign-in, link/access denial and session-worker
readiness. It makes up to three foreground saved-status recovery reads, then
offers manual checking. Lost preparation responses use `preparation_status`;
preparation mutations and Android monitoring start are never automatically
replayed. Fresh backend authorization is required before details reappear,
and sign-out/menu/lifecycle fences discard old replies. Native/background
transport behavior is unchanged.

Four new and three affected mocked Flutter checks passed across focused runs;
scoped analysis is clean. No backend/Python changes required repeating prior
suites. The presentation APK built once; SHA-256:
`c95abe040f399ae67de5003d6510e1d988c41b778d4d6c3ebe364bf4580b5c5d`.
No new phone reconnect/installation result is claimed. The [canonical recovery
record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#patient-connection-recovery--2026-11-11)
records scope, retry limits and optional later manual steps. Existing services,
saved emulator state and unrelated files remain preserved; hardware is paused.
Next planned core work is recorded-model event integration with app-prepared
sessions, preserving recorded/fake versus physical/live evidence boundaries.

### Recorded event in an app-prepared session — 2026-11-11

The explicit fake worker option `--recorded-replay` now prepares an app run
from the existing catalogued SisFall training recording and frozen model.
The saved runtime event/provenance is bound to the allocated incident and
approved link. After monitoring/location readiness, it auto-releases the
saved event on a tick at least 10 seconds later, so this mode does not require
the operator fall-trigger command. That delay and Call for Help response are
scripted demo behavior, not physical fall onset or a measured patient response.
The Patient screen labels recorded replay, fake delivery and hardware pause.
Existing manual-source runs are preserved and cannot be relabeled/reused as
recorded evidence. Recorded-plus-live startup/replies are refused.

Seven focused Python checks passed across focused runs, including real
on-disk inference on 3,000 samples/29 windows and one `PFE_0001` event. With
fake identity/storage/GPS/senders, the same incident reached the app run,
caretaker push, composed family email and assigned Hospital; the other
Hospital was denied. Two new plus two affected mocked Flutter checks passed;
scoped analysis is clean. The APK built once, SHA-256:
`b0d07de72569b12a60d604b462706a8263ef313d785747d07efbbd5d6637742e`.
No physical replay/installation, real send or emulator run is claimed. The
[canonical recorded-session record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#recorded-model-event-in-an-app-prepared-session--2026-11-11)
has worker commands, evidence separation, fresh-session transition, timing
limits and pending manual steps. Hardware remains paused. Next planned work
is a short recorded-mode phone rehearsal followed by final dashboard flow.

### Readable Patient dashboard — 2026-11-11

Patient monitoring now has one scrollable dashboard: monitoring status first,
then an active-emergency card after trigger with assigned Hospital, latest
reported response/dispatch time and location/Maps. Account/link/run/incident
IDs, exact saved times and response history are in collapsed **Details**.
Fake/live worker and recorded/scripted evidence labels remain visible. Existing
link, family contact, recent-history and native monitoring actions remain.
Quiet pending reads retain the emergency card; failed/denied reads clear it.
Fresh polled expiry can expose the existing next-session action without a page
reopen, while the backend still verifies the exact previous run and eligibility.

Ten distinct focused mocked Flutter checks passed; scoped analysis is clean.
The APK built once and metadata was checked offline. SHA-256:
`be2193b0de2510c0719954a7672f8e870536bb2d9ba52840b2dc32b3d059e548`.
No new phone, emulator, GPS, provider receipt or model result is claimed; manual
rehearsals are deferred and hardware remains paused. Backend/Python behavior is
unchanged. The [canonical dashboard record](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#readable-patient-dashboard--2026-11-11)
records behavior, focused evidence and the optional later paired-APK check.
Next planned work is Caretaker dashboard readability; it has not started.

### Readable Caretaker dashboard — 2026-11-12

The presentation Caretaker entry now prioritizes emergency review/latest
Hospital response, linked Patient names and recent emergencies in one scroll.
A named Patient selection is revalidated against a fresh exact-pair overview
before the existing linked-history reader runs. Manage Patient links retains
the existing request/approval/directory controls. Recent rows use a readable
receipt time and Review emergency action; their references are collapsed.
Only the selected, freshly authorized incident supplies the Hospital response.
Readable device-local response/dispatch times are prominent; exact saved UTC
values and incident/account/link IDs are in expandable details. Quiet refresh
does not flicker away the report, and access failure/sign-out clears it.

Notification settings holds the unchanged explicit enrollment, saved-binding
check and exact-generation cleanup controls. Local confirmation is labeled
separately from server binding status; no automatic enrollment or lookup was
added. The standalone emergency/enrollment targets retain their old layout.

Eight distinct focused mocked Flutter checks passed across focused runs and
scoped analysis is clean. The presentation APK built once; metadata was checked
offline. SHA-256:
`77d948322e0b4b7a1cab36ce02fb05975cb06539bef4f7c5a03066de62eb9cc0`.
No new physical-device/emulator/provider evidence is claimed. Phone checks
remain pending and hardware is paused. The [canonical dashboard record](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md#readable-caretaker-dashboard--2026-11-12)
records exact behavior, evidence and an optional existing-incident phone check.
Next planned work is Hospital/Admin readability; it has not started.

### Readable Hospital/Admin flow — 2026-11-12

The authenticated Hospital inbox now prioritizes response status and readable
saved times; case/run/Hospital references are in **Case details**. Opening still
rechecks the exact selected run. The case view puts permitted response actions
and current incident Maps access before raw references/history. Hospital-reported
dispatch remains distinct from vehicle arrival. Existing backend assignment,
role/binding, mutation, quiet-refresh and independent-login rules are retained.
Admin gets a prominent Registration approvals entry, without manual assignment
or Hospital response controls. Pending registrations appear before reviewed
registrations, with clear approval/availability controls and collapsed ID/
coordinates. A confirmed stale-display issue is fixed: failed directory reads
now clear previous cards before the existing explicit reload.

Eight distinct focused mocked Flutter checks passed across focused runs;
scoped analysis is clean. One presentation APK build and offline metadata
inspection completed. SHA-256:
`8e11540c3c0b1820b9b69c9c497f29e0c3d9ec148f3e32a8f209bcec4ba24659`.
No new physical-device, emulator, GPS or provider evidence is claimed. Hardware
is paused and this APK's phone checks remain pending. The [canonical flow record](AUTHENTICATED_HOSPITAL_ADMIN_DEMO.md#readable-hospitaladmin-flow--2026-11-12)
records behavior, focused evidence and limits. The three dashboard readability
passes are implemented. Next planned work is one consolidated final-APK
recorded/fake software rehearsal; it has not been performed here.

### Expired unaccepted rehearsal recovery — 2026-11-12

User-supplied inspection of run `2a33ec3af0374ebba715710ca31692d2` showed
triggered/locked-phone/captured, expired and no_hospital_accepted, with no
assignment or saved acknowledgement/preparation/dispatch. The reported
dispatched dashboard entry had no matching ID evidence. This attempt is not
a complete rehearsal pass. The previous renewal guard and UI blocked a fresh
session after this terminal offer state; the [bounded recovery fix](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#expired-demo-with-no-hospital-acceptance--2026-11-12)
now exposes explicit next-session preparation only after expiry and exhausted
offers with no active Hospital response. Existing owner/link/run checks and
atomic race guards remain authoritative. Old history and delivery attempts
are preserved; no old emergency is marked resolved or dispatched.

Three focused offline Python and two mocked Flutter checks passed; scoped
analysis is clean. The final APK was rebuilt after an acceptance-label
correction and its package metadata checked offline. SHA-256:
`a7c28b4754390c9ee6a8d8ab6c750f160fb60aa1c016a24059c3156cd3370df8`.
No new installation, live provider/emulator operation or physical recovery
result is claimed. Hardware remains paused. Next is the user-run paired APK
installation, identified 18275 restart, and explicit fresh recorded/fake
session preparation. Emulator 8280 and other services/data stay intact.

### Recorded/fake presentation rehearsal completed — 2026-11-12

The user's prepared-screen screenshot identifies run
`72bbcf1010f749a8adf95d4c4258a1c9`, incident
`b1d389e6c1c819898ee3d46b43c9e5e105e8747de48e816afebb6f8b11903d49`.
They supplied matching local-emulator outputs: triggered, locked_phone,
captured, Hospital A (`hreg-submit-1793979424862684`), acknowledgement and
preparing timestamps, and ambulance_dispatched at
`2026-11-12T18:02:05.365318Z`. Fake push and fake email both report accepted
for that same incident. The user confirmed the matching incident, Hospital A
and dispatch timestamp on both Caretaker and Patient screens and confirmed
the recorded replay label. This closes the scoped final recorded/fake phone
rehearsal; the [canonical result](AUTHENTICATED_PATIENT_MONITORING_DEMO.md#recordedfake-phone-rehearsal-result--2026-11-12)
separates screenshots, user-supplied emulator output and user-reported UI checks.

No new real notification/email receipt, physical sensor detection, ambulance
arrival, independent model audit or new restart/Maps accuracy check is claimed.
The earlier b2db2882bf484c2385dd9b681cfb2bde attempt retains its Hospital
response result and refused fake attempts; supplied timestamps place both
delivery attempts beyond five minutes. It is not relabeled as fully passed.
The prior no-acceptance run also remains separate. Existing tests/analysis/
recovery APK evidence are reused for this documentation-only checkpoint.
Services, saved data and unrelated work are preserved; hardware remains paused.

Next planned work: current-mode five-window CMD instructions and a read-only
current-run lookup, with setup completed before fresh preparation. It has not
started here; the completed rehearsal does not require another APK build.

### Current-mode CMD guide and run lookup — 2026-11-12

The [daily startup guide](../WINDOWS_CMD_STARTUP.txt) now uses the current five
windows: saved Firestore 8280, Caretaker 18273, a free phone/check CMD, the
recorded/fake patient-session worker (no HTTP port), and Patient/Hospital/Admin
18275 --all-runs. Previous per-run 18274/manual/live commands remain preserved
in [the optional operator reference](../WINDOWS_CMD_OPERATOR_REFERENCE.txt).
The default guide requires service/phone/login/contact setup before fresh
preparation, then immediate monitoring and Hospital acknowledgement. It explains
that the five-minute delivery age begins at preparation/publication, and keeps
fake acceptance separate from actual notification/inbox receipt. No policy,
readiness, provider, runtime/model or app behavior was changed by this tooling.

From the application root in CMD 3, with EFRPS_PYTHON, EFRPS_PATIENT_UID and
FIRESTORE_EMULATOR_HOST set as in the guide, use:

```cmd
call scripts\set_current_patient_run.cmd
```

The helper exports the actual current EFRPS_SHARED_RUN to that caller CMD. It
clears any previous run first, so a missing/pending/failed/mismatched lookup
does not leave an earlier run selected. Run it after each new preparation;
ordinary history review does not require preparing another session. Keep the
CALL and later commands on separate CMD lines so percent-variable expansion
uses the freshly selected value. This removes manual placeholder replacement.

The underlying `ai.verification.inspect_patient_session` CLI requires a selected
Patient and the exact local demo host 127.0.0.1:8280. It reuses the existing
current local role/approved-link reads and checks the ready job, active matching
binding and same-owner/link/run/incident case. Observed version changes refuse
the selection. Only validated references, source/delivery enums and observed
worker freshness are displayed; --run-id-only prints exactly one lowercase
32-character hex run or nothing on failure. Unknown failures use fixed stderr
messages without backend bodies. Legacy ready jobs without an eventSource are
labeled manual_synthetic rather than relabeled recorded. Queued/preparing jobs
cannot cause selection of the previous binding. No cloud credential/Auth SDK,
workflow view/guard commit, preparation, routing or send is executed by lookup.
It is a privileged local operator aid, not a public Patient API or production
role verification. Worker freshness is descriptive metadata; the app/backend
remain responsible for authorization/readiness, including after this read.

Five distinct focused checks passed across focused runs. Four use fake read-only
storage with network blocked and exercise exact selection, stale worker labels,
pending/mismatched/revoked/malicious fields, version-race refusal, local-host
validation before storage creation, safe single-run output and error redaction.
One uses actual Windows cmd.exe with a fake Python command in a temporary path
containing spaces; it verifies caller-variable export, failure status and
clearing a stale selection. That shell check does not use the emulator or real
Patient data. Manual live-emulator helper execution remains pending. Existing
app/model/phone evidence is unchanged, so Flutter suites and APK builds were
not repeated. No services, saved emulator state, credentials or providers were
accessed/changed by the agent. Hardware remains paused and unrelated work is
preserved; no generated artifacts/exports are staged.

The completed recorded/fake rehearsal remains closed. Next planned boundary
is a short presentation checklist/backup recording script and software-demo
freeze, with physical sensor integration still separately paused. No new
rehearsal, real send or deployment is required by this tooling checkpoint.

### Current-run helper user result — 2026-11-12

The user supplied CMD 3 output after setting the documented local host,
Python path and Patient UID and calling `scripts\set_current_patient_run.cmd`:
`EFRPS_SHARED_RUN=72bbcf1010f749a8adf95d4c4258a1c9`. It matches the completed
recorded/fake rehearsal's prepared run. This closes the pending user-run
live-emulator lookup/display check. The agent did not execute that lookup.
No separate caller `set` output, new heartbeat/source summary, manual failure
case or fresh session was supplied; caller export/failure clearing retain
their existing fake Windows CMD test evidence. This result does not create a
new emergency or establish another delivery/readiness/receipt result.

Documentation-only checkpoint: prior five focused tooling checks and existing
APK evidence are reused; no test or build repeated. No agent credential,
Auth/provider, emulator/service or phone operation occurred. Saved data and
unrelated work remain preserved; hardware stays paused. Next planned work
remains the short presentation checklist/backup recording script followed by
software-demo freeze; a new rehearsal is not required for this helper result.
