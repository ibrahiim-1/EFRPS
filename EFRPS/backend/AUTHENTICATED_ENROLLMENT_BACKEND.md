# Authenticated enrollment backend — prepared, not run live

## Checkpoint: 2026-10-27

This is a controlled real-Auth / real-FCM backend with local emulator role
fixtures and registration storage. No live credential, OAuth, FCM, emulator,
or phone operation was performed while implementing it. A controlled Android
entrypoint is now prepared in the next checkpoint; use
[AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md](AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md)
for the current APK, full CMD workflow, and manual checklist. The normal
application entrypoints remain unchanged. Historical backend-only scope below
is retained separately from the Android checkpoint's build evidence.

## Isolation and evidence boundaries

- HTTP: `127.0.0.1:18272`, fixed loopback bind, no port fallback.
- Storage: `demo-efrps-accounts` at **`127.0.0.1:8280`**.
- Emulator hub/logging: `4473` / `4573`, UI disabled.
- Existing fake harness `18270`, mock-identity demo `18271`, and its Firestore
  `8270` are untouched. Do not reset, reimport, or export over their state.
- Identity is verified by the existing `ProductionFirebaseIdTokenVerifier`
  for `efrps-development-35b58`, including `check_revoked=True`. The listener
  accepts only the explicitly selected caretaker uid after that verification.
- **Role authorization is an operator-provisioned emulator fixture.** It is
  not a production Firestore role check, and a real Auth uid alone is not a
  caretaker role. The launcher does not create or promote profiles.
- Challenge delivery uses the existing `FcmEnrollmentChallengeDelivery`.
  Begin/status and HTTP GET cannot return the proof. Only confirm can activate
  a binding, and cleanup remains tied to its exact generation.

The separate `8280` emulator matters: the old confirmation service retains
token ownership even after sign-out. Reusing `8270` and the phone's cached FCM
token with a real uid could therefore return `ownership_conflict` against
`careDemoA`. This demo uses a separate persisted store and preserves that
protection. It does not enable ownership transfer, delete old registrations,
rotate/delete the phone token, or reset the earlier emulator.

## Credentials and startup behavior

The launcher requires all of:

```text
--real-auth --real-delivery
--auth-credentials <absolute external JSON path>
--fcm-credentials <different absolute external JSON path>
--caretaker-uid <selected real uid>
--policy proposed_default
```

Both paths must be outside the entire Git checkout. The paths must not resolve
to the same file, and the loaded service-account emails must identify different
principals. Copying the same credential into another filename does not satisfy
this separation. Both files must target the development project and pinned
Google OAuth endpoint. There is no Application Default Credentials lookup.

The Auth credential needs already-authorized Auth-user-read access for the
existing verifier's revocation/user-state lookup. The FCM sender credential
must not be granted Auth permissions for this demo. No key creation, IAM,
billing, deployment, or credential access is authorized by this checkpoint.
If no separate authorized Auth credential is available, live testing remains
pending; do not substitute the FCM credential or weaken revocation checks.

Startup validates arguments and environment, refuses an Auth emulator or an
already-initialized named Auth Admin app, and binds `18272` **before** any
credential read. It then checks the existing active emulator caretaker profile,
loads the separate credentials, and composes the services. There is no automatic
begin, profile seed, OAuth refresh, or FCM send at startup. An occupied HTTP
port refuses before storage/credential access. Startup failure closes its socket;
shutdown also deletes the process-owned Admin SDK app, not remote resources.

The policy must be explicitly named. Its 300-second proposed lifetime remains
an unapproved production policy. The ready line is:

```text
authenticated_enrollment_ready port=18272 auth_access=not_yet_verified
```

That line means the listener is ready. It does not establish that Google has
accepted the Auth credential or that any real ID token has been verified.
The existing SDK verification/user lookup has its documented retry/timeout
behavior; a phone-side HTTP timeout does not cancel a server mutation.

## Commands for the later manual test

These are Windows CMD commands for the operator, **not commands executed in
this checkpoint**. Obtain the selected uid from the future authenticated app
session and use existing authorized credential files. Replace every placeholder
before running. Do not use `careDemoA` as the real-account uid.

Check listeners first; stop for unknown occupants without killing anything:

```cmd
netstat -ano -p tcp | findstr LISTENING | findstr /C:":8280 " /C:":4473 " /C:":4573 " /C:":18272 "
```

If the expected new emulator is already running, reuse it. Otherwise, only when
`8280`, `4473`, and `4573` are free, start it from a dedicated CMD terminal:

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

Use this dedicated export only. Do not import an earlier demo's saved state.
Graceful shutdown exports; a crash does not guarantee a checkpoint. Do not
restart existing services to change export flags.

In another CMD terminal, explicitly provision a missing local role fixture:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_CARETAKER_UID=REPLACE_WITH_REAL_UID"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.setup_authenticated_enrollment_profile --create-missing-emulator-caretaker --caretaker-uid "%EFRPS_CARETAKER_UID%"
```

This creates only a missing `users/<uid>` in `8280`. An existing active caretaker
is left unchanged; any other role/status refuses. Concurrent profile creation
cannot overwrite/promote another profile. No real Auth user is created and no
registration/challenge is minted by this command.

Then, in that terminal, select the distinct existing credentials and launch:

```cmd
set "EFRPS_AUTH_CREDENTIALS=C:\outside\existing-auth-user-read.json"
set "EFRPS_FCM_CREDENTIALS=C:\outside\existing-fcm-sender.json"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_authenticated_enrollment --real-auth --real-delivery --auth-credentials "%EFRPS_AUTH_CREDENTIALS%" --fcm-credentials "%EFRPS_FCM_CREDENTIALS%" --caretaker-uid "%EFRPS_CARETAKER_UID%" --policy proposed_default
```

`FIREBASE_AUTH_EMULATOR_HOST` must be unset in this dedicated terminal. The
launcher refuses it instead of silently clearing it or falling back. Launching
manually reads the two credentials. Google verification/OAuth and FCM calls
occur only when a real enrollment request is subsequently made. Keep this
terminal open; closing it does not roll back a committed confirmation.

The phone setup should reverse **only HTTP `18272`**. Do not reverse
`8280`, and do not rebind/remove existing demo mappings. No new APK or phone
install command was supplied at this backend checkpoint; use the Android
runbook above for the subsequently prepared named APK.

## Sanitized inspection

In a separate CMD, set the real uid and request id shown by the future app:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "EFRPS_CARETAKER_UID=REPLACE_WITH_REAL_UID"
set "EFRPS_AUTH_REQUEST=REPLACE_WITH_REQUEST_ID"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.inspect_authenticated_enrollment --caretaker-uid "%EFRPS_CARETAKER_UID%" --request "%EFRPS_AUTH_REQUEST%"
```

Inspection is read-only and checks ownership. It prints the selected uid,
challenge status/acceptance, registration generation/active state, and a boolean
showing which registration matches the challenge's installation. Tokens, proofs,
credentials, installation strings, and malformed document strings are omitted.
FCM acceptance alone is not confirmation. After sign-out, the matching generation
should be inactive; a confirmed challenge may remain confirmed.

## Automated verification

The new test file contains **40 distinct offline tests**, all passed across
the development runs: the initial 37-test suite, two added ownership/profile-race
regressions, and one added full-composition startup/cleanup regression. The last
three were run individually; unchanged earlier cases were not repeated merely
for the checkpoint. The complete focused suite can be run later with:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
python -m ai.verification.verify_authenticated_enrollment_launcher
```

SDK token verification is mocked. The real verifier/delivery classes are selected,
but credentials are synthetic, delivery in protocol tests is fake, storage is
in memory, and handler HTTP uses an in-memory socket. The bind test replaces bind
and listen; it does not occupy `18272` or any emulator port. Configuration and
startup ordering are checked without starting an emulator. Installed Certificate
constructor source was inspected to confirm it accepts the explicit parsed dict;
no real certificate file was opened. Prior Auth cryptographic, FCM, Flutter, and
live-emulator suites were not rerun because their implementation was unchanged.

## Boundary at the backend checkpoint

Prepare a controlled debug Android entrypoint using the existing real login,
explicit Auth instance, authenticated enrollment controller, and `18272` HTTP
adapter. Confirm its account/profile-source labels and prevent accidental use
of `18270`, `18271`, or a Firestore port as the token-bearing HTTP destination.
Then build a named debug APK and provide manual enrollment/cleanup steps.

Real Auth access, real FCM confirmation through this launcher, and the new
emulator/phone composition remain untested. Production Firestore roles/writes,
background intake, token rotation, durable installation identity, and process-death
recovery remain outside this checkpoint. On an ownership conflict, inspect and
stop; do not delete saved ownership state or weaken the ownership rule to pass
the test. The earlier `careDemoA` manual results remain separate user evidence.
