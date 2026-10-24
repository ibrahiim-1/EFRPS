# Local enrollment test — test identity, real FCM

This is a manual phone check. It is not production Auth and it is not a
production Firestore registration. The automated tests do not install the
APK, read a service-account file, or send FCM.

The phone uses the development Firebase Messaging app
(`efrps-development-35b58`, `com.example.efrps_mobile`). The caretaker is the
injected uid `careDemoA` with bearer `mock:careDemoA`. Confirmation HTTP is
real. The challenge proof arrives only as an FCM data message. The
registration document is written only to the Firestore emulator at
`127.0.0.1:8270`, project `demo-efrps-accounts`.

## What stays isolated

| Port | Process | This demo |
|---|---|---|
| `18271` | Real-delivery enrollment HTTP, loopback only | Phone confirms here after USB reverse |
| `8270` | Firestore emulator, hub `4472`, logging `4572` | Computer only. Do not reverse this port |
| `18270` | Fake-delivery harness | Leave it unchanged. Do not use it for this demo |
| `18260`, `9260`, `8260` | Registration bridge and its emulators | Leave them unchanged |
| `8080`, `8088`, `8200`–`8260`, `9099`, `9200`, `9210`, `9230`, `9250` | Other manual stacks | Leave them unchanged |

The real-delivery process refuses to bind if `18271` is occupied. It does not
reuse `18270`. It has no `/harness/` path, so the phone cannot fetch the
proof from HTTP. Restarting it does not delete emulator documents and does
not mint a new challenge by itself.

The commands below are **Windows CMD**, for the user to run manually. The
agent did not run them against the phone or real credentials during review.
The user's subsequent manual results are recorded at the end of this file.
Keep the phone unlocked, on the demo screen, and connected to the internet:
only foreground messages are handled. Leaving the screen, force-stopping,
or backgrounding the app is not a supported delivery test.

`adb` is installed outside PATH on this checkout's computer. In the install
terminal, verify the serial from the earlier runbook before continuing:

```cmd
set "EFRPS_ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe"
set "EFRPS_DEMO_SERIAL=R5CRC06R39Y"
"%EFRPS_ADB%" devices -l
"%EFRPS_ADB%" -s %EFRPS_DEMO_SERIAL% reverse --list
"%EFRPS_ADB%" -s %EFRPS_DEMO_SERIAL% reverse --no-rebind tcp:18271 tcp:18271
```

If that exact reverse already exists, keep it. If another mapping occupies
the port, stop and inspect it; do not remove all reverse mappings. Do not
reverse `8270` or change the fake harness mapping for `18270`.

The phone then uses `http://127.0.0.1:18271`. FCM itself still needs
internet on the phone. Reverse does not carry the Firebase message.

## Start the computer side

First check listeners from CMD. Do not stop an occupant:

```cmd
netstat -ano -p tcp | findstr LISTENING | findstr /C:":8270 " /C:":4472 " /C:":4572 " /C:":18270 " /C:":18271 "
```

If the expected `8270` Firestore emulator is already running, reuse it and
skip its startup. Verify its hub reports Firestore on `8270`:

```cmd
curl.exe --fail --silent --show-error http://127.0.0.1:4472/emulators
```

If any of `8270`, `4472`, or `4572` has an unknown occupant, stop here; do
not kill it. If `18271` is occupied, identify the process before starting
another launcher. Leave `18270` and all other stacks alone.

Only when those three emulator ports are free, start from `backend` in a
terminal you leave open. This dedicated, ignored state folder imports its
own checkpoint when present and exports on graceful shutdown. It does not
use or overwrite the registration-bridge, inbox, or fall-response exports.
No enrollment-demo checkpoint was found here during the review. If yours
is saved elsewhere, set `EFRPS_ENROLLMENT_STATE` to that folder instead.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set "EFRPS_ENROLLMENT_STATE=D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\ai\evaluation\FallResponse\enrollment_fcm_demo\emulator_data"
if exist "%EFRPS_ENROLLMENT_STATE%\firebase-export-metadata.json" (
  firebase emulators:start --config firebase.push-enrollment-confirmation.json --only firestore --project demo-efrps-accounts --import="%EFRPS_ENROLLMENT_STATE%" --export-on-exit="%EFRPS_ENROLLMENT_STATE%"
) else if exist "%EFRPS_ENROLLMENT_STATE%\" (
  echo STOP: State folder exists without export metadata. Inspect it before starting.
) else (
  firebase emulators:start --config firebase.push-enrollment-confirmation.json --only firestore --project demo-efrps-accounts --export-on-exit="%EFRPS_ENROLLMENT_STATE%"
)
```

If the state folder already exists without export metadata, this command
stops instead of starting empty. Graceful Ctrl+C exports; a crash
does not guarantee a checkpoint. Do not restart an existing emulator just
to add these flags.

In a second CMD terminal, start the launcher. The prompt asks for a path,
not the contents of the JSON. Use the existing development FCM service
account file outside the entire Git checkout. Do not create a key, change
billing, or change the Spark plan as part of this checklist.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8270"
set /p "EFRPS_FCM_CREDENTIALS=Absolute service-account JSON path outside the checkout: "
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.serve_enrollment_real_delivery --real-delivery --credentials "%EFRPS_FCM_CREDENTIALS%"
```

Both `--real-delivery` and `--credentials` are required. A relative path, a
path inside this repo, or either flag alone exits before the file is opened.
The ready line is `enrollment_real_delivery_ready port=18271`. The policy
line says `proposed_default` and `lifetime_seconds=300`. That bound is not
an approved production policy.

If `users/careDemoA` is already in the emulator, it is left as it is. A
profile that is not an active caretaker makes begin return
`profile_ineligible`. Existing device registrations are not deleted.

Starting the launcher reads that credential and seeds only a missing demo
profile in the emulator. OAuth and the real FCM send occur after the phone
presses Start enrollment. No Google permission or service-account access
has been verified by the automated checks.

## APK and manual installation

The reviewed APK is
`frontend/build/app/outputs/flutter-apk/app-enrollment-fcm-demo-debug.apk`.
It was rebuilt because the token error/timeout handling changed. The prior
APK is preserved beside it as
`app-debug-before-enrollment-review-20261024.apk`.

For a later source change only, rebuild from `frontend` and copy only after
a successful build:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
flutter build apk --debug -t lib/main_enrollment_fcm_demo.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true --dart-define=EFRPS_PUSH_ENVIRONMENT=efrps-development-35b58 --dart-define=EFRPS_ENROLLMENT_HTTP_BASE=http://127.0.0.1:18271
```

That build writes `build/app/outputs/flutter-apk/app-debug.apk`; it does not
refresh the named reviewed copy automatically. No rebuild is needed for
the current reviewed copy.

In the install terminal with `EFRPS_ADB` and `EFRPS_DEMO_SERIAL` set above:

```cmd
"%EFRPS_ADB%" -s %EFRPS_DEMO_SERIAL% install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-enrollment-fcm-demo-debug.apk"
```

This replaces the installed debug app for `com.example.efrps_mobile` while
retaining its data. If Android reports a signing/package conflict, stop;
do not uninstall or clear app data to work around it. Open the app yourself.
The screen title is “Local enrollment test — test
identity, real FCM”. It states that registration is stored only in the
emulator.

## Inspect without secrets

From `EFRPS`, using the request id shown on the phone. Replace
`PASTE_REQUEST_ID_HERE` before running the commands, then enter each command
on its own line. `set` assigns the id directly; it does not wait for input:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8270"
set "EFRPS_ENROLLMENT_REQUEST=PASTE_REQUEST_ID_HERE"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.inspect_enrollment_emulator_state --request "%EFRPS_ENROLLMENT_REQUEST%"
```

The output has challenge `status` and `deliveryAccepted`, then each
registration's `bindingGeneration` and `active`. It does not print a device
token, a proof, or an ID token. It does not create or delete documents.

`deliveryAccepted=True` with `status=pending` means FCM accepted the send.
The registration is active only after confirm. `Registered` on the phone is
that confirm result.

## Checklist

1. **Explicit enrollment.** Before Start enrollment, the screen says
   Not registered. Press the button once. Permission is requested then.
   Auto-init is forced off before the token read. A second press starts a
   new request id. It does not retry the previous proof.
   Keep the app foreground and record the request id before sign-out.
2. **Real challenge and confirmation.** After the data message arrives, the
   screen says Registered, with a generation and Active: true. Inspection
   shows the challenge confirmed and that generation active. There is no
   local notification and no emergency screen.
3. **Sign-out cleanup.** Press Sign out test identity. The phone should
   leave Registered. Inspection for that generation should show
   `active=False`. If the cleanup-uncertain sentence is on screen, the
   emulator binding was not proven inactive.
4. **An unmatched challenge cannot register.** Do not press the button, or
   compare a message whose request id is not the one on screen. The screen
   stays Not registered, and inspection does not gain an active registration
   for that message.
   Without a deliberately supplied mismatched message, observing an idle
   screen checks only the no-button case. Mismatch rejection is automated,
   mocked evidence until such a message is manually tested.
5. **Uncertainty is not success.** `challenge_uncertain`,
   `challenge_undelivered`, `confirmation_timeout`, or the cleanup-uncertain
   sentence stays Not registered. FCM acceptance is not a registration.
   A timeout does not mean the server missed the confirm: the confirm may
   still have committed. Use inspection before repeating the button.
   Token setup failures show `Enrollment did not start.`; each token setup
   step has a 30-second wait bound. A late timed-out token does not begin an
   enrollment. Do not confuse this with a confirmation timeout.

## Restart and lost phone state

The pending challenge, the proof, the installation id, and the initiating
credential are memory-only. Force-stopping the app or rebooting the phone
drops them. It does not delete the emulator documents and it does not start
a new enrollment. A challenge that already confirmed can remain active in
the emulator with no generation left on the phone, so exact-generation
sign-out cannot run until you still have that generation from inspection.
Killing the Python process does not roll back a confirm that committed.
Start the launcher again only to serve new HTTP calls. It will not recreate
the lost phone session and it will not wipe `users/careDemoA`.

## Recorded manual result — 2026-10-24

The user reported successful APK installation. Their CMD inspection
screenshot for `enroll_1792850338013_1` showed `status=confirmed`,
`deliveryAccepted=True`, and one active registration for `careDemoA` with
`bindingGeneration=1`. After the sign-out and reinspection instructions,
the user reported the expected Not registered / generation 1 `active=False`
results. Cleanup is user-reported without a second screenshot.

The subsequent force-stop/reopen check after sign-out was also reported
passed: without pressing Start enrollment, the phone showed Not registered
with no request/generation and the old generation 1 remained `active=False`
in inspection. No screenshot was provided for this check. It does not
establish recovery when an active binding loses its phone state.

The basic enrollment and sign-out flow passed in this user-performed demo.
These observations are separate from mocked automated tests and do not
establish production Auth, production Firestore, background delivery,
recovery after restart with an active binding, or manually tested
mismatch/uncertainty behavior.
