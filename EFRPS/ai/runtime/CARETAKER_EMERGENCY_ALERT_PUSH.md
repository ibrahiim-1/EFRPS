# Caretaker emergency alert push (Android-first)

Baseline: **`91a292b`**. **Slice A implemented** (Python dispatch foundation,
registration contracts, fake transport, focused tests). **Slice B1
implemented** (Android push client foundation + authorized navigation;
fail-closed without trusted registration backend; no real FCM sends).

**Durable alert created ≠ transport accepted ≠ device delivered ≠ viewed ≠
acknowledged ≠ help dispatched.** Clinical resolution and inbox publication
remain independent of push outcomes.

Push eligibility is **only** existing Stage-1 alerts for
`EMERGENCY_USER_REQUESTED` and `EMERGENCY_NO_RESPONSE` (journal status
`created`). Skips and non-emergencies never enqueue push. Hardware assembly
remains deferred. Client push remains **default-off**
(`EFRPS_EMERGENCY_ALERT_PUSH` unset / false).

---

## Slice A — implemented contract

### Invocation (explicit; not clinical)

| Entry | Role |
|---|---|
| `run_push_dispatch_sweep(...)` | Discover created-alert candidates, ensure plans, advance targets |
| `list_created_alert_candidates_from_state_dir(state_dir)` | Read-only journal discovery |
| `ensure_push_dispatch_plan(...)` / `advance_push_target(...)` | Plan + per-target progression |

**Not** hooked into `FallResponseProcessor`, clinical resume, or inbox
publication. Push failures cannot change clinical completion or
`alerts_published`.

Module: `ai/runtime/records/caretaker_emergency_alert_push.py`  
Verify: `python -m ai.verification.verify_caretaker_emergency_alert_push`  
npm: `npm run test:caretaker-emergency-alert-push` (from `backend/`)

### Policy (explicit; TEST defaults labeled)

`require_push_dispatch_policy` — policy is mandatory. No production emergency
push policy is established.

**`TEST_ONLY_PUSH_DISPATCH_POLICY`** (`label=TEST_ONLY_DEFAULTS`) — **TEST
defaults only, not approved production emergency policy:**

| Field | TEST value |
|---|---|
| TTL | 300 seconds |
| Max attempts per target | 8 |
| Max registrations (initial fan-out cap) | 5 |
| Claim lease | 30 seconds |
| Base retry delay | 1 second (exponential; transport `retry_after` honored) |

**Expiry** = locked alert operational `createdAt` + TTL. Not discovery time,
restart time, or naive clinical timestamps.

### Identity

Collision-safe SHA-256 ids via `document_id_for` over project-scoped namespace
`efrps_push:{projectId}` and canonical tuples (record-separator joined). No
underscore concatenation of unrestricted ids. Ids are stable within a project;
**they do not make FCM idempotent.**

| Entity | Path |
|---|---|
| Dispatch plan | `pushDispatches/{pushDispatchId}` |
| Per-registration target | `pushDispatches/{id}/targets/{targetId}` |
| Device registration | `users/{uid}/deviceRegistrations/{registrationDocId}` |
| Token ownership | `pushTokenOwnership/{ownershipId}` |

### Eligibility

1. Candidate from durable journal: `alerts_published` + status `created` +
   locked link/caretaker/`alert_created_at`
2. Verify matching stored alert bindings (patient/caretaker/link/fall/createdAt
   + emergency resolutionStatus)
3. Never plan POSSIBLE_FALL, DISMISSED, skipped publications, or mismatches

### Plan + targets

- One alert dispatch plan; separate per-registration target state
- Initial active registrations locked at plan time (deterministic sort by
  `registrationDocId`); overflow recorded in `excludedTargets` with
  `cap_exceeded` — **not** silent full fan-out (`fanOutComplete=false`)
- **`skipped_no_registration` is terminal** for that alert’s initial plan;
  later registration does **not** automatically reopen old alerts
- One device `accepted` does not hide another device’s failure or cause
  successful devices to be resent

### Pre-attempt revalidation

Before every send: active Patient + Caretaker, exact original relationship
(`linked` / `pending_unlink` with same `linkId`), matching alert, and current
registration ownership. Ended/replaced links → `access_revoked`. Never retarget
after relink.

### Claims / uncertainty

Recoverable claims with `claimOwnerId`, `claimGeneration`, lease expiry.
An **active unexpired claim blocks another send for any owner id** (same-owner
resweep included). Callback fencing uses `claimGeneration` (plus recorded owner
on apply); owner-name reuse is not proof an earlier attempt stopped.
Transport exceptions are treated as uncertain and leave the claim held until
lease expiry. Lost/uncertain results may retry after expiry and **may duplicate
acceptance/display**.

### Aggregate plan completion

When every **present, validated** locked target is terminal:

| Aggregate | Meaning |
|---|---|
| `completed` | all accepted |
| `completed_partial` | ≥1 accepted; rest terminal |
| `failed` | all terminal; zero accepted |
| `access_revoked` / `expired` | specialized all-terminal cases when applicable |

Missing or invalid locked target documents keep the plan `open` (never silently
complete). Cap `excludedTargets` remain visible. Sweep `targets_attempted`
counts **transport sends only**, not expiry/revocation transitions.

### Fake transport outcomes

`accepted` | `transient` | `rate_limited` | `unregistered` | `malformed` |
`uncertain`

- Only definitive **`unregistered`** deactivates that exact registration
  **bindingGeneration**
- **`malformed`** (payload/configuration) → permanent target failure; does
  **not** deactivate registration
- Generic INVALID_ARGUMENT-style outcomes must not auto-deactivate (malformed
  path)

No HTTP client, credential loading, Firebase Admin, or real FCM.

### Notification content / future tap

Visible text is generic (`Emergency alert` / `Open the app to review an alert.`).
Data payload carries opaque `pushDispatchId`, `linkId`, `fallDocumentId` only.

**Future tap contract (Slice B+):** payload ids alone never authorize
navigation. Require verified Auth session, Ready Caretaker grant for the exact
relationship, and a freshly authorized matching alert before incident detail.

---

## Registration contract and security boundary

### Fields (Android)

`ownerUid`, `platform=android`, `registrationToken`, `projectId`,
`androidAppId=com.example.efrps_mobile`, `installationId`, `bindingGeneration`,
`active`, operational `createdAt`/`updatedAt`, canonical `registrationDocId`.

### Authoritative ownership

`pushTokenOwnership/*` is the source of truth for current token fingerprint
ownership (uid, registrationDocId, installationId, bindingGeneration). Client-
provided uid/token pairs are not authoritative alone. Ambiguous stale upserts
against a newer ownership generation fail closed. Account switch A→B with
failed A deregistration transfers ownership and deactivates A’s registration
at the recorded generation **in one atomic commit** with the new registration
and ownership pointer (version preconditions; no partial deactivate-then-fail).
Late deactivate for an old generation must not clear a newer generation.

### Persisted plan/target validation

Existing plans and targets are validated before use (including create-conflict
rereads): canonical ids/paths, project/app and patient/caretaker/link/fall
bindings, target membership in `lockedTargetIds`, `ownerUid == plan.caretakerId`,
registration path/payload/installation agreement, and claim/counter schema.
Malformed or conflicting saved state raises an explicit error and yields **zero
sends** — recipient bindings are never silently rewritten.

**Token-rotation policy:** a locked target remains send-eligible only while the
live active registration still matches the plan-time `installationId`,
`lockedBindingGeneration`, and `tokenFingerprint` (and ownership agrees).
Rotation bumps generation/fingerprint → target becomes `registration_invalid`
without deactivating the new generation; no retarget to a different registration
doc.

### What Slice A does **not** claim

- No production registration endpoint
- No Firestore Security Rules for registrations/dispatches
- Fake/in-memory records do **not** prove token possession or authenticated
  client registration security

**Future trusted boundary:** only a trusted writer (Admin / verified callable)
may upsert ownership transfers; clients may write own registration docs under
rules that still defer token-authority conflicts to the ownership document;
clients never write `pushDispatches/**`.

---

## Slice B1 — Android client foundation (implemented)

### Dependencies (resolved)

| Package | Constraint | Resolved |
|---|---|---|
| `firebase_messaging` | **pinned** `16.7.0` | `16.7.0` |
| `firebase_messaging_platform_interface` | transitive | `4.10.0` |
| `firebase_messaging_web` | transitive | `4.2.5` |
| `firebase_core` | `^4.15.0` (unchanged) | `4.15.0` |
| `firebase_auth` | `^6.7.0` (unchanged) | `6.7.0` |
| `cloud_firestore` | `^6.10.0` (unchanged) | `6.10.0` |

No unrelated FlutterFire upgrades. Application id remains
`com.example.efrps_mobile`.

### Platform / gating

- Android channel `efrps_emergency_alerts` created in `MainActivity`;
  `default_notification_channel_id` +
  `firebase_messaging_auto_init_enabled=false` in the app manifest.
  Plugin merge supplies `POST_NOTIFICATIONS` / FCM services.
- Runtime gate (all required): `EFRPS_EMERGENCY_ALERT_PUSH=true`, Android
  platform, and `EFRPS_PUSH_ENVIRONMENT` ∈
  `{demo-efrps-accounts, efrps-development-35b58}`.
- Web / non-Android / flag-off / unsupported env → push-free (no auto-init,
  token, or registration).

### Client architecture

| Piece | Role |
|---|---|
| `PushMessagingAdapter` (+ `Fake` / `Firebase`) | Permission, auto-init, token, message streams |
| `PushRegistrationBackend` (+ `Unavailable` / `Fake`) | Slice A–compatible upsert + exact-generation deactivate |
| `EmergencyAlertPushController` | Session-aware enable, registration, refresh, sign-out |
| `PushNotificationNavigator` | Strict payload parse + authorized incident open |
| `EmergencyAlertPushHost` | Foreground banner + tap/cold-start wiring |

Flutter **does not** write `deviceRegistrations`, `pushTokenOwnership`, or
`pushDispatches`. Default backend is `UnavailablePushRegistrationBackend`
(`isConfigured=false`): fail closed **before** enabling FCM auto-init,
requesting a token, or claiming registration success. Fake-backed tests exercise
the full lifecycle.

`main` / emulator entry points do **not** construct a live Firebase messaging
adapter or push controller; optional inject via `App` / `AppSessionScope`.
Until a trusted bridge is wired, production paths stay unavailable.

### Permission and account lifecycle (implemented)

- Explicit caretaker “enable notifications” action only — no startup prompt loop.
- Requires Ready active Caretaker + notification permission + configured backend.
- Generation guards + captured account/installation context on async callbacks
  (stale refresh must not register for a new account or deactivate a newer
  binding).
- Sign-out clears local state immediately; bounded best-effort backend
  deactivation must not trap the user signed-in.

**Residual limitations (documented in controller):** offline / timed-out
deactivation may leave a server registration active; notifications already
accepted by FCM cannot be recalled after sign-out.

### Receiving and opening (implemented)

- Foreground: generic in-app banner (no extra notification plugin).
- Background handlers: no navigation, fall resolution, or clinical mutation.
- Background tap + cold-start intents; strict minimal payload
  (`pushDispatchId`, `linkId`, `fallDocumentId`); reject malformed IDs and
  arbitrary URLs/routes.
- Before open: verified session → bound active Caretaker → server-confirmed
  access to the **exact original relationship** →
  `fetchAlertForCaretaker` (not latest-20 cache membership) → patient from
  authorized records → existing pinned incident details with
  patient/link/viewer guards.
- Deduped taps; pending navigation cleared on sign-out / account change /
  denial / disposal; access-revocation clearing while details are open.

### Review fixes (foundation checkpoint)

- Default-off, non-Android, and unsupported environments do not call messaging.
  Auto-init is queued and generation-owned, so an older enable cannot turn it
  back on after sign-out or a newer session.
- An upsert that finishes after sign-out or account switch is deactivated at
  that exact binding generation and is not applied to the new account.
- Notification open uses `fetchAlertForCaretaker` only. Latest-20 inbox
  membership is not consulted. A denied tap restores the previous patient
  selection. Cache-only relationship state (`accessUnverified`) waits until
  server-confirmed access or the access timeout; it does not open.

### Implemented vs tested vs not verified

| Behavior | This checkpoint |
|---|---|
| Flag / platform / unsupported environment: no messaging side effects | Focused Flutter tests, re-run |
| Missing backend fails closed before permission, auto-init, and token | Focused Flutter tests, re-run |
| Registration, refresh, sign-out, stale refresh, in-flight switch rollback | Focused Flutter tests, re-run |
| Direct alert fetch opens an older alert; list membership alone denies; denied tap restores selection; cache alert does not open; mismatched caretaker denies | Focused Flutter tests, re-run |
| Slice A eligibility, claims, ownership, isolation | Python suite, re-run (37) |
| Full Flutter suite | **Reused** prior evidence: **502 passed**. Not re-run; shared wiring was not behavior-changed beyond the push review fixes above |
| Android debug APK with push disabled | **Reused** prior evidence: build **succeeded** after depfile regeneration. Not rebuilt; no Gradle, SDK, manifest, or entrypoint inputs changed in this review |
| Real FCM token, device display, server send, phone UI | **Not verified** |
| Trusted registration callable / Admin bridge | **Not implemented** |
| Security Rules for registrations / deny client dispatch writes | **Not implemented** |

Flutter still has no direct write path to `deviceRegistrations`,
`pushTokenOwnership`, or `pushDispatches`. `main` / emulator entry points do
not construct a messaging adapter or push controller.

### Checks this checkpoint

- `python -m ai.verification.verify_caretaker_emergency_alert_push`: **37 passed**.
- Focused Flutter push tests: **17 passed**
  (`emergency_alert_push_controller_test`, `push_notification_payload_test`,
  `push_notification_navigation_test`).
- `dart analyze` on the push controller, registration backend, navigator, and
  those three test files: **clean**.

### Android build diagnosis and recovery (2026-10-17, reused)

- One verbose diagnostic build reproduced the null-parent failure with normal
  `lib/main.dart` and `EFRPS_EMERGENCY_ALERT_PUSH=false`.
  Error chain: `:app:compileFlutterBuildDebug` →
  `PreCreateOutputParentsStep.ensureOutput` → `GFileUtils.mkdirs` →
  `Cannot invoke "java.io.File.exists()" because "parent" is null`.
- Cause: generated `frontend/build/app/intermediates/flutter/debug/flutter_build.d`
  contained mixed current D: outputs and stale `E:\build\...` outputs.
  Flutter's `FlutterTaskHelper.getOutputFiles` reads this depfile into the
  task's declared outputs. Gradle attempted to create parents for the absent
  E: drive, reaching a root with no parent before the Flutter task action ran.
  `subst` showed no mappings and `E:\` was absent. No mapping was created,
  overwritten, or removed.
- Smallest correction: preserved that single generated depfile as
  `flutter_build.d.before-20261017` beside the original, then let Flutter
  regenerate it. Regenerated outputs contain no E: paths. No source,
  Gradle configuration, dependency, global-cache, or SDK changes were needed;
  no `flutter clean` was run.
- One verification build **succeeded** (exit 0, Gradle 1m 56s), directly from
  `D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend`:
  `flutter build apk --debug --no-pub --target lib/main.dart --dart-define=EFRPS_EMERGENCY_ALERT_PUSH=false --verbose`.
  APK: `frontend/build/app/outputs/flutter-apk/app-debug.apk`.
  The existing spaces / `#` in the project path did not prevent this build.
- Local verbose logs: `frontend/build/android-debug-diagnostic-20261017.log`
  and `frontend/build/android-debug-verification-20261017.log`.
- Default-off audit: merged debug manifest retains
  `firebase_messaging_auto_init_enabled=false`; MainActivity only creates the
  notification channel; normal main does not construct a push adapter/controller.
  No app was launched and no FCM send, Firebase write, or device UI test occurred.
  APK success does **not** establish FCM delivery or phone UI success.
- Android cmdline-tools remain absent, adb exists at
  `C:\Users\muham\AppData\Local\Android\Sdk\platform-tools\adb.exe`
  but is not on PATH, and license acceptance remains unverified. None blocked
  this build; no components were installed or licenses accepted. No user action
  is required for this repaired debug build.
- This recovery itself did not rerun tests. The foundation checkpoint later
  re-ran the focused Python (37) and Flutter push suites; full Flutter (502)
  and this APK result stay reused evidence. The depfile backup and APK are
  generated local artifacts and are not part of the foundation commit.

---

## Emulator vs real push (unchanged separation)

| Environment | Proves | Does not prove |
|---|---|---|
| In-memory + fake transport (Slice A) | Eligibility, claims, ownership, isolation | Firestore durability, FCM |
| Fake-backed Flutter client (Slice B1) | Gating, lifecycle, authorized nav | Real token / delivery |
| Demo Auth/Firestore emulators | Stage-1/2 alerts/inbox | Real Android FCM delivery |
| Future real-device env on `efrps-development-35b58` | Actual FCM accept/display | Production multi-host ops |

Do not weaken emulator destination guards or silently connect emulator demos to
live Firebase. Physical phones do not share the PC’s loopback.

In-memory storage tests are **simulated persistence/restart evidence only**.

---

## Verification (Slice A)

Focused suite covers: eligibility/conflicts; repeated sweep without duplicate
accepted sends; multi-device partial success + cap exclusion; expiry from alert
`createdAt`; no-registration terminal; claim contention / **same-owner lease** /
reentrant overlap / transport-exception recovery / stale outcomes; uncertain
then recovery; pending unlink / relink / inactive profile; token rotation
(exact `registration_invalid`) / old-gen result during rotation / A→B atomic
transfer (failed commit, competing stale write, ambiguous response retry);
tampered target/plan bindings; aggregate `failed` / `completed_partial` /
`completed`; missing locked target keeps open; attempt counts = transport calls;
malformed vs unregistered; push failure isolation from journals/alerts.

Clocks are injected (`FixedClock`); no real sleeps.

---

## Next slice — stop here

The foundation checkpoint ends before the trusted registration bridge.
Do not start that slice from this handoff.

1. **Trusted registration bridge** — callable/Admin endpoint implementing Slice A
   upsert / ownership / exact-generation deactivate; wire a configured
   `PushRegistrationBackend` (replace `Unavailable`).
2. **Security Rules** — registrations + ownership; deny client
   `pushDispatches/**` writes.
3. **Real-device FCM** — enable auto-init only after explicit caretaker enable +
   configured backend; physical Android on an authorized project; confirm
   accept/display. Not proven by the reused debug APK. Cmdline-tools remain
   absent and license acceptance is unverified.
4. Optional: construct `FirebasePushMessagingAdapter` + controller in Android
   entry when flag/env/backend are all ready (still default-off).

Still out of scope: iOS/web push, SMS/email, acknowledgment UX, Cloud Functions,
billing upgrades, hardware assembly, exactly-once device delivery claims,
permissive registration rules, live credentials, device launch, notification
sends, Firebase deployment, and live writes.
