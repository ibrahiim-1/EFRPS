# Authenticated caretaker enrollment — frontend integration

## Checkpoint: 2026-10-27

The optional frontend integration is implemented. It is not selected by a
normal app entrypoint, and it has not been tested with a real login token.
The subsequent controlled Android target and manual commands are documented in
[AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md](AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md).
The earlier `careDemoA` physical-phone result remains separate evidence.

`frontend/lib/core/push/authenticated_enrollment_controller.dart` borrows
the existing `AccountSessionController` and a credential provider. It owns
the existing proof-of-receipt controller and foreground-message subscription.
It does not create a user, profile, login screen, HTTP server, or token source.

The `.firebase` factory takes the explicit FirebaseAuth instance used by
`FirebaseAuthService(firebaseAuth: auth)`. It rejects an app whose project is
not `efrps-development-35b58`, then reuses
`credentialsFromFirebaseAuth(auth)`. There is no default Auth lookup or
`mock:` identity fallback. The backend must also be explicitly supplied;
this checkpoint does not select a listener or treat a mock-auth demo server
as a real-token verifier.

`EfrpsApp` and `AppSessionScope` accept the externally owned optional
`caretakerEnrollmentController`. When it is provided, the caretaker dashboard
uses its confirmation panel instead of the legacy direct-registration button.
The panel refuses a controller borrowed from a different account-session
instance. The existing login screen and account-session gate are reused.
The composition that creates this controller must dispose it before disposing
the borrowed account session. Removing the optional injection preserves the
existing dashboard behavior.

## Behavior

- Construction and unsolicited messages never request permission or a token.
- Enrollment requires the explicit button, Android, the push flag, the exact
  development project, a matching credential uid, and a server-confirmed active
  caretaker profile. Signed-out, missing/cache/pending profiles, and other roles
  cannot start token setup.
- Auto-init is forced off before permission and token acquisition. Each token
  setup step has a bounded wait and sanitized failure state.
- Account changes, sign-out/re-login of the same uid, profile verification loss,
  and disposal invalidate unfinished token preparation. A late operation cannot
  enroll a newer account or clear that account's busy state.
- The existing parser/controller still matches the challenge to the pending
  request. FCM acceptance and a pending begin result do not display success.
  Only a matching active confirmation displays Device enrolled for notifications.
- Sign-out/account switch uses the initiating credential and exact generation
  for cleanup. Failed cleanup and ambiguous confirmation remain visible as
  uncertainty, including across a subsequent account session. The panel blocks
  a new enrollment while such an obligation remains unresolved.
- `pendingLifetime` is a required explicit composition argument. Tests select
  the existing proposed demo constant; this is not a production policy approval.

## Verification evidence

Automated, mocked checks only:

```cmd
flutter --no-version-check test --no-pub test/authenticated_enrollment_test.dart test/authenticated_caretaker_profile_test.dart test/push_notification_navigation_test.dart
```

Result: **45 passed** (31 new authenticated enrollment tests, 10 existing
caretaker profile tests, and 4 existing navigation tests). Auth/profile
observations, Firebase-style credential sessions, FCM tokens, foreground data,
and backend responses are synthetic. The UI test goes through the existing
login form and application scope with these doubles. It is not real Firebase
ID-token verification. No real credential, Google, emulator, or phone access
was involved. Earlier demo/HTTP/backend suites were not repeated.

Affected-file static analysis also passed with **No issues** for the
controller, panel, app, session scope, dashboard, and new test file. The final
test-file edits after the passing test run only added braces for style lints;
analysis was rerun and the behavioral suites were reused.

## Boundary at the frontend checkpoint

Prepare an isolated backend composition using
`compose_production_registration_confirmation` and the existing production
ID-token verifier, with real FCM delivery explicitly selected only when run
manually. Keep the real-token listener separate from fake harness `18270` and
mock-identity phone demo `18271`. Choose the emulator profile/storage boundary
explicitly; a real Auth uid alone does not establish an active caretaker role.

The Auth verifier requires its own authorized credential to read Auth users
for revocation checks. Do not reuse the FCM sender credential, grant it Auth
permissions, infer credentials from defaults, or fall back to mock identity.
No credential access or IAM change is authorized by this code checkpoint.

Only after that backend boundary is prepared should a controlled debug
entrypoint select the frontend composition and a new APK/manual checklist be
prepared. No APK was rebuilt or installed for this frontend-only checkpoint.
Normal entrypoints, the working demo, running services, saved emulator state,
and Firebase billing/plan remain unchanged. Token rotation, background receipt,
same-proof recovery UI, and recovery across process death remain later work.

## Backend checkpoint — 2026-10-27

The isolated launcher is now prepared; see
`AUTHENTICATED_ENROLLMENT_BACKEND.md` for the full boundary, later manual CMD
commands, and test evidence. It selects the existing production token verifier
and FCM challenge adapter explicitly, with distinct external Auth/FCM principals,
an allowlisted real uid, and the named proposed policy. There is no mock fallback.

HTTP is `18272`. Its storage uses a **separate Firestore emulator at `8280`**
(hub/logging `4473`/`4573`), because sign-out on the old `8270` demo does not
release its FCM token ownership. The old services/data are preserved. A separate
explicit setup tool creates only a missing local role fixture; the launcher
never seeds/promotes a profile. Real Auth identity does not establish a
production caretaker role: the role source in this stage is the operator's
emulator fixture. Sanitized, read-only inspection is provided for the real uid.

Forty distinct offline tests passed across development runs (37 initial, then
three added targeted regressions). SDK verification is mocked and no real
credentials, Google requests, live emulator, or phone actions occurred. The
earlier frontend checks were reused. No normal entrypoint selects this path yet.
Next is the controlled debug Android composition and its APK/manual checklist;
the live test will need a separate, already-authorized Auth-user-read credential.

## Controlled Android checkpoint — 2026-10-27

`main_authenticated_enrollment_demo.dart` now selects the prepared integration
and `18272` backend using explicit instances of real Firebase Auth and read-only
live profile observation. The controlled shell reuses the existing login form
and enrollment panel, denies account/profile write workflows, displays source
labels/UID/request/generation, and retains cleanup uncertainty on the login page.
The shared login defaults remain unchanged. An optional installation store is
forwarded through the authenticated controller; this single-phone target uses
an explicit fixed label rather than a new random installation after restart.

Automated/mocked evidence: 75 distinct Flutter tests passed across the initial
74-test focused run and the added Auth-stream/sign-out regression. The improved
narrow-screen/1.5-text-scale test passed separately. Affected-file analysis is
clean. Build-only evidence and full CMD/manual steps are in the Android runbook.
No real login token, credential, Google/FCM call, live emulator, phone install,
or production write was exercised. The next task is the user-performed controlled
test, dependent on a separate existing authorized Auth-user-read credential.
