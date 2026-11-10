# Authenticated Patient monitoring — 2026-11-10

## Implemented behavior and boundary

The presentation **Patient monitoring** entry now requires an existing real
Firebase Patient login and server-confirmed active live profile. It has a
separate named Firebase app/Auth session, `efrps-patient-monitoring`, using
the same development project. Caretaker/Hospital retain the existing default
session. Patient login/sign-out therefore does not switch the caretaker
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
setup tool changes a production profile/link. This milestone does not add
production link creation or patient self-service registration. The existing
main-app link workflow is not copied into the presentation UI.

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
roles/links are refused rather than overwritten. A conflicting family contact
refuses before creating a new incident. Guarded mutations condition on account,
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

Enter a test inbox you control (the same configured contact on later runs).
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
