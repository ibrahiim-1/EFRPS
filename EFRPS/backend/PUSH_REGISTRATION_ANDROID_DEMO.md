# Physical Android — push registration verification demo

Baseline: **`09ffae7`** (emulator registration bridge).  
Scope: **registration only** — FirebaseAuth Android SDK sign-in, ID token via
`FirebaseAuthPushSession` / `SessionPushCredentialProvider`, and
`HttpPushRegistrationBackend`. **Not** FCM delivery.

Banner in-app: **Local registration test — no notifications**.

---

## What this proves / does not prove

| Proves | Does not prove |
|---|---|
| Auth emulator sign-in on a physical phone via `adb reverse` | Real FCM token acquisition |
| Named demo Firebase app (no live `DefaultFirebaseOptions` fallback) | Notification display / delivery |
| Real Auth ID token → HTTP upsert/deactivate on the loopback bridge | Production credentials / billing |
| Stable synthetic token + installation id ownership rules | iOS / web push |

---

## Synthetic credentials (deterministic)

| Account | Email | Password | Role |
|---|---|---|---|
| Caretaker A | `a@demo.test` | `123456` | caretaker |
| Caretaker B | `b@demo.test` | `123456` | caretaker |
| Patient | `p@demo.test` | `123456` | patient |

If `demo_manifest.json` already has UIDs, setup updates those Auth accounts in place (email and password only) and the matching profile email. It does not sign up replacement accounts.

Stable identities (do **not** rotate to bypass ownership rejection):

- installationId: `inst_push_reg_android_manual_demo`
- synthetic token: `synthetic-fcm-token-push-reg-android-manual-demo` (never print in diagnostics)

Project: `demo-efrps-accounts` · App id: `com.example.efrps_mobile`

PC endpoints (loopback only — never bind `0.0.0.0` / LAN):

| Service | Endpoint |
|---|---|
| Auth | `127.0.0.1:9260` |
| Firestore | `127.0.0.1:8260` |
| Registration bridge | `127.0.0.1:18260` |

Persistent state: `ai/evaluation/FallResponse/push_registration_android_demo/`  
(manifest + emulator export). Manifest without export → start/setup **refuse**
(no silent reseed).

---

## Build verification (PC — separate from phone testing)

| Check | Result |
|---|---|
| `flutter analyze` (demo + bootstrap + synthetic adapter) | **No issues found** |
| Focused Flutter demo/bootstrap tests | **16 passed** |
| `flutter build apk --debug -t lib/main_push_registration_android_demo.dart` (+ dart-defines below) | **Built** `frontend\build\app\outputs\flutter-apk\app-debug.apk` |
| `npm run test:push-registration-bridge` (reused) | **23 passed** |
| `npm run test:push-registration-bridge-flutter` (reused) | **1 passed** |

Build command:

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
flutter build apk --debug -t lib/main_push_registration_android_demo.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=true --dart-define=EFRPS_PUSH_ENVIRONMENT=demo-efrps-accounts --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9260 --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8260 --dart-define=EFRPS_PUSH_BRIDGE_BASE=http://127.0.0.1:18260
```

Physical-device verification is **user-reported** below. It is not an automated test result.

---

## Windows CMD — separate windows

Use known adb if needed:

`C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe`

### Window 1 — emulators (leave running)

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run emulators:push-registration-android-demo
```

Wait until Auth `:9260` and Firestore `:8260` are ready. If ports are occupied,
the script **exits** and leaves other stacks alone.

### Window 2 — setup + bridge (leave bridge running)

First time / after empty start:

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run setup:push-registration-android-demo
npm run serve:push-registration-bridge
```

Rerun setup is safe when UIDs match the saved manifest; inconsistent bindings
are refused.

### Window 3 — selected-device USB reverse, install, run

1. Enable USB debugging; connect the phone; accept the RSA prompt.
2. Select the device (if multiple):

```bat
set ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe
"%ADB%" devices
```

3. Reverse the three PC ports onto the phone’s loopback:

```bat
"%ADB%" -s DEVICE_SERIAL reverse tcp:9260 tcp:9260
"%ADB%" -s DEVICE_SERIAL reverse tcp:8260 tcp:8260
"%ADB%" -s DEVICE_SERIAL reverse tcp:18260 tcp:18260
"%ADB%" -s DEVICE_SERIAL reverse --list
```

4. Install the **already built** demo APK (does not uninstall or clear data):

```bat
"%ADB%" -s DEVICE_SERIAL install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-debug.apk"
```

5. Launch the demo activity (manual UI from here):

```bat
"%ADB%" -s DEVICE_SERIAL shell am start -n com.example.efrps_mobile/.MainActivity
```

Confirm the yellow banner: **Local registration test — no notifications**.

Optional: stop reverse when finished:

```bat
"%ADB%" -s DEVICE_SERIAL reverse --remove-all
```

---

## Manual checklist (expected results)

### 1. Caretaker A — Ready

- Sign in as Caretaker A.
- Expect **Server-confirmed Ready**, role `caretaker`, status `active`.
- Banner still says registration test — **no** notification-delivery success.

### 2. Synthetic registration (real Auth credential + HTTP adapter)

- Tap **Register with synthetic token**.
- Expect phase `registered`, bindingGeneration ≥ 1, installation id
  `inst_push_reg_android_manual_demo`.
- PC inspect (sanitized — no tokens):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run inspect:push-registration-android-demo
```

Expect an active `deviceRegistrations` doc for caretaker A with that
installation id; token field shown only as `<redacted>`.

### 3. Exact-generation deactivate / sign-out

- Tap **Sign out**.
- Local UI returns to login immediately (not trapped signed-in).
- Re-run inspect: registration for A should be `active=false` (or absent after
  cleanup). Offline/timeout may leave a residual active server row — that is a
  documented limitation, not false local success.

### 4. App restart + same-account re-register

- Force-stop / relaunch the app (same APK).
- Sign in as Caretaker A again; register again.
- Expect success with the **same** installation id (not a new id invented to
  dodge ownership).

### 5. Patient denied

- Sign in as Patient; Ready with role `patient`.
- Register → failure requiring Ready active Caretaker (never `registered`).

### 6. Caretaker B cannot take A’s token

1. Sign in as A; register until phase `registered`.
2. On the PC, run `npm run inspect:push-registration-android-demo` and confirm
   A has `active=true` for the stable installation id.
3. Sign out, sign in as B, register (same synthetic token + installation id).
4. Expect failure `ownershipConflict` (sanitized). Do **not** rotate the
   synthetic token or installation id to bypass this.
5. If inspect already shows A `active=false` (deactivate finished), re-register
   as A first so ownership is active again before B’s attempt.

### 7. Unavailable bridge — bounded failure

- Stop the bridge process in Window 2.
- As Caretaker A, try register.
- Expect phase `failed` / unavailable — **never** `registered`.
- Restart `npm run serve:push-registration-bridge` before further tests.

---

## Implementation notes

- Entrypoint: `frontend/lib/main_push_registration_android_demo.dart`
- Messaging: `SyntheticDemoPushMessagingAdapter` only (no
  `FirebasePushMessagingAdapter`)
- Bootstrap: named Firebase app `efrps-push-registration-demo`,
  `automaticHostMapping: false`, no web `setPersistence` on Android
- Debug cleartext: `android/app/src/debug` network security for `127.0.0.1` /
  `localhost` only; release unchanged
- `main.dart` / `main_emulator.dart` unchanged in behavior (shared bootstrap
  gains optional params with prior defaults)

---

## USER-REPORTED physical Android evidence

Reported by the user after manual testing on a physical phone with `adb reverse` to Auth `:9260`, Firestore `:8260`, and bridge `:18260`. This is **not** an automated suite result.

It proves FirebaseAuth Android SDK sign-in, an ID token through `FirebaseAuthPushSession` / `SessionPushCredentialProvider`, and synthetic-token register/deactivate through `HttpPushRegistrationBackend`. It does **not** prove real FCM token acquisition or notification delivery.

| # | Check | User-reported result |
|---|---|---|
| 1 | Caretaker A Auth SDK login and server-confirmed Ready | Passed |
| 2 | Synthetic-token registration through the HTTP bridge | Passed |
| 3 | Exact-generation deactivation after sign-out | Passed |
| 4 | App restart / session restoration and same-installation re-registration | Passed |
| 5 | Patient registration denied | Passed |
| 6 | Caretaker B ownership conflict | Passed |
| 7 | Bridge unavailable is a bounded failure; retry succeeds after recovery | Passed |

## Gaps after this demo

- Trusted bridge remains emulator/loopback only
- Real FCM token acquisition and notification delivery are still unproven
- Sign-out deactivation can still leave a server registration active if the bridge is unreachable
