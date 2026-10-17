# FCM notification delivery test (Android debug)

One physical phone, one device token, one Firebase Console test message.
Not caretaker registration, not emergency dispatch, and not a campaign.

Entrypoint: `frontend/lib/main_fcm_token_probe.dart`  
Project: `efrps-development-35b58`  
Application id: `com.example.efrps_mobile`  
Phone: `R5CRC06R39Y`  
Messaging: installed `firebase_messaging` 16.7.0

The screen title is **FCM notification delivery test**. It shows the Firebase
project id. Token acquisition stays explicit: permission, `getToken` without
enabling auto-init, then a bounded `setAutoInitEnabled(false)`. A returned
token may be cached. The UI shows a fingerprint. The raw token stays in
memory and is copied only by **Copy token for Firebase Console**.

This app does not show a local notification of its own. A foreground receipt
and the Android notification shade are different checks.

- Foreground: the app is open and records message id, local receipt time, and
  notification title/body. An Android banner is not required.
- Background: press Home so the process stays alive. Android displays the
  notification payload. Tap it and the app shows **Opened from test
  notification** only when the SDK supplies that message.
- Cold start: the process was terminated, then a tap launches it. That uses
  `getInitialMessage`. Swiping the app out of Recents can terminate the
  process. Settings **Force stop** is different: Android blocks FCM until you
  open the app yourself, so a missing message after force-stop is not a
  failed delivery.

Console “test sent” is not proof the phone received anything.

## Build

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
flutter build apk --debug -t lib/main_fcm_token_probe.dart
```

## Install and launch

`install -r` replaces the current app with the same application id. It does
not clear app data. Do not clear app data or delete the FCM token.

```bat
set ADB=C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe
"%ADB%" devices
"%ADB%" -s R5CRC06R39Y install -r "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend\build\app\outputs\flutter-apk\app-debug.apk"
"%ADB%" -s R5CRC06R39Y shell am start -n com.example.efrps_mobile/.MainActivity
```

The phone needs internet to the development Firebase project. `adb reverse`
is not the transport.

## Send one test message

1. On the phone, tap **Obtain FCM token** and allow notifications if asked.
2. Tap **Copy token for Firebase Console**. Do not paste the token into a
   file, log, or the emulator registration bridge.
3. In Firebase Console, open project `efrps-development-35b58`.
4. Use Messaging’s notification composer only far enough to reach
   **Send test message** for a single device. Paste the copied token there.
5. Title: `EFRPS test`  
   Body: `Notification delivery test only.`
6. Send that test message. Do not publish, schedule, or review a campaign.
   Do not target a topic or all users. Do not add patient information or
   other custom data.

## Checks

1. Background: press Home. Do not force-stop the app. Android should display
   the notification. Tap it. The app should show **Opened from test
   notification** with the message id, a local receipt time, title
   `EFRPS test`, and body `Notification delivery test only.`
2. Foreground: leave the app open and send another single-device test
   message with the same title and body. The screen should record a
   foreground receipt. An operating-system banner is not required, and this
   app does not create one.
3. Optional cold start: swipe the app away from Recents so the process can
   die, send one more single-device test message, then tap the notification
   so Android launches the app. **Opened from test notification** appears
   only if the SDK supplies the message. Do not use Force stop for this
   check.

A fingerprint, a copied token, or Console accepting the test is not delivery.
Delivery is the shade notification or the receipt recorded on the phone.

## User-reported phone check (2026-10-18)

**USER-REPORTED** on a physical Android phone, not an automated test:

- A Firebase Console single-device test appeared in the Android notification shade while the app was backgrounded.
- Tapping that notification opened the app, which recorded **Opened from test notification**.
- With the app open normally, a test sent from the PC Console produced a new foreground receipt with message details. No notification-bar display was expected for that check.

Cold-start delivery, force-stop delivery, caretaker registration, a Python sender, and emergency dispatch were not part of this check and are not claimed.

A later manual Python HTTP v1 send is recorded separately in `backend/FCM_HTTP_V1_SEND.md`. It is not part of the Console checks above.
