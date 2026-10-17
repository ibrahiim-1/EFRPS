# Real FCM token probe (Android debug)

Device-token verification only. Not caretaker registration and not emergency
notification delivery.

Entrypoint: `frontend/lib/main_fcm_token_probe.dart`  
Project: `efrps-development-35b58`  
Application id: `com.example.efrps_mobile`  
Messaging: installed `firebase_messaging` 16.7.0

The screen shows **Real FCM token test — no emergency dispatch** and the
Firebase project id. Nothing runs until **Obtain FCM token**. The UI shows a
SHA-256 fingerprint, never the raw token. A fingerprint means a token string
was returned. It may be a cached token. It is not proof of a newly generated
token, current connectivity, caretaker registration, or notification delivery.

`getToken` is called with auto-init left disabled. This probe never calls
`setAutoInitEnabled(true)`. After the status is already terminal, it tries
`setAutoInitEnabled(false)` with the same 20-second bound. That call is not
required to read a token. If it times out or fails, the token status stays
terminal and the screen shows the cleanup result (`timedOut` or `failed`).
A timeout does not prove the saved flag is unchanged: the SDK call may still
finish after this probe stops waiting. Closing or killing the process does
not run that cleanup. `firebase_messaging_auto_init_enabled=false` in the
manifest does not override a value already saved by an earlier
`setAutoInitEnabled(true)`, including one left by a previous build of this
probe. The screen shows the saved value read before the disable attempt.

This build uses the phone’s internet connection to the development Firebase
project when a token must be fetched. `adb reverse` is not the transport.
Installing it replaces the registration-demo APK (same application id) and
does not clear app data. Do not clear app data or delete the FCM token to
force this test.

## Build

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
flutter build apk --debug -t lib/main_fcm_token_probe.dart
```

## Install and launch

```bat
set ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe
"%ADB%" devices
"%ADB%" -s DEVICE_SERIAL install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-debug.apk"
"%ADB%" -s DEVICE_SERIAL shell am start -n com.example.efrps_mobile/.MainActivity
```

## Manual checklist

1. The banner and project `efrps-development-35b58` are visible before any token work.
2. Tap **Obtain FCM token**. Allow notifications if Android asks.
3. Status becomes **Token available (may be cached; not registered, not delivered)** and a short fingerprint appears. That result can happen from a cached token and does not prove the phone is online or that a new token was generated.
4. Deny permission and expect **Permission denied** with no fingerprint. Do not clear app data to create that case.
5. The screen shows the saved auto-init value from before the attempt, and a disable result of `disabled`, `timedOut`, or `failed`. This probe does not enable auto-init. Airplane mode is not a required failure: offline can still show a cached token.

Do not treat a fingerprint as connectivity, registration, or a delivered notification.

## User-reported phone check (2026-10-18)

**USER-REPORTED** on a physical Android phone, not an automated test:

- With notification permission granted, Firebase Messaging returned a token. The UI showed only a fingerprint.
- The UI reported auto-init disabled before the attempt, and the disable attempt succeeded.
- With notifications disabled, the result was permission denied and no fingerprint.
- With notifications enabled again, a token was available.

The returned token may be cached. This does not prove a fresh network registration, caretaker or backend registration, notification delivery, or emergency dispatch.
