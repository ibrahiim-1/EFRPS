# efrps_mobile

Flutter frontend for EFRPS (Android + Web).

## Firebase setup (core only)

- **Project:** `efrps-development-35b58`
- **Platforms configured:** Android and Web
- **Scope:** Firebase **core** initialization only (`firebase_core`). Auth, Firestore, Functions, FCM, Analytics, and Hosting are **not** enabled in this step.
- **Android applicationId:** `com.example.efrps_mobile` (matches generated `google-services.json`)

Generated client config:

- `lib/firebase_options.dart`
- `android/app/google-services.json`
- `firebase.json` (FlutterFire mapping)

Startup: `lib/main.dart` awaits `Firebase.initializeApp` before launching `EfrpsApp`. Widget tests pump `EfrpsApp` directly and do not require Firebase.

### Why `flutter_web_plugins` is listed

`firebase_core_web` registers a web plugin. On the resolved `firebase_core_web` version used here, that package does not pull `flutter_web_plugins` into `package_config.json`, so the generated web plugin registrant fails with “Couldn't resolve the package 'flutter_web_plugins'”. The SDK dependency is declared explicitly so web builds can resolve the registrant. It is **not** an additional Firebase product.

### Web release builds and the `#` path

The repository path contains `SEMESTER #07`. `flutter build web` from that original path fails because `#` is treated as a URI fragment when reading build inputs.

**Workaround:** copy the frontend (excluding `build/` and `.dart_tool/`) to a path without `#`, run `flutter pub get` using the same `pubspec.lock`, then `flutter build web` from that copy. Do not edit the temporary copy independently; treat it as a build mirror of the working tree.

Debug `flutter run -d web-server` from the original path works after the `flutter_web_plugins` fix.

### Android

- A **debug APK** has been compiled successfully (`flutter build apk --debug`).
- **Physical Android runtime** was not tested.
- `flutter doctor` may still report missing Android **cmdline-tools** and unknown **license** status. Accept licenses / install cmdline-tools before relying on full Android toolchain checks:

```text
flutter doctor --android-licenses
```

### Not implemented yet

Do not treat login, registration, password reset, Firestore data access, or notification delivery as connected. Existing screens and debug in-memory mock workflows remain local demos.
