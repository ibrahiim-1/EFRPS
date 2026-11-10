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

**Emulator registration bridge (this slice):** authenticated callers cannot
take a token from another owner or installation. Slice A's in-process trusted
writer can still transfer when `allow_ownership_transfer` stays at its default.
The bridge always sets that flag false and commits only if the observed
ownership version still matches. Auth identity is not proof of FCM token or
`installationId` possession. Deactivation does not release the token for
another account.

### What this slice does **not** claim

- No production registration endpoint and no production ID-token verification
- Auth emulator `accounts:lookup` success is not production signature verification
- A verified caretaker still does not prove possession of an arbitrary FCM token
- Clients cannot read or write `deviceRegistrations`, `pushTokenOwnership`, or
  `pushDispatches` (explicit Security Rules denial; the bridge returns a
  sanitized result)
- Flutter entry points stay unwired and push stays default-off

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
| `PushRegistrationBackend` (+ `Unavailable` / `Fake` / HTTP) | Slice A–compatible upsert + exact-generation deactivate. HTTP adapter is not the app default |
| `EmergencyAlertPushController` | Session-aware enable, registration, refresh, sign-out |
| `PushNotificationNavigator` | Strict payload parse + authorized incident open |
| `EmergencyAlertPushHost` | Foreground banner + tap/cold-start wiring |

Flutter **does not** write `deviceRegistrations`, `pushTokenOwnership`, or
`pushDispatches`. Default backend is `UnavailablePushRegistrationBackend`
(`isConfigured=false`): fail closed **before** enabling FCM auto-init,
requesting a token, or claiming registration success. Fake-backed tests exercise
the full lifecycle.

`main` / emulator entry points do **not** construct a live Firebase messaging
adapter, the HTTP registration backend, or a push controller. Optional inject
via `App` / `AppSessionScope`. Production paths stay on
`UnavailablePushRegistrationBackend`.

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

## Remaining after the Flutter bridge client

The HTTP registration client below can talk to the emulator bridge. It is not
wired into `main` or `main_emulator`. Do not treat it as real FCM or production
Auth verification.

1. **Entrypoint wiring** — construct `HttpPushRegistrationBackend` only when
   the flag, Android platform, `demo-efrps-accounts`, and the loopback bridge
   are all explicit. Keep the default backend unavailable.
2. **Real-device FCM** — physical Android on an authorized project; confirm
   accept/display. Not proven by the debug APK or by synthetic registration
   tokens.
3. Production ID-token signature verification is a different boundary from the
   Auth emulator lookup used by the bridge. `FirebaseAuthPushSession` was not
   executed against the FirebaseAuth SDK in this slice.

Still out of scope: iOS/web push, SMS/email, acknowledgment UX, Cloud Functions,
billing upgrades, hardware assembly, exactly-once device delivery claims,
permissive registration rules, live credentials, device launch, notification
sends, Firebase deployment, and live writes.

---

## Emulator registration bridge (implemented)

Standalone loopback Python HTTP service. It uses Slice A storage contracts
against an isolated Auth + Firestore emulator. It does not use Cloud Functions,
paid hosting, or cloud credentials.

| Item | Value |
|---|---|
| Upsert | `POST /v1/device-registrations:upsert` |
| Deactivate | `POST /v1/device-registrations:deactivate` |
| Default bind | `127.0.0.1:18260` (tests use an ephemeral loopback port) |
| Auth emulator | `127.0.0.1:9260` only |
| Firestore emulator | `127.0.0.1:8260` only |
| Project | `demo-efrps-accounts` only |
| App id | `com.example.efrps_mobile` |
| Service | `npm run serve:push-registration-bridge` from `backend/` |

Config: `backend/firebase.push-registration-bridge.json`. No saved emulator
import. The service launcher validates the project, Auth `9260`, Firestore
`8260`, and a loopback bind before it constructs an Auth or Firestore client
or opens the listener. Auth `9250`, other demo ports, and live destinations
are rejected at that boundary. In-memory tests keep a separate lookup double
and do not use this launcher.

Start the dedicated emulators separately, then the bridge. The serve command
does not start emulators and does not attach to another demo stack:

```text
cd backend
npx firebase emulators:start --config firebase.push-registration-bridge.json --only auth,firestore --project demo-efrps-accounts
npm run serve:push-registration-bridge
```

The listener defaults to `127.0.0.1:18260`. Override with
`EFRPS_PUSH_REGISTRATION_BRIDGE_HOST` and
`EFRPS_PUSH_REGISTRATION_BRIDGE_PORT` only for another loopback port.

### Authentication contract

`Authorization: Bearer <Auth emulator ID token>`.

The bridge calls Auth emulator `accounts:lookup` and uses the returned
`localId` as the caller. Lookup success is emulator account-resolution
evidence. The installed Auth emulator decodes unsigned tokens and can resolve
`user_id` without checking audience, issuer, expiry, or a signature. A
well-formed locally fabricated unsigned token for an existing account can
therefore still be accepted. That is an emulator limitation. This bridge does
not add custom signature checks and does not claim production authentication.

After lookup, the bridge also requires the token's `aud` to be
`demo-efrps-accounts`, `iss` to be
`https://securetoken.google.com/demo-efrps-accounts`, `exp` to be in the
future, no `firebase.tenant`, and `sub` to equal both `user_id` and the
lookup `localId`. Decoded claims alone never authorize a request. A lookup
failure is unauthenticated even when the claims would otherwise match.

Body `ownerUid`, `projectId`, and `androidAppId` must match that identity and
the server configuration. The server assigns `registrationDocId`,
`bindingGeneration`, `active`, and timestamps.

Upsert requires an active `users/{uid}` profile with `role=caretaker` and
`status=active`. Patient, inactive, and missing profiles are denied for
upsert. Deactivate does not repeat that profile check: the authenticated
owner can exact-generation deactivate after the profile becomes inactive,
changes role, or is removed. Authentication, uid/path binding, project/app
checks, and the generation precondition stay in force. An unauthenticated
caller cannot deactivate. Deactivate does not release `pushTokenOwnership`.

**Evidence label:** a passing lookup plus these consistency checks shows that
the Auth emulator resolved an account and that the unsigned token claims
agreed with this demo project and that account. It does not prove the
emulator issued the token, that any signature is valid, or that the caller
possesses the FCM registration token or `installationId`.

### Transfer limitation

Firebase Auth proves account identity only. This bridge rejects token ownership
transfers across owners and across installations, including after exact-generation
deactivation. The check is tied to the ownership document version on the atomic
commit, so a concurrent change fails closed instead of being overwritten. There
is no public test bypass. Slice A's privileged in-process transfer remains
available only to that trusted writer (`allow_ownership_transfer=True`).

Identical active retries keep the same binding generation. A newer generation is
not cleared by a stale deactivate. Another account's deactivate hits only that
account's registration path.

Responses omit `registrationToken` and request headers. Errors are codes such as
`unauthenticated`, `uid_mismatch`, `profile_ineligible`, `ownership_conflict`,
and `conflict`.

### Commands and results

From `backend/`:

| Command | Evidence | Result |
|---|---|---|
| `npm run test:push-registration-bridge` | In-memory request, profile, retry, generation, rejected transfer, atomic conflict, HTTP token non-echo. Also: deactivate after inactive, role change, and removed profile; foreign and stale denial; lookup-stub rejection of wrong audience, wrong issuer, expiry, tenant, and identity disagreement; claims-only denial; launcher rejects :9250 and other destinations before clients | **23 passed** |
| `npm run test:push-registration-bridge-emulator` | Real HTTP through the dedicated launcher on Auth :9260 and Firestore :8260. Includes the same registration contract plus lookup-200/bridge-401 for an existing account with wrong audience, wrong issuer, expired `exp`, and disagreeing `sub`/`user_id`, and exact-generation cleanup after inactive, role change, and profile removal | **1 passed** (one ordered contract test) |
| `npm run test:push-registration-rules` | Rules denial on isolated Firestore :8260, including owner profile read still allowed. Not rerun; rules were not changed | **2 passed** (reused) |
| `npm run test:caretaker-emergency-alert-push` | Slice A suite. Not rerun; shared registration code was not changed | **37 passed** (reused) |

Rules explicitly deny client read/write of `users/{uid}/deviceRegistrations/**`,
`pushTokenOwnership/**`, and `pushDispatches/**` for the authenticated owner,
a patient, and an unauthenticated client. Owner profile reads stay allowed.
That rules run was **2 passed** and was not repeated.

The incomplete forged token in the emulator contract is only a nonexistent
account. Its 401 does not prove general forgery rejection. The Auth emulator
logs `Cannot read properties of undefined (reading 'tenant')` for that token
because it has no `firebase` claim. The existing-account adversarial tokens
include `firebase`, and the test requires `accounts:lookup` to return that
account before the bridge returns 401.

Flutter push suites were later rerun for the HTTP client and its timeout
corrections. See that section. Full Flutter **502 passed** and the debug APK
are prior runs, not verification of the timeout-corrected tree. Rules and
Slice A were not rerun for the Flutter client slice.

---

## Flutter bridge client (implemented, not wired)

`HttpPushRegistrationBackend` calls the dedicated loopback bridge. It does not
write `deviceRegistrations`, `pushTokenOwnership`, or `pushDispatches`.
`main.dart` and `main_emulator.dart` still do not construct it, Firebase
Messaging, or a push controller.

The adapter accepts only project `demo-efrps-accounts`, app
`com.example.efrps_mobile`, and an `http` loopback base with an explicit port.
Auth, Firestore, and the other demo ports are rejected before a credential
read or an HTTP call. Redirects are refused as soon as the status is known
and their bodies are not drained. Request and response bodies are bounded.

One deadline covers queue wait, credential acquisition, and HTTP. Queued work
whose deadline has already passed does not run. A credential future that
completes after that deadline is released and cannot start HTTP or become
registration state. The HTTP client uses the same total deadline: it aborts
the request and closes the client, including when response bytes keep
arriving. Closing the client does not undo a mutation the bridge has already
accepted, and a timed-out mutation is not retried.

Upsert captures the initiating account's ID token and rechecks that uid before
sending. A successful response is kept with that credential so a later
exact-generation deactivate, including one that finishes after sign-out or
account switch, uses the original token. If that credential is missing or
expired, cleanup fails closed and does not substitute the next account's
token. The server registration can remain active. Sign-out still uses the
controller's bounded wait.

Mismatched or malformed success responses throw
`PushRegistrationFailure` and do not become a registered controller state.
`ownershipConflict` and `versionConflict` are surfaced as those codes. The
client does not delete or replace a token to get around the bridge's transfer
rejection.

### Evidence classes

| Class | What it proves | What it does not prove |
|---|---|---|
| Injected credential provider + scripted transport | UID checks, A-token cleanup after A→B, expired cleanup with no B-token fallback, sanitized 401/403/409, timeout, redirect refusal, malformed bindings. Pending credential and cleanup-bearer futures time out, release the queue, ignore a late token, and do not use another account's credential. Provider failures stay sanitized | FirebaseAuth SDK, network, or the Python bridge |
| Loopback `IoPushBridgeTransport` | A redirect with a stalled body returns without waiting. A body that trickles faster than an inactivity timeout still hits the total deadline. Deadline expiry closes the socket, and a request that has not been sent does not start later | That an already-accepted server write was undone |
| `SessionPushCredentialProvider` with a fake session | A retained token stays A's after the session changes; a uid change during `idToken` returns null | `FirebaseAuth.getIdToken` |
| `npm run test:push-registration-bridge-flutter` | The real Dart HTTP client, Auth-emulator REST `accounts:signUp` ID tokens, synthetic FCM tokens, and the Python bridge on Auth `:9260` / Firestore `:8260` / bridge `:18260` | FirebaseAuth SDK verification or a real FCM token |

### Commands and results

| Command | Result |
|---|---|
| `flutter analyze` on the push adapter, credential, transport, and the focused push/adapter/transport tests | **No issues found** (12 files) |
| Focused Flutter push/adapter/transport tests (`http_push_registration_backend_test`, `io_push_bridge_transport_test`, controller, payload, navigation, plus the integration file without defines) | **35 passed, 1 skipped** |
| `npm run test:push-registration-bridge-flutter` from `backend/` | **1 passed**. The skip above runs for real here |

The skipped test is the integration file when `EFRPS_PUSH_BRIDGE_INTEGRATION`
is unset, so a normal `flutter test` does not require the emulators. Python
bridge unit **23 passed**, Python emulator contract **1 passed**, rules
**2 passed**, and Slice A **37 passed** were not rerun; those inputs were not
changed by the timeout corrections.

Full Flutter **502 passed** and the debug APK are prior runs from an earlier
tree. They are not verification of this timeout-corrected tree. No entrypoint,
manifest, or messaging construction changed. A client timeout still cannot
recall a registration the bridge has already committed, and the adapter does
not retry that mutation.

---

## Physical Android registration demo (manual)

See **`backend/PUSH_REGISTRATION_ANDROID_DEMO.md`**. Debug entrypoint
`lib/main_push_registration_android_demo.dart` uses a named demo Firebase app,
`automaticHostMapping: false` for USB `adb reverse`, synthetic messaging (no
FCM), and `HttpPushRegistrationBackend` against Auth `:9260` / Firestore
`:8260` / bridge `:18260`. Auth diagnostics log that named app's project id.
Demo accounts use short local credentials; setup updates saved UIDs in place.

**USER-REPORTED** (physical phone, not an automated test): all seven checklist
steps passed — Caretaker A Ready, synthetic registration, exact-generation
deactivation, same-installation re-registration, patient denial, Caretaker B
`ownershipConflict`, and a bounded failure while the bridge is down with a
successful retry after recovery. This is synthetic-token registration evidence
only. Real FCM delivery remains unproven.

A separate debug entrypoint, `lib/main_fcm_token_probe.dart`, asks
`firebase_messaging` 16.7.0 for one token from `efrps-development-35b58`
after an explicit button press. See `backend/FCM_TOKEN_PROBE.md`. It calls
`getToken` without enabling auto-init, then attempts a bounded
`setAutoInitEnabled(false)`.

**USER-REPORTED** (physical phone, 2026-10-18, not an automated test): with
permission granted, Firebase Messaging returned a token and the UI showed
only a fingerprint; auto-init was reported disabled before the attempt and
the disable attempt succeeded; with notifications disabled the result was
denied and no fingerprint; with notifications enabled again a token was
available. The token may be cached. This does not prove a fresh network
registration, caretaker or backend registration, notification delivery, or
emergency dispatch.

The same debug entrypoint observes one Console single-device test message.
See `backend/FCM_DELIVERY_TEST.md`. It does not send from this app, register a
caretaker, or open a clinical record.

**USER-REPORTED** (physical phone, 2026-10-18, not an automated test): a
Console single-device test appeared in the Android shade while the app was
backgrounded; tapping it opened the app and recorded “Opened from test
notification”; with the app open, a PC Console test produced a new foreground
receipt with message details, and no notification-bar display was expected.
Cold-start delivery, force-stop delivery, caretaker registration, a Python
sender, and emergency dispatch were not verified. Console acceptance alone
is not phone delivery.

A separate Python HTTP v1 transport can send one development-project test
message. See `backend/FCM_HTTP_V1_SEND.md`. It is not connected to the push
worker or clinical pipeline. That command allows one OAuth POST to the pinned
Google token endpoint and one FCM POST, inside a 10s + 15s monotonic budget,
and does not start FCM after the deadline. Closing the local socket does not
cancel a request Google or FCM may already have accepted. FCM acceptance
alone is not phone delivery.

**USER-REPORTED** (physical phone, 2026-10-18, not an automated test and not
the credential-only diagnostic): the manual `--send-one` command returned
accepted; a new generic test notification appeared on the phone; tapping it
opened the delivery-test app and recorded the message. Caretaker
registration, worker integration, automatic emergency dispatch, cold-start
delivery, and force-stop delivery were not part of this check.

---

## Production Auth identity boundary (implemented, not wired)

`ProductionFirebaseIdTokenVerifier` in
`ai/runtime/records/production_auth_verifier.py` verifies an ID token for
`efrps-development-35b58` only. It is a separate object from the emulator
registration bridge. The bridge still accepts only `demo-efrps-accounts` at
Auth `127.0.0.1:9260` and Firestore `127.0.0.1:8260`. This verifier does not
register a device, write Firestore, or send a notification.

### Verification

Identity is returned only after
`firebase_admin.auth.verify_id_token(..., check_revoked=True)` on a named app
bound to `efrps-development-35b58`. The result is the account uid. Decoded
claims, an `accounts:lookup` body by itself, a token prefix, or a dot count
do not authenticate. Wrong audience, wrong issuer, an unsigned or invalid
token, and an expired token are `unauthenticated` or `expired`. After the
SDK returns, a non-empty `firebase.tenant` is `tenant_rejected`. The SDK's
revocation check then distinguishes `revoked`, `user_disabled`, and
`user_not_found`. Failure messages are those codes only.

If `FIREBASE_AUTH_EMULATOR_HOST` is set, construction and `verify` raise
`emulator_rejected` before `initialize_app` or `verify_id_token`. The
variable is not cleared, and the emulator bridge is not used as a fallback.
A credential whose project is not `efrps-development-35b58`, a file path, or
a credential whose scopes are only
`https://www.googleapis.com/auth/firebase.messaging` is rejected before the
SDK is initialized. `GOOGLE_APPLICATION_CREDENTIALS` is not read. The
existing FCM sender account is not given Auth permissions by this change.

### What a uid does not authorize

Authentication stays separate from the active-caretaker profile check. This
verifier does not read `users/{uid}` and does not decide registration or
cleanup. When a future production registration path uses it, upsert still
needs an active caretaker profile. Exact-generation cleanup after profile
removal, inactivity, or a role change can remain available to that
authenticated owner, as it does on the emulator bridge. A verified account
is not proof of possession of an arbitrary FCM registration token or
installation id.

### Network and credentials

`firebase-admin==6.6.0` is required (`ai/runtime/requirements-production-auth.txt`),
with `protobuf>=3.20.3,<5` so it can share an environment with
tensorflow-intel 2.15.1. Version 7.x was not used because it pulls protobuf 6
or newer. On Python 3.11.9
(`C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe`),
`pip check` reported no broken requirements with protobuf 4.25.8, grpcio
1.74.0, google-auth 2.43.0, and cryptography 50.0.2. The same interpreter
ran the three suites below.

Each SDK HTTP attempt uses a 10 second `httpTimeout`. Signature verification
fetches Google's securetoken x509 certificates. This module does not add
another retry around that fetch. `check_revoked=True` then asks Identity
Toolkit for the user, and the Admin SDK still applies its own connect/read
retry and up to four retries on HTTP 500 and 503. A revoked or disabled
user cannot be detected without that lookup. The lookup is not itself
authentication: the signature check has already succeeded.

The credential passed to the verifier must be able to read Auth users. The
FCM sender credential, which is limited to creating messages, is the wrong
credential and must not be granted `identitytoolkit` or Firebase Auth Admin
as part of wiring this later.

### Next registration boundary

Do not point the emulator bridge at this verifier. The confirmation handlers
below call it in-process. There is still no listening production endpoint.

## Registration confirmation foundation (handlers only)

`RegistrationConfirmationService` in
`ai/runtime/records/production_registration_confirmation.py` is the
real-project confirmation handler for `efrps-development-35b58`. It is
composed with `ProductionFirebaseIdTokenVerifier` through
`compose_production_registration_confirmation`. Tests inject a fake verifier.
`ownerUid` in the body is only a match check. It never selects the account.

This slice does not listen on a port, construct a production Firestore
client, read a real key, send FCM, or change the emulator bridge. The bridge
still accepts only `demo-efrps-accounts` at Auth `127.0.0.1:9260`, Firestore
`127.0.0.1:8260`, and bridge port `18260`.

A verified account is not proof of possession of an arbitrary FCM token or
installation id. An FCM-accepted send is not confirmation. The challenge
proves that this enrollment received this secret. It is not hardware
attestation.

### Flutter enrollment client

`ProofOfReceiptEnrollmentController` and `ProofOfReceiptEnrollmentBackend`
in `frontend/lib/core/push/` are an in-process client. `enroll` is explicit.
It arms a pending enrollment only for a verified active caretaker while
emergency-alert push is runtime-eligible, and it stores that pending record
before `begin`. The record is bound to the authenticated uid, project,
Android app id, installation id, token fingerprint, and a new enrollment
request id. It lives in memory for this process only. App-process death
drops it. Raw device tokens, challenge proofs, and ID tokens are not written
to the public state or logs.

The client accepts a challenge only when the parsed message matches that
pending enrollment and the current authenticated context. Unsolicited,
malformed, wrong-account, wrong-installation, wrong-request, and
stale-session messages are ignored. A challenge does not create a pending
enrollment and does not open a clinical screen. A challenge may arrive
before `begin` returns or after `begin` times out. A local begin timeout and
`challenge_uncertain` keep the pending enrollment so a later matching proof
can confirm. `challenge_undelivered` does not. `deliveryAccepted` and a begin
response, including a begin view whose status is `confirmed`, do not
establish client registration. Only a successful `confirm` response does.
Notification permission, a token, or an arbitrary FCM message is not
registration.

Preparation is tracked before the installation-id or credential lookup.
Sign-out, a later sign-in of the same uid, replacement, and dispose
invalidate that preparation even while it is still waiting. Installation
lookup and credential lookup share one deadline. A credential that arrives
after the deadline or after invalidation is released and does not start
`begin`. A throwing lookup is reported as an unavailable credential or
installation and is not propagated with the exception text.

Duplicate challenge callbacks share one confirmation. Expiry is not applied
to a confirmation that has already started, so a duplicate message after
expiry does not release the credential that confirmation still needs.
Sign-out, account switch, replacement, and dispose invalidate pending work.
A late confirm cannot attach a binding to a newer session. If that
confirmation's binding matches the attempt, cleanup uses the initiating
account's credential and that response's generation. A mismatched
confirmation is not used to deactivate another binding. A failed or
timed-out cleanup is an obligation for that binding only. A later success,
including a new enrollment, does not clear an earlier unresolved obligation.
Local cancellation is not a rollback of a server mutation. A missing
cleanup credential is not replaced with the next account's token. A
confirmed binding keeps that initiating credential in memory so a later
sign-out, switch, replacement, or dispose can request the same
exact-generation deactivation. The credential is not written to disk.

A timeout or transport error from `confirm` is not a definite rejection.
The public status view has no `bindingGeneration`. `pending` can still
become `confirmed`, so a pending read after a lost confirm does not prove
the registration is absent and does not drop the retained proof or
initiating credential. `delivery_uncertain` can also still become
`confirmed`. `expired`, `exhausted`, and `delivery_rejected` are terminal
and cannot later become `confirmed`. A `confirmed` status, an open status,
or a status call that does not match or fails, stays unresolved: the
request id, proof, bindings, and initiating credential are kept in memory.
They are not written to public state or logs. The client losing the
response does not mean the server stopped processing that confirm.
`retryUnresolvedConfirmation` replays that same proof and request id.
It does not call `begin`, mint a request id, or run an automatic loop. Only
one confirm for that operation runs at a time.

A confirmed challenge stays replayable after `expiresAt` while that binding
is still the active registration. Replay then returns the original
generation. If the stored challenge is `expired`, `delivery_rejected`, or
otherwise not confirmed, or the binding was deactivated or replaced, the
handler does not return a generation. An expired or rejected retry is not
treated as proof that the earlier call never activated a registration, and
the obligation stays unresolved. A matching replay restores the local
registration only when the original caretaker session is still current. A
sign-out, account switch, or later sign-in of the same uid cleans up with
the initiating credential instead. A definite `EnrollmentBackendException`
on the first confirm, including `invalid_proof`, is a received answer and
does not leave that obligation.

There is no production network adapter and no new HTTP route. The emulator
registration demo still uses `PushRegistrationBackend`. Push stays
default-off. This client is not wired into an entrypoint.
`proposed_default` is still not selected automatically; the controller
requires an explicit pending lifetime. `kProposedEnrollmentPendingLifetime`
is only a named constant.

### Begin, confirm, deactivate

Begin requires a verified uid and an active caretaker profile. The pending
record is bound to that uid, `efrps-development-35b58`,
`com.example.efrps_mobile`, the installation id, the token fingerprint, and
the client enrollment request id. The secret is `secrets.token_urlsafe`
output. Only its SHA-256 digest is stored. Begin and status responses do
not contain the secret, and this module does not log it. The secret is
passed only to the injected `ChallengeDelivery`, aimed at the submitted
token. `FakeChallengeDelivery` remains the in-memory stand-in used by the
confirmation suites. It does not call FCM. `FcmEnrollmentChallengeDelivery`
is a separate adapter over the existing HTTP v1 sender. It is not selected
by `compose_production_registration_confirmation` and it is not wired into
an app entrypoint.

The data payload uses the existing Flutter wire type. ``type`` is
``efrps_enrollment_challenge``. There is no explicit version field. The
other string fields are ``projectId``, ``androidAppId``, ``ownerUid``,
``installationId``, ``enrollmentRequestId``, ``tokenFingerprint``, and
``proof``. The FCM message has no ``notification`` title or body, so
receiving it is not an emergency notification and does not authorize
navigation. FCM HTTP v1 requires data values to be strings. ``android.ttl``
is the official Duration form, a whole number of seconds ending in ``s``.
Official AndroidConfig rounds that duration down and otherwise defaults an
omitted TTL to four weeks, so the adapter always sends an explicit TTL. The
value is the original challenge ``expires_at``, floored to seconds and
capped at the sender's 3600-second bound. TTL is calculated before
credential acquisition and recalculated from the time still left after
credentials return, immediately before the FCM POST. Less than one second
remaining does not start the POST. The check does not extend the stored
expiry. It is not a guarantee that the message is delivered before expiry.
Once the POST may have started, a later local expiry stays uncertain and is
not treated as an FCM rejection. The proof is not written to the challenge
document, begin or status responses, logs, or ``repr`` output. Only the
digest is stored.

FCM acceptance sets `deliveryAccepted` and leaves the challenge `pending`.
It does not activate a registration. A matching confirm is still required.
`DeliveryRejected` covers a definite non-acceptance: wrong project or
endpoint before credentials or network, an already-expired challenge,
credential failure before the FCM POST, and FCM results classified as
malformed, unregistered, rate limited, or transient before acceptance.
`DeliveryUncertain` covers a lost response, an internal 5xx, or any result
where FCM may already have accepted the request, including a message name
that echoes the proof. There is one send attempt and no automatic resend or
new challenge. The same proof can still confirm after an uncertain delivery.

Delivery has three outcomes. `DeliveryRejected` means the transport
definitely did not accept the challenge, the record becomes
`delivery_rejected`, and the pending slot is released. Any other delivery
exception, including one raised after the fake has already seen the secret,
is `delivery_uncertain`. That state is not labeled undelivered. A matching
proof can still activate the registration, including when confirmation
arrives before `deliver` returns. Transport acceptance alone never activates
a registration. A delayed delivery note or expiry uses the version from the
observation that justified it and cannot overwrite `confirmed`, `exhausted`,
`expired`, or `delivery_rejected`.

The per-owner cap is a `pushEnrollmentAdmission` document updated in the
same commit as challenge creation. Expiry and other terminal transitions
remove that request id in the same commit. Removing an id that is already
absent does not free a second slot. Confirmation re-checks the uid and the
active caretaker profile, then checks the bindings, expiry, and proof. The
profile version, the challenge version, the admission version, and the
registration ownership versions are one `storage.commit`.
`allow_ownership_transfer` stays false. A foreign owner or another
installation is `ownership_conflict`. Identifiers are not rotated and
ownership is not released to get past that.

Each challenge stores its own `maxAttempts`. Later confirmation uses that
persisted limit. A malformed counter or limit is rejected and is not reset
to zero. Rebuilding the service with a looser policy does not raise the
limit of a challenge that already exists.

A second confirmation of the same consumed challenge, while that generation
is still the active binding, returns the same generation and does not write
again. After deactivation or replacement, the same proof returns
`challenge_consumed` and does not restore the old binding. Exact-generation
deactivation still works for the authenticated owner after the profile is
removed or the role changes, and a newer generation is left alone.

### Policy and storage

The handler takes an explicit `EnrollmentChallengePolicy`. There is no
implicit default.

| Policy | Lifetime | Failed proofs | Pending requests per owner |
|---|---|---|---|
| `test` | 30 seconds | 2 | 2 |
| `proposed_default` | 300 seconds | 5 | 3 |

`proposed_default` is a proposed enrollment default. It is not an approved
or deployed production policy, and the handler does not select it unless
the caller passes it in. The test policy is a harness bound. A definite
rejection or an expired challenge does not activate a registration.
Uncertain delivery does not activate by itself; a matching proof still can.

Challenge documents live at `pushEnrollmentChallenges/{id}` and the slot
ledger at `pushEnrollmentAdmission/{id}`, separate from clinical journals
and dispatch plans. `backend/firestore.rules` denies client read and write
of those paths and their descendants. Those rules were not deployed.
Registration and ownership writes still use the existing versioned storage
operations.

### Checks

| Command | Evidence | Result |
|---|---|---|
| `python -m ai.verification.verify_production_registration_confirmation` | `mocked_identity_and_delivery`. Fake verifier and fake delivery. In-memory versioned storage. Covers concurrent admission, one-time expiry release, stale expiry, confirmation during delivery, uncertain transport, and persisted attempt limits | **15 passed** |
| `npm run test:push-enrollment-confirmation-emulator` | `emulator_durability`. Identity and delivery still mocked. Isolated Firestore emulator at `127.0.0.1:8270`, project `demo-efrps-accounts`. One confirm commit; stale challenge and admission versions rejected. Not the manual `8260` stack | **emulator_durability_ok** |
| `npm run test:push-enrollment-confirmation-rules` | Rules denial on `127.0.0.1:8270` for challenge and admission documents and a descendant of each. Owner profile read still allowed. Rules were not deployed | **2 passed** |
| `python -m ai.verification.verify_push_registration_bridge` | Reused. Ran when registration staging was split; those inputs are unchanged | **23 passed** |
| `python -m ai.verification.verify_caretaker_emergency_alert_push` | Reused. Ran for the same staging split; those inputs are unchanged | **37 passed** |
| `flutter analyze` on the enrollment client, fingerprint helper, and enrollment test | Static analysis of the new client files | **No issues** |
| `flutter test test/proof_of_receipt_enrollment_test.dart test/emergency_alert_push_controller_test.dart` | Client fakes only. Enrollment controller plus the existing push controller. Not an emulator, Auth, or FCM run. Includes preparation, expiry-during-confirm, scoped-cleanup, lost-confirm, explicit same-proof recovery, and a pending status that does not prove non-activation | **62 passed** (51 enrollment, 11 existing push) |

The first run of the new confirmation regressions stopped with an import
error: `PROPOSED_ENROLLMENT_CHALLENGE_POLICY` was not defined yet, and the
tests also named the admission-ledger path and `apply_observed_transition`
before those APIs existed. That run did not execute the race or delivery
assertions, so it is not evidence of a reproduced behavioral failure. The
15 passing tests above are the behavioral result after those symbols existed.

The Flutter client above is an in-process foundation with a fake backend.
Affected-file analyze of the enrollment client, fingerprint helper, and
enrollment test was clean. The focused Flutter tests passed 62 (51
enrollment, 11 existing push). The 13 lifecycle regressions compiled against
the controller before those corrections: 11 failed as behavior and 2
already passed. Those two passes were a later cleanup failure that stayed
visible, and a definite proof rejection that did not leave an unresolved
binding. The two pending-status regressions also failed behaviorally
before this fix: a pending read after transport loss set `lastError` to
`confirmation_not_activated`, and a later ambiguous retry found no retained
recovery material. Both pass now. Pending after an ambiguous confirmation
preserves the original proof, request, bindings, and initiating credential.
Explicit retry reuses that proof and request id and recovers the same
generation without another `begin`. Confirmed duplicate replay follows the
existing Python handler: after `expiresAt` it returns the original
generation only while that binding is still active. That evidence uses
client fakes, not live Auth, emulator durability, or FCM.

A lost confirmation stays unresolved when no binding generation is known.
Status cannot supply that generation. An explicit confirm retry with the
same proof is supported by the backend while the challenge remains
`confirmed` and that binding is still active, including after `expiresAt`.
This client exposes that retry and does not run it automatically. An
expired, rejected, deactivated, or replaced retry does not return a
generation and does not clear the obligation. Credential expiry, a rejected
recovery that does not include a generation, and an operation that never
settles can still leave an unresolved obligation. Pending state,
credentials, and unresolved obligations stay in memory and are lost on
process death. The HTTP adapter below is not wired into an entrypoint.
Push stays default-off.

There is still no listening endpoint, production Firestore client, real
challenge delivery, or live production verification. `FakeChallengeDelivery`
does not call FCM. `proposed_default` is passed in explicitly and is not an
approved or deployed policy. The emulator bridge project and ports were not
changed. The bridge and push suites above were not rerun for this checkpoint.

### HTTP enrollment contract

`HttpProofOfReceiptEnrollmentBackend` maps the four handler actions over
loopback HTTP. It is not registered on the emulator registration bridge and
it is not called from an app entrypoint.

| Action | Path | Body |
|---|---|---|
| begin | `POST /v1/proof-of-receipt-enrollments:begin` | `ownerUid`, `projectId`, `androidAppId`, `installationId`, `registrationToken`, `enrollmentRequestId` |
| status | `POST /v1/proof-of-receipt-enrollments:status` | `ownerUid`, `projectId`, `androidAppId`, `enrollmentRequestId` |
| confirm | `POST /v1/proof-of-receipt-enrollments:confirm` | begin fields plus `proof` |
| deactivate | `POST /v1/proof-of-receipt-enrollments:deactivate` | `ownerUid`, `projectId`, `androidAppId`, `installationId`, `bindingGeneration` |

`ownerUid` is a copy of the initiating credential uid. The handler still
takes identity only from the bearer token and rejects a mismatch. Status
omits `installationId`; the adapter checks that field on the response.
Project id is `efrps-development-35b58` and the Android app id is
`com.example.efrps_mobile`. One monotonic deadline starts before
`bearerToken()` and is shared with HTTP. A late credential does not start a
request, and the transport receives only the remaining budget. Credential
and synchronous transport failures stay sanitized codes. The adapter does
not release the borrowed credential. A recognized handler pair, such as
403 `invalid_proof` or 409 `ownership_conflict`, becomes
`EnrollmentBackendException`. An unknown, malformed, or inconsistent error
body, including a lowercase 4xx code the handler does not return and
500 `invalid_argument`, stays `EnrollmentTransportException`. Response error
text is not copied into the exception. A timeout does not claim the server
mutation was cancelled. The destination is loopback HTTP with an explicit
port. Timeout and response-size configuration must be positive, and the
response bound cannot exceed 8192 bytes.
Manual-stack ports, Firestore `8270`, the registration bridge `18260`, and
the confirmation emulator hub and logging ports are refused.

The test process is `python -m ai.verification.serve_enrollment_http_harness`
on `127.0.0.1:18270`. It binds loopback only and exits if that port is
occupied. Identity is `HarnessIdentityVerifier` (`mock:<uid>`). It does not
use `ProductionFirebaseIdTokenVerifier`. Delivery is `FakeChallengeDelivery`.
Storage is `EmulatorFirestoreStorage` for `demo-efrps-accounts` at
`127.0.0.1:8270`. The captured challenge is returned only from
`GET /harness/delivered-challenges`. `POST /harness/faults` and
`GET /harness/calls` are also harness-only. Begin and status stay the public
challenge view.

### HTTP contract checks

| Command | Evidence | Result |
|---|---|---|
| `flutter analyze` on the HTTP adapter, enrollment backend, adapter test, contract test, enrollment client test, and existing push controller test | Static analysis of the files touched for this contract | **No issues** |
| `flutter test` of the adapter test, `proof_of_receipt_enrollment_test.dart`, `emergency_alert_push_controller_test.dart`, and the contract file without its define | Adapter mapping uses a scripted transport, including one shared deadline and explicit handler pairs. Enrollment and push tests stay client fakes. The contract file skips unless `EFRPS_ENROLLMENT_HTTP_CONTRACT` is set; that skip is not a pass | **78 passed, 1 skipped** |
| `npm run test:enrollment-http-contract` | Mocked identity, fake challenge delivery, real Dart/Python HTTP, Firestore emulator persistence at `127.0.0.1:8270`. Covers begin, status, confirm, duplicate generation, malformed and mismatched responses, sanitized handler errors, wrong proof, ownership conflict, exact-generation cleanup, stale-generation protection, and a dropped confirm response recovered by the same proof | **1 passed** |

Affected-file analyze was clean. The focused Flutter tests passed 78, and the contract file skipped once without `EFRPS_ENROLLMENT_HTTP_CONTRACT`. The explicit enrollment HTTP contract run passed 1. Before the deadline and mapping corrections, seven new adapter regressions failed: a hung credential never timed out, a credential that arrived after the deadline could still be followed by HTTP, a delayed credential handed the full budget to the transport, raw credential and synchronous transport exceptions escaped, an unknown lowercase 4xx code became a definite rejection, and a known code on the wrong status did too.

Those checks are separate evidence. The adapter unit tests use a scripted transport and do not open a socket. The contract run uses mocked identity (`HarnessIdentityVerifier`), fake challenge delivery, real Dart/Python HTTP on `127.0.0.1:18270`, and Firestore emulator persistence at `127.0.0.1:8270`. It does not verify production Auth, real challenge delivery, a production Firestore client, or an app entrypoint.

Python confirmation suites were not rerun for the HTTP checkpoint. The registration bridge and its ports were not changed. Recovery material remains memory-only. Status still cannot supply a binding generation. The FCM delivery work below passes the stored challenge expiry into the delivery request and reruns the confirmation suite for that interface change.

### FCM challenge-delivery checks

| Command | Evidence | Result |
|---|---|---|
| `python -m ai.verification.verify_fcm_enrollment_challenge_delivery` | `scripted_fcm_transport`. Fake access token and scripted HTTP responses. No Google request. Covers the Flutter field names, remaining TTL, expiry before credentials, expiry during credential acquisition, TTL rebuilt from the seconds still left, sub-second remainder with no POST, expiry after the POST starts staying uncertain, acceptance without confirmation, proof required to activate, definite rejection, one attempt, project rejection before credentials, and proof/token redaction | **12 passed** |
| `flutter test test/enrollment_challenge_fcm_payload_test.dart` | Shared fixture parsed by `parseEnrollmentChallengeMessage`. The rendered message omits the synthetic fixture proof. Passed before the expiry-timing correction and was not rerun for that transport-only change | **1 passed** |
| `python -m ai.verification.verify_fcm_http_v1` | Rerun because `send` now shares `send_prepared`, including the later pre-POST hook. The single-device notification body, title, and 60s TTL stay in place | **21 passed** |
| `python -m ai.verification.verify_production_registration_confirmation` | Passed 15 after begin began supplying `expires_at`. Identity and delivery are still mocked. Not rerun for the later transport-only expiry correction | **15 passed** |

Before the expiry-timing correction, three regressions failed behaviorally: a credential fetch that crossed expiry still posted, a fetch that consumed part of the lifetime left the old TTL on the POST, and less than one second remaining after credentials still posted. TTL is now recalculated after credential acquisition and before the FCM POST. That pre-send check is not a guarantee of delivery before expiry. FCM acceptance sets `deliveryAccepted` and leaves the challenge unconfirmed. These checks use scripted HTTP and fake credentials. They are not real challenge delivery, production Auth, a production Firestore client, or an app-entrypoint run.

### Checks

| Command | Evidence | Result |
|---|---|---|
| `python -m pip check` | Same Python 3.11.9 interpreter | **No broken requirements** |
| `python -m ai.verification.verify_sensor_replay` | 21 tests use a fake interpreter (`mocked_interpreter_wiring`). One test runs the on-disk SisFall TFLite model on the preserved walking recording and produces 7 SisFall inferences (`real_model_recorded_sensor_replay`) | **22 passed** |
| `python -m ai.verification.verify_production_auth_verifier` | Emulator environment and wrong project/FCM-only scope rejected before SDK init. Mocked SDK results for uid propagation and sanitized errors. Real `verify_id_token` signature checks use a locally generated key and a controlled certificate response. Revocation checks use an injected user record | **15 passed** |
| `python -m ai.verification.verify_fcm_http_v1` | Existing sender suite, rerun in this interpreter after the Auth dependency pin | **21 passed** |

The Auth cryptographic tests do not call Google and do not load a real
private key. The injected user record is not a live Identity Toolkit
response. These checks are not production registration, FCM token
possession, or emergency dispatch. The emulator bridge suite was not rerun;
that bridge was not changed.

## Physical Android enrollment demo

Debug entrypoint `frontend/lib/main_enrollment_fcm_demo.dart`. It uses the
development Firebase Messaging app and an injected caretaker (`careDemoA`,
bearer `mock:careDemoA`). It does not sign in to production Auth. Enrollment
starts only from Start enrollment. Foreground `FirebaseMessaging.onMessage`
data is passed to the existing challenge parser and controller. Unsolicited
and mismatched messages are not confirmed. There is no local notification,
background handler, emergency navigation, or automatic retry. Auto-init is
forced off before the token read.

The opt-in computer process is
`python -m ai.verification.serve_enrollment_real_delivery`. It requires
`--real-delivery` and an absolute credential path outside this repo, and it
does not open that file until that command is run. Delivery is
`FcmEnrollmentChallengeDelivery`. Identity is the demo `mock:` verifier.
Storage is the Firestore emulator at `127.0.0.1:8270`. HTTP is loopback
`18271` only. The fake harness remains on `18270` with its `/harness/` paths.
The phone reaches `18271` through `adb reverse tcp:18271 tcp:18271`. The
proof is not available from HTTP.

The launcher's 300-second `proposed_default` policy is not an approved
production policy. Restarting the app or the launcher does not delete or
recreate emulator registrations. Inspection prints status, generation, and
active state only. The manual checklist is
`backend/ENROLLMENT_FCM_ANDROID_DEMO.md`.

During initial automated preparation, no APK was installed, real credential
read, OAuth requested, FCM sent, or production Firestore written. Shared confirmation, FCM
sender, and HTTP adapter behavior were not changed, so those suites were
not rerun for this demo.

### Local-checkout review, 2026-10-24

The checkout HEAD was verified as `5777107`. The demo and unrelated local
changes were preserved. Review reproduced four new Flutter failures:
exceptions from auto-init, permission, and token acquisition escaped the
button handler, and a stalled token kept the button busy. The demo now
sanitizes these failures and bounds each token setup step to 30 seconds.
A late token after that timeout cannot start enrollment. Two new Python
regressions reproduced acceptance of a credential path beside `EFRPS/`
inside the Git checkout, and a credential read before wrong-host refusal.
The launcher now excludes the entire checkout and checks the emulator host
before opening the credential file.

Automated, mocked evidence after these fixes: the changed launcher suite
passed **13 tests**, and the focused Flutter demo file passed **14 tests**.
Launcher storage is in memory and delivery is injected; its port test uses
an ephemeral local socket. Flutter tokens, messages, identity, and backend
are scripted. No credentials, OAuth, or FCM requests are involved. Analyze
of the changed demo controller and test file reported **No issues**.

Build-only evidence: the debug APK was rebuilt because the demo controller
changed, then copied to
`frontend/build/app/outputs/flutter-apk/app-enrollment-fcm-demo-debug.apk`.
The previous APK was preserved as
`app-debug-before-enrollment-review-20261024.apk`. No APK was installed or
launched. The runbook now supplies CMD commands, foreground-only test
instructions, a dedicated optional emulator checkpoint, and a stop rather
than uninstall/clear-data instruction for installation conflicts.

There was **no new live emulator test or inspection** in this review, and
no emulator was started, stopped, reset, or exported. Earlier emulator
contract evidence above remains separate. The starting 11 Python / 10
Flutter passes and earlier APK build were user-reported handoff evidence;
they were not treated as a physical-phone result. Real challenge receipt,
FCM service-account access, and emulator confirmation from a phone were
left for the user's manual follow-up. Firebase plan and billing were not changed.

### User-performed manual follow-up, 2026-10-24

Evidence source: this chat's user reports and an attached CMD inspection
screenshot, separate from the automated and mocked checks above. The user
reported successful installation of the reviewed enrollment-demo APK.
The inspection screenshot for request `enroll_1792850338013_1` showed
`status=confirmed`, `deliveryAccepted=True`, `registration_count=1`, and
`bindingGeneration=1 active=True ownerUid=careDemoA`.

After instructions to sign out the test identity and inspect the same
request again, the user reported that the expected results occurred:
the phone showed Not registered and generation 1 became `active=False`.
This cleanup result is user-reported; no second inspection screenshot was
provided. The basic enrollment/confirmation and sign-out cleanup flow is
therefore recorded as passed in the user-performed demo.

The user also reported passing the subsequent force-stop/reopen check,
performed after sign-out without pressing Start enrollment: the phone
remained Not registered with no local request/generation, and inspection
of the original registration still showed generation 1 `active=False`.
This is user-reported restart-after-cleanup evidence, without a screenshot.
It does not test losing phone state while a binding is still active.

This remains the development FCM / injected test identity / Firestore
emulator setup. It is not a production Auth or production Firestore result.
Background delivery, mismatched-message rejection on the physical phone,
recovery after restart with an active binding, and uncertainty cases were not reported as manually
tested. The agent did not read the credential, request OAuth, send FCM,
install the APK, query the live emulator, or rerun tests for this note.

### Milestone checkpoint

Checkpoint scope: dedicated physical-Android enrollment entrypoint, test
identity/session, foreground challenge routing, loopback real-delivery
launcher, sanitized emulator inspector, focused regressions, and manual
runbook/evidence. Automated evidence remains 13 launcher tests, 14 mocked
Flutter tests, clean changed-file analysis, and the dedicated debug build;
none is repeated just to commit the checkpoint. User-performed enrollment,
sign-out cleanup, and restart-after-cleanup checks are recorded separately
above. The fake harness, normal app entrypoints, production Auth verifier,
and production Firestore composition remain outside this milestone.

The next integration boundary is an authenticated caretaker enrollment
path: the demo's injected identity is not suitable for the normal app.
Keep real Auth verification, profile/storage selection, proof-of-receipt,
and exact-generation cleanup explicit before connecting that path. The
FCM sender credential must not be reused or granted Auth-user-read access.

## Authenticated caretaker enrollment frontend — 2026-10-27

An optional `AuthenticatedEnrollmentController` now connects the existing
account session and account-bound credential provider to the proof-of-receipt
controller, explicit permission/token setup, and foreground challenge data.
Its Firebase factory requires the Auth instance used by login and the exact
development project. There is no injected caretaker or global Auth fallback.
The backend and pending lifetime must be supplied explicitly.

`EfrpsApp` / `AppSessionScope` can borrow this controller. The caretaker
dashboard renders a confirmation panel when it is injected from the same
account-session instance, and otherwise retains its prior behavior. Default
entrypoints do not construct or inject it. Token preparation checks active
caretaker readiness and credential uid before each asynchronous step; session
changes invalidate old operations. Cleanup and late confirmations still use
the existing initiating-credential/exact-generation behavior. Uncertain
confirmation or cleanup cannot display success or start a new enrollment.

Automated, mocked evidence: `authenticated_enrollment_test.dart` (31 new
checks), `authenticated_caretaker_profile_test.dart` (10), and
`push_notification_navigation_test.dart` (4) passed together: **45 passed**.
The new tests cover the existing login form through the app scope, default-off
and identity/profile guards, each token-step account-switch race, same-uid
re-login, stale completion versus a newer busy operation, disposal ownership,
matching/duplicate challenges, exact-generation cleanup, late confirmation,
and retained uncertainty. These are synthetic Auth/FCM/backend dependencies;
they do not verify a real Firebase login token or real FCM delivery.

Affected-file analyze reported **No issues** across the controller, panel,
app, session scope, dashboard, and test file. After the 45-test pass, only
test-style braces changed to resolve lints; analysis was repeated and the
behavioral test evidence was reused.

The runbook for this staged integration is
`backend/AUTHENTICATED_ENROLLMENT_INTEGRATION.md`. No credentials, OAuth, FCM,
live emulator operations, production writes, deployment, or APK build/install
were performed in this milestone. Earlier physical-demo evidence remains
separate. The next milestone is the isolated real-token backend composition
and explicit emulator profile/storage boundary, before selecting a controlled
debug entrypoint. This checkpoint does not establish production registration.

## Isolated authenticated enrollment backend — 2026-10-27

`ai/verification/serve_authenticated_enrollment.py` prepares a fixed loopback
listener on `18272`. It requires explicit real-Auth and real-delivery flags,
distinct external Auth/FCM credential paths and principals, a selected real uid,
and `--policy proposed_default`. The existing production verifier is composed
with the existing FCM challenge adapter; `mock:` tokens are rejected, other
verified uids cannot use this listener, and there is no identity/ADC fallback.
The startup-ready line explicitly leaves Auth access unverified until a request.

Storage is the separate `demo-efrps-accounts` emulator at `127.0.0.1:8280`,
configured in `backend/firebase.authenticated-enrollment.json` with hub/logging
`4473`/`4573`. The new tools refuse `8270`. This separation avoids colliding
with ownership retained by the earlier mock-identity phone demo, even after
its sign-out. No ownership-transfer rule was weakened or old data reset.

Role eligibility is an operator-provisioned local fixture, not production
Firestore role authorization. `setup_authenticated_enrollment_profile.py`
requires an explicit create-missing flag and never overwrites/promotes an
existing profile. The launcher requires an existing eligible profile before
reading credentials and never seeds one. Begin/confirm recheck it using the
existing transaction/precondition behavior. `inspect_authenticated_enrollment.py`
is read-only and outputs only sanitized state/generation/matching booleans.

Automated evidence: **40 distinct offline tests passed** in
`verify_authenticated_enrollment_launcher` across the initial 37-test run and
three added targeted regressions. These cover strict opt-in/path/principal
separation, environment and occupied-port refusals before credentials, no profile
promotion, real-class composition, mocked SDK revocation arguments, uid/claim
guards, proof-before-activation, exact-generation cleanup, retained ownership,
HTTP routing/framing/redaction via an in-memory socket, safe inspection, and
startup failure/resource cleanup. Real credentials were not read, and the tests
did not call Google, bind/listen on demo ports, or start/query a live emulator.
Prior unchanged suites were reused rather than rerun for this checkpoint.

The runbook is `backend/AUTHENTICATED_ENROLLMENT_BACKEND.md`. This backend was
not started live and no new APK was built/installed. The next milestone is a
controlled debug entrypoint using the existing real login and the prepared
frontend integration, pinned to `18272`, followed by a named APK/manual checklist.
Live verification will require a separate authorized Auth-user-read credential;
the FCM sender credential must not be reused or granted Auth permissions.

## Controlled real-login Android entrypoint — 2026-10-27

`frontend/lib/main_authenticated_enrollment_demo.dart` now prepares the controlled
real-Auth/real-FCM frontend composition with `18272` HTTP and the separate `8280`
registration store. It reuses the existing real login form, explicit Auth-bound
credentials, read-only live account profile observations and confirmation panel.
Only an existing active caretaker can start. Backend role authorization remains
an operator-created emulator fixture, independently checked after real token
verification; this is not production Firestore registration/role authorization.

The dedicated shell hides and denies signup, password reset and profile writes,
and exposes no normal dashboard actions. It shows identity/source and sanitized
request/generation diagnostics, exact-generation sign-out cleanup and retained
uncertainty on login. Auth-stream failure preserves a sign-out recovery action.
The Android debug configuration pins the Firebase app and exact HTTP destination,
rejects emulator Auth/profile configuration, requires an explicit proposed policy
and fixed single-phone installation label, and does not auto-enroll on login.
No background/tap handlers or emergency dispatch are selected. Normal app and
earlier demo entrypoints remain unchanged.

Automated/mocked evidence: **75 distinct Flutter tests passed across runs**
(initial 74: 31 new Android composition, 31 authenticated enrollment, 12 existing
authenticated flow; then one added Auth-stream/sign-out regression after its
reproduced failure/fix). The improved narrow-screen/1.5-text-scale test also
passed individually. Dependencies are synthetic, including HTTP transport,
Auth/profile, credentials and FCM; the real login form and HTTP adapter are
exercised without live services. Affected-file analyze: **No issues found**.
Prior unchanged Python/backend and earlier physical-demo suites were reused.

The current manual runbook is `backend/AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md`.
It supplies the dedicated APK build/install path, preserved-state emulator
startup, distinct-key backend selection, foreground confirmation inspection,
sign-out cleanup and restart-after-cleanup checks. Build evidence is recorded
there separately. No phone installation/launch, real login, credential read,
OAuth, FCM send, live emulator operation, production write, billing/IAM change
or push was performed for this milestone. Screenshot-supported/user-reported
real-login evidence remains pending; earlier `careDemoA` evidence is separate.

Next: user-performed real-login test with a separate existing authorized Auth
credential. Stop if it is unavailable. Background receipt, token rotation,
durable installation identity, active-binding process-death recovery and
production registration remain outside this milestone. Do not reset ownership
state or change installation labels to work around a conflict.

### Auth credential prerequisite inspection — 2026-10-27

User-provided screenshots show only the FCM JSON in the named secrets folder;
the development project's Service Accounts page shows an enabled FCM sender
with a key and two disabled accounts (older sender and Firebase Admin SDK) with
no keys. This is screenshot evidence, not an agent IAM query or credential read.
A separate bounded filename-only search in common user folders found no matching
additional JSON; it was not an exhaustive disk search. Existing permissions
were not inspected and real Auth access remains unverified.

The Android runbook records a concrete proposal for a distinct
`efrps-auth-verifier` principal with `roles/firebaseauth.viewer` and one externally
stored JSON. This predefined role allows project-level Auth reads including
`firebaseauth.users.get`; it is not limited to the listener's selected UID.
Creating the principal, granting its role and creating its key require explicit
user authorization before the user-performed setup. No existing account is to
be enabled or altered and the FCM sender is not to gain Auth permissions.
No IAM/billing operation, credential read, OAuth, FCM send or live emulator/phone
test was performed. This documentation-only checkpoint reuses prior automated
and build evidence; the next boundary is approval of that limited manual setup,
then user-performed real-login enrollment/inspection/cleanup.

### User-authorized Auth verifier account creation — 2026-10-27

The user explicitly authorized the limited manual setup: one new Auth verifier
principal, only Firebase Authentication Viewer, and one JSON key. No repeat
approval is needed for those steps. Browser/phone operation remains manual;
agent credential reads, OAuth/FCM operations, billing changes and alterations
to existing accounts are not authorized by this setup permission.

The latest user screenshot shows `efrps-auth-verifier` enabled with the intended
description and **No keys**. This supports account creation. A preceding wizard
screenshot shows the permissions step completed but does not expose its selected
role. The exact project IAM grant/effective Auth access is therefore unverified;
the account name/description does not establish permissions. No JSON key has
been shown as created or stored, and no live Auth/enrollment test has occurred.

The Android runbook records the next authorized manual key-creation steps and
the later read-only project-role check before backend startup. This docs-only
checkpoint reuses prior tests/build evidence. No application code, running
service, saved emulator data, existing account, or billing setting was changed
by the agent. JSON creation/download/storage and IAM-role evidence remain the
next boundary, followed by user-performed real-login confirmation and cleanup.

### User-provided JSON download evidence — 2026-10-27

The user supplied an Explorer screenshot of a downloaded project-prefixed JSON
following the authorized Auth key-creation instructions. A filename-only check
found it in Downloads, confirmed the secrets directory exists, and found the
planned Auth-reader destination absent. No contents/hash were read or file
moved, renamed, copied or uploaded by the agent. This evidence does not validate
the JSON's identity or IAM grants. Next is the user's guarded move/rename to the
external Auth-reader path, filename-only confirmation, and read-only project
IAM role inspection before enrollment. These remain pending; there is no new
real Auth, OAuth, FCM, emulator or phone-test evidence. This docs-only checkpoint
reuses unchanged tests/build results and preserves unrelated local changes.

### External Auth-reader filename confirmed — 2026-10-27

The latest user CMD screenshot lists both expected Auth-reader and FCM JSON
filenames in `.efrps-secrets`. This confirms displayed external-file presence,
not contents, identity, key validity, permissions or successful Auth/FCM access.
The agent did not read or move either credential. Next is the user's read-only
project IAM inspection for the exact Auth verifier principal and its Viewer
role before backend/enrollment. No new live test occurred; unchanged tests/build
evidence is reused for this documentation-only storage checkpoint.

### Auth verifier configured role screenshot — 2026-10-27

The user supplied a filtered project IAM screenshot showing the current Auth
verifier principal with **Firebase Authentication Viewer**. This supports the
configured role, not successful Auth access, JSON identity or key validity.
A second crossed-out, UID-suffixed same-email entry is consistent with a deleted
service-account binding per Google documentation; no cleanup or IAM mutation
was performed or requested. Its numeric service-account ID is not the caretaker
Firebase Auth UID. Credential contents were not read by the agent.

Next is manual verification of the phone's exact real-login demo banner, then
existing caretaker sign-in and the app's Signed-in UID. Installation/real login
for the new named APK remains unreported. Prior tests/build evidence is reused;
there is no new live verifier, FCM, emulator or phone-test result at this docs-only
checkpoint. The earlier mock-identity phone evidence remains separate.

### Wireless installation guide prepared — 2026-10-27

User-reported state: the earlier FCM demo is still installed, the new real-login
APK is not installed, and USB is currently unavailable. The Android runbook now
includes Android 11+ Wireless debugging pairing, separate pairing/connection
endpoints, explicit wireless target selection and the shared loopback reverse/
data-preserving install commands. Android 10 and older need initial USB setup
for the normal ADB Wi-Fi method; phone OS/support is not established here.

Preparation evidence only: official Android docs and local platform-tools
36.0.0 `adb version`/`adb help` syntax inspection. The agent did not pair,
connect, list devices, change mappings, install, read credentials or operate
the phone. The guide avoids shared ADB resets, mapping replacement and a LAN
fallback for the token-bearing app URL. Prior APK/tests are reused without a
rebuild or unchanged suite reruns. Next is the user's manual wireless pairing,
then connection, named-APK installation and banner/real-login verification.

### User-reported wireless ADB connection — 2026-10-27

The user reported successful Wireless debugging, then pasted device-list output
for the expected phone serial `R5CRC06R39Y`, model `SM_G998U1`, using an mDNS
TLS-connect identifier with **device** status. This is user-reported output;
the agent did not query or operate the device. The named APK is still present
locally. Next is user-performed `install -r` against that exact wireless target,
then the dedicated real-login banner check. Installation, reverse mapping,
real-login/verifier access and new-composition FCM confirmation remain unreported.
This docs-only checkpoint reuses prior tests/build evidence without reruns.

### User-reported wireless APK installation — 2026-10-27

The user reported successful APK installation following the exact wireless
target/named real-login APK commands. No output or phone-screen screenshot was
provided. This establishes a user-reported install result, not an agent install,
verified running banner, data retention, real Auth or FCM result. Next is the
manual new-banner check, followed by existing caretaker login and Signed-in UID.
No code/test/build or live agent device/service operation occurred. This docs-only
checkpoint remains local; no GitHub push was performed or authorized.

### User-reported real-login banner and push authorization — 2026-10-27

The user reported the expected real-login/real-FCM banner after installing the
new APK wirelessly. This is user-reported evidence without a screenshot; real
login/profile readiness, backend Auth access, reverse mapping and FCM receipt
remain unverified. Next is existing caretaker sign-in and Signed-in UID, then
the isolated emulator/backend preparation before pressing enrollment.

The user explicitly authorized pushing every checkpoint commit going forward,
including the local backlog. `AGENTS.md` and the Cursor rule persist ordinary
push after each milestone, outgoing-content inspection and remote verification;
force pushes and unrelated external operations are not authorized. A live fetch
confirmed GitHub main at `5777107` and a fast-forward local extension of 13
commits. Outgoing history preflight inspected 38 changed paths and 62 unique blob
versions with no deleted/excluded generated or credential paths, binary blobs
or scanned secret patterns found. This bounded scan does not prove absence of
all possible secrets. The checkpoint's push result is verified/reported after
commit. No credential contents, phone operations, OAuth/FCM, live emulator,
production/billing/IAM changes or test/APK reruns were performed for this change.

### Real login account recovery prerequisite — 2026-10-28

The user provided a live-project Auth Users screenshot showing four accounts
and reported forgetting their passwords. Caretaker/patient roles are not shown
there. Accessible older-chat text yielded emulator-only login details, with no
matching real-account passwords found; the original older chat was not fully
exposed by the retrieval tool. This is not an exhaustive credential recovery.
No real passwords, account emails, hashes, reset links or tokens are added here.

Next: manually inspect live `users/<uid>` profile email/role/status to identify
the existing active caretaker, then establish mailbox access for recovery.
No account creation/reset, reset email, role promotion, credential-file read,
OAuth, FCM, live emulator or phone login was performed by the agent. Those
mutations are not authorized by commit/push or Viewer-key setup permission.
Prior tests/build results are reused for this docs-only prerequisite checkpoint.
The preceding banner/rule checkpoint `867587f` and local backlog were pushed
successfully and its GitHub main head verified before this follow-up.

### Fresh caretaker UID reported; live-profile setup prepared — 2026-10-28

The user chose a fresh caretaker and provided its new Auth email/UID after
manual account creation. This is user-reported evidence without a screenshot
or successful login; identifying details/password are not stored in these docs.
Old accounts remain unchanged pending a separate dependency-aware cleanup.

Source inspection confirms that the live `users/<new-uid>` profile needs the
six exact account fields (including timestamp-typed metadata) and that normal
caretaker creation also produces `caretakerDirectory/<same-new-uid>`. The manual
runbook now specifies both new documents, exact field types and matching name/
UID-derived directory fields; existing documents must be inspected, not
overwritten. These two console writes are not atomic and remain user-performed.
Do not test the new account until both are prepared. Emulator 8280 fixture and
backend verification remain separate later steps.

No application code changed or tests/APK were rerun. The agent did not read
credentials, query/write live Firestore, mutate Auth/IAM, send reset email/FCM,
or operate the phone. Live profile/directory creation and login are pending;
next is the user's profile-document step followed by directory setup.

### Live caretaker profile screenshot — 2026-10-28

The user corrected a trailing space in the new profile role and supplied a
Firestore console screenshot showing all six account fields, exact `caretaker`
and `active` values, and timestamp-rendered metadata. A slightly later update
time is valid after manual field edits; no equality fix is needed. Identifying
values/passwords are omitted from this checkpoint. This is screenshot evidence
of a live profile, not an agent query, successful login, account-session freshness
check, emulator fixture or Auth/FCM result.

The root directory collection is visible; the matching new-UID entry remains
unverified. Next is its user-performed seven-field creation/inspection, then
phone login. No code, tests/APK, credentials, agent Firebase/phone operations,
existing account/link data, services or emulator state changed for this docs-only
milestone. Prior automated/build evidence is reused separately.

### Matching caretaker directory screenshot — 2026-10-28

The user's default-database screenshot now shows the matching root directory
document with all seven expected fields. UID/name matching, lowercase name key,
six-character disambiguator, active status and timestamp-rendered metadata align
with the source builder and the preceding profile screenshot. Identifying data
and passwords are omitted. This supports the two saved live documents, not
client search/link behavior, phone sign-in, server profile freshness, emulator
fixture readiness, backend token verification or FCM registration.

Next is user-performed real login on the controlled APK, then a screenshot of
the expected UID and Not registered state with enrollment available. Enrollment
must wait for the local fixture/listener/reverse setup. No code/test/build,
credentials, agent Firebase/phone operations, live emulator state, old accounts
or linked records changed in this docs-only milestone. Prior evidence is reused.

### User-reported real caretaker login readiness — 2026-10-28

The user reported the expected selected UID, Not registered state and enrollment
button after real sign-in/profile checking. This is user-reported phone evidence
without a screenshot, not backend verifier/credential access, token acquisition,
FCM confirmation, registration persistence or sign-out cleanup evidence.

Read-only host port inventory found no listeners on the dedicated 8280/4473/
4573/18272 ports; path-only inspection found no dedicated emulator state folder
or metadata. No live emulator query, startup/reset, credential read or phone
operation was performed by the agent. Next is the user's saved-state-aware
Firestore startup on 8280, then the explicit missing local caretaker fixture,
separate-key backend and HTTP reverse mapping before enrollment. Existing
services, data and old accounts are preserved; tests/build remain reused.

### User-reported 8280 emulator startup — 2026-10-28

The user reported the expected ready output for the dedicated 8280 Firestore
emulator. This is user-reported startup without a screenshot or agent query;
saved export/restore durability is not tested. Keep that terminal running.
Next is the explicit create-missing local caretaker fixture for the selected
real Auth UID in a second CMD. Its source-defined outcomes are created_missing
or left_existing; it never promotes an ineligible profile or changes live Auth/
Firestore. Backend, HTTP reverse mapping, enrollment and cleanup remain pending.
This docs-only checkpoint reuses unchanged tests/build evidence and does not
start/query/reset an emulator, read credentials or operate the phone as agent.

### User-provided 8280 caretaker fixture result — 2026-10-28

The pasted setup result reports created_missing for the selected UID in the
8280 Firestore emulator, explicitly labeled operator_emulator_fixture and
not_production_role_verification. This is user-provided output, not an agent
query or production role/durability verification. Identifying UID is omitted.
Next is the same-terminal, explicit separate-key real-Auth/real-FCM backend
startup using the proposed demo policy. Its ready line must leave Auth access
unverified until a request. Credential contents remain unread by the agent;
HTTP mapping, real confirmation, persistence inspection and cleanup are pending.
No code/tests/build or live agent operation changed for this docs-only milestone.

### User-provided authenticated backend startup — 2026-10-28

The pasted startup output selects the production token verifier, local operator
role fixture, FCM adapter, HTTP 18272, Firestore 8280 and the proposed 300-second
demo policy. It reports ready with Auth access explicitly **not yet verified**.
This is user-provided startup output; it does not prove token verification,
Google permissions, FCM acceptance/receipt or active registration. The user's
process loaded the selected external credentials; the agent did not read them.

Next is a manual current-wireless-target and reverse-mapping check, adding only
missing HTTP 18272 without rebind before explicit enrollment. No device/HTTP
probe, credential read, live agent operation or tests/build rerun occurred in
this docs-only milestone. Confirmation, sanitized inspection and cleanup remain
unverified; existing services/mappings/data are preserved.

### User-provided wireless reconnection — 2026-10-28

After a pasted offline mDNS device result, the user reconnected to the phone's
current connection endpoint. The next pasted list shows the IP and mDNS entries
both in device state for the expected model. This is user-provided output, not
an agent query or proof of backend HTTP connectivity. Use the current IP target
explicitly to avoid ambiguous multiple-device commands. Inspect reverse mappings
and add only absent 18272 with no-rebind; preserve correct/existing mappings and
both backend terminals. No reset/reinstall, code/test/build or live agent
operation was performed. Mapping, real enrollment and cleanup remain pending.

### User-provided 18272 HTTP mapping — 2026-10-28

The user pasted `host-29 tcp:18272 tcp:18272` from the selected target's reverse
list. This is user-provided mapping evidence, not an agent device/HTTP probe or
successful Auth/FCM result. Next is one explicit foreground enrollment attempt,
which invokes real token verification and FCM challenge delivery with emulator
registration/operator-fixture authorization. Watch confirmed app state and keep
the session for read-only registration inspection before sign-out cleanup.
Preserve waiting/uncertain state instead of repeating or restarting.

No attempt/result has yet been reported and no live agent operation or tests/
APK rerun occurred. Confirmation, sanitized inspection, exact-generation cleanup
and restart-after-cleanup remain unverified for this composition; prior evidence
is reused separately.

### User-provided authenticated foreground confirmation — 2026-11-05

This updates the historical pending boundary above. During manual resumption,
the local fixture output was `left_existing` on emulator 8280; the user reported
backend readiness and the phone browser's fixed `not_found` response. After
explicit foreground enrollment, the user reported Registered, no last error,
and generation 1 active. Their pasted sanitized inspector output reports a
confirmed challenge with deliveryAccepted=True and exactly one registration,
bindingGeneration=1, active=True, matchesChallengeInstallation=True.

Evidence is user-provided app text and live-emulator command output, not an
agent query or screenshot. It supports foreground proof-of-receipt completion
under the real-Auth/FCM demo composition, with local registration and an
operator-provisioned emulator role fixture. It does not establish production
role authorization/registration, background delivery, or cleanup. Personal
account/request identifiers and all credentials/tokens/proofs remain omitted.
The earlier uncertain attempt's root cause is unresolved; no code fix or
diagnostic implementation was made. The user clarified that their initial
resumption error quotation came from old chat rather than the current screen.

Docs only: existing automated/mocked tests, analysis and APK evidence reused;
no rebuild or suites repeated, no agent credential/OAuth/FCM/device operations,
and existing services/data preserved. Next is user-performed sign-out and
read-only verification that this same generation becomes inactive, followed
by force-stop/reopen only after confirmed cleanup. Those checks and durable
emulator export remain pending. See the Android demo's latest checkpoint.

### User-provided same-generation sign-out cleanup — 2026-11-05

After the sign-out instruction, the user's pasted read-only inspector output
retains a confirmed/deliveryAccepted=True challenge and exactly one matching
registration, generation 1, now active=False. The earlier inspection showed
that same generation active=True. This supports same-generation emulator
deactivation while retaining history. The phone's post-sign-out screen was
not separately reported or shown; this is user-provided command evidence,
not an agent query or screenshot. Account/request identifiers remain omitted.

Next: manually force-stop/reopen without clearing data or enrolling, report
the screen and inspect the same generation again for active=False. Restart
behavior and saved-state export are still unverified. No code/tests/build,
agent credential/OAuth/FCM/device operations, or service/data resets changed
for this docs-only checkpoint; prior automated/mocked evidence is reused.

### User-reported reopen after verified cleanup — 2026-11-05

The user confirmed Not registered after the instructed manual force-stop and
reopen. Their next pasted read-only inspector output retains the confirmed
challenge with deliveryAccepted=True and exactly one matching registration,
generation 1, active=False. This closes the controlled demo's manual
reopen-after-cleanup boundary. The phone result is user-reported, not a
screenshot; emulator inspection is user-provided command output, not an agent
query. It remains separate from existing automated/mocked tests and APK evidence.

Foreground confirmation, active binding inspection, same-generation cleanup
and post-cleanup reopen have now been exercised manually. Active-binding
process-death recovery, background receipt, token rotation, durable emulator
export/restore and production role authorization/registration remain unverified.
No code/configuration, suite rerun, build, agent credential/OAuth/FCM/device
operation or service/data reset was performed. Identifiers/secrets are omitted.
The user requested commit/push of this documentation checkpoint and explicitly
asked not to start the next task; work stops after checkpoint verification.

### Explicit emergency worker / FCM composition — 2026-11-05

After the user resumed development, added `fcm_emergency_alert_transport.py`:
`FcmEmergencyAlertTransport` implements the existing worker transport contract,
and `dispatch_fcm_emergency_alerts` explicitly runs a journal-discovered sweep
with the same policy/claim owner/clock. FCM development project/endpoint are
pinned. No entrypoint automatically selects it and no credential loading or
live send occurs on import/construction.

The adapter validates generic content, plan/policy/expiry, current claim,
profiles/exact relationship, matching emergency alert and locked registration/
ownership before OAuth and again afterward. TTL is rebuilt from the original
deadline, and changed/expired authorization prevents the FCM POST. The shared
HTTP sender now recomputes its remaining HTTP budget after the final callback;
two new regressions reproduced the old exhausted/stale-budget behavior first.
Worker uncertainty, generation-specific invalidation and clinical independence
remain unchanged; remote sends cannot be canceled by a later local revocation.

Automated/mocked: 57 distinct tests passed across focused runs (22 new bridge,
23 affected HTTP including two deadline regressions, 12 affected enrollment
delivery). Synthetic temporary journals/in-memory registration fixtures and
scripted OAuth/HTTP only, including local bounded-HTTP test servers. The journal
test's environment permission issue and a corrected skipped-alert fixture are
documented in `backend/CARETAKER_EMERGENCY_FCM_BRIDGE.md`. No Flutter rerun or
APK rebuild, live emulator query/reset, real credentials/OAuth/FCM, phone action,
production write, deployment, billing or IAM change occurred.

Next: controlled Android emergency delivery/authorized incident navigation and
compatible fresh processor-produced local alert fixtures, then a separately
opted-in user manual test. Earlier enrollment challenge success is not emergency
delivery evidence. Seven-day software deadline includes Hospital/Admin and actual
family delivery; free-only email is the planned family channel, not implemented
here. Preserve existing services/data and the inactive post-cleanup registration.

### Controlled authenticated emergency Android composition — 2026-11-05

Added `main_authenticated_emergency_demo.dart`, reusing the old enrollment shell
only through explicit emergency mode. New loopback backend 18273 extends the
same selected real-token enrollment service with one read-only incident route;
old 18272 retains its four original routes. Both use the existing local 8280
store; roles and relationships remain operator fixtures, not production grants.
The new incident route checks verified owner, canonical dispatch identity, active
profiles/exact relationship, matching alert and validated fall before returning
a whitelisted projection. No proof-fetch, arbitrary route, write or send HTTP API.

Android intake uses the existing Firebase adapter for foreground, opened and
initial messages. It never owns registration/permission/token lifecycle. Generic
foreground Open and background/cold tap IDs lead to fresh authorization and an
in-page incident view. Views hide on session/profile/lifecycle failure and are
rechecked with five-second foreground polling, not instantaneous relationship
revocation. Equal naive clinical times with different fractional precision are
compared semantically while retaining original strings.

An explicit operator tool prepares unique local synthetic-fall/link fixtures
through the actual fall-response processor and durable journal. Only --send-one
may load the selected external FCM key after local preflight and run the bridge,
with a labelled 300-second/one-target/one-attempt demo policy. Existing planned
runs and expired/mismatched inputs refuse; no automatic retry or token reset.
This fixture is not recorded-sensor/model evidence or a real patient's response.

Automated/mocked: 50 distinct Flutter checks passed across focused runs (18 new,
32 affected enrollment), affected analysis clean; 63 Python checks passed (15
read/HTTP, eight processor/phone-fixture, 40 affected enrollment-launcher).
Corrections and evidence boundaries are in the new Android runbook. Build-only:
dedicated debug APK built and offline aapt inspected; older named APKs preserved.
No install/live send/agent credential/Auth/emulator/device operation occurred.
Real foreground/background receipt and authorized tap results remain pending.

Next is gated user-performed startup of 18273, new APK install, proof enrollment
and inspection, then fresh fixture/one explicit send/phone correlation and exact
cleanup. Do not infer emergency delivery from the earlier enrollment-only manual
passes. Active-registration process-death recovery is still separate work.
See `backend/AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md` for exact CMD instructions.

### Emergency target enrollment manually confirmed — 2026-11-05

The user's pasted post-import inspector output retained the prior matching
generation 1 inactive. They reported new APK installation/banner and backend
readiness. A later phone screenshot shows the emergency target banner,
Registered, generation 2, Active true and successful device enrollment. Their
next pasted read-only inspector output shows confirmed/deliveryAccepted=True
challenge, one registration, generation 2 active=True and matching installation.
This is screenshot-supported app evidence and user-provided live-emulator output,
not an agent query. Personal UID/request/image data are omitted from Git.

This closes only the new target's enrollment gate. Emergency fixture preparation,
dispatch, phone receipt, authorized incident Open, background delivery and exact
generation 2 cleanup are still pending. Next is one user-run --prepare command,
review its output, then one explicitly opted-in send and matching phone result.
Keep the app/session/services running. Prior automated/mocked tests, analysis
and APK evidence are reused; no code/build/test rerun, agent credential/OAuth/
FCM/emulator/device operation, reset, deployment, billing or IAM change occurred.

### Matching manual incident and owner-only cleanup recovery — 2026-11-05

The user prepared the local synthetic processor fixture and pasted
worker_attempts=1, fcm_accepted=1, errors=0 from their explicit send. A phone
screenshot shows the matching incident ID and help-requested details. This
supports authorized incident display after the manual emergency send; the
precise receipt mode and action order are not independently established.
The screenshot also shows Not registered and the cleanup-uncertain warning.
The user's next inspector output retained the matching confirmed challenge and
generation 2 active=True. No cleanup success or original failure cause is claimed.

Prepared explicit recovery in the controlled Android target only: verified
owner/installation binding metadata lookup, then the existing exact-generation
deactivate with a fresh same-owner credential. No startup lookup, reenrollment,
automatic retry, ownership release, or clinical authorization from this read.
Receipt reconciliation affects only known matching bindings/obligations; it
preserves unknown confirmations and fences older late failures. The original
enrollment-only listener/target behavior is preserved.

Automated/mocked: 117 distinct Flutter checks and 21 Python checks passed across
focused runs; affected analysis clean. New named recovery debug APK built and
inspected offline; original named emergency APK preserved.

Manual recovery: the user pasted backend readiness on 18273 and reported
installing the recovery APK, finding generation 2 active, and deactivating it.
Their subsequent live-emulator inspector output for the same request showed
the confirmed challenge with deliveryAccepted=True and one registration with
bindingGeneration=2, active=False and matchesChallengeInstallation=True. This
verifies deactivation of the exact binding via explicit recovery. The phone
actions are user-reported; the emulator output was supplied by the user.
Existing automated and build evidence is reused for this documentation checkpoint.

The original failure cause, independent background receipt/open and ordinary
sign-out/reopen are still unverified. Next, enroll a fresh binding and inspect
it before preparing a distinct fixture for one background notification test.
See the recovery section of `backend/AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md`.

### Account-owned Patient monitoring integration — 2026-11-10

The presentation Patient entry now uses a separate named Firebase Auth session,
preserving default Caretaker login/enrollment on one phone. A new bearer Patient
API on 18275 verifies current local role, exact caretaker link and run binding.
Operator preparation borrows an existing Patient UID/local relationship instead
of creating an `emu_emergency_...` identity. The real processor's one incident
feeds the existing push, email and hospital paths; fixed per-patient incident
mappings support the caretaker hospital-status projection. No new provider or
automatic retry policy was introduced. Roles/links remain emulator fixtures,
not production relationship verification; the old privileged operator backend
remains a separate trust boundary. Hardware remains paused.

Seven new Patient Python fake checks, 22 affected Python compatibility checks
and 14 mocked Flutter checks passed in focused runs; analysis is clean and an
updated debug APK built. Fake delivery/processor evidence is not phone receipt,
real named-session persistence or live Firebase/link evidence. No new agent
key/OAuth/provider/emulator/phone operation occurred. See
`backend/AUTHENTICATED_PATIENT_MONITORING_DEMO.md` for exact setup, test evidence,
current limits and the next manual boundary.
