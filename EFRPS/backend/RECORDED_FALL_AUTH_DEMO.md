# Authenticated recorded-fall replay demo (local only)

A real Firebase **Auth emulator** Patient signs in to the existing Flutter app
and reads records produced by the existing recorded-fall replay publisher.

This is **not** a second records stack, not live monitoring, not temporal
detection accuracy, and not clinical or hardware validation. Live UCI and
paired activity stay withheld.

## Isolated stack

Preferred ports, used only when free. Existing manual-test stacks
(8080/9099 and 8200/9200/5200) are left running.

| Service | Host:port |
|---|---|
| Firestore | `127.0.0.1:8210` |
| Auth | `127.0.0.1:9210` |
| Flutter web preview | `http://127.0.0.1:5210` |
| Demo project | `demo-efrps-accounts` |

Fall-response Stage 1 (commands + trusted processor) uses a separate
Firestore :8220 stack — see `ai/runtime/FALL_RESPONSE.md`. Do not reuse
8210/9210 for that processor E2E.

## Persistent startup (three Windows CMD windows)

Do **not** use `emulators:exec` for this demo; that stops the emulators.
Use three separate CMD windows and leave the emulator and Flutter windows
running.

**Window 1 — emulators** (Firestore `8210`, Auth `9210`):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run emulators:recorded-fall-auth
```

Wait until both emulators report ready.

**Window 2 — setup** (does not start or stop emulators):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8210
set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9210
npm run setup:recorded-fall-auth
```

Setup creates or reuses the Auth Patient, writes a matching active profile,
publishes the metadata-selected SisFall training fall under that UID, and
checks authenticated reads. Replay state is
`ai/evaluation/SensorReplay/auth_fall_demo/` (local, gitignored).
Reruns reuse the account and evidence-bound allocation. Incompatible
identity/state fails without overwrite or automatic reset.

**Window 3 — Flutter** (web `5210`). The repo path contains `#`; use the
established subst workaround, reusing `E:` only when it already maps to this
frontend:

```bat
subst E: "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
cd /d E:\
flutter run -d web-server -t lib/main_emulator.dart --web-hostname 127.0.0.1 --web-port 5210 --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8210 --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9210
```

Preview URL: `http://127.0.0.1:5210`

Focused automated checks (no model rerun) can be run from a fourth window
against the same hosts:

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8210
set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9210
npm run test:recorded-fall-auth
```

## Auth UIDs and incompatible local state

Restarting Auth **without persisted emulator data** mints **new** UIDs.
Saved allocation/evidence under `auth_fall_demo` then no longer matches the
current Auth account. Setup refuses that mismatch. It does **not** overwrite
state, edit saved patient IDs, or reset the emulators.

If setup reports an incompatible saved patient UID versus the current Auth
UID, archive the local demo directory **explicitly and non-destructively**,
then rerun setup once:

1. Confirm both the source and a unique timestamped destination stay inside
   `EFRPS/ai/evaluation/SensorReplay`.
2. Rename `auth_fall_demo` to `auth_fall_demo_backup_<timestamp>` beside it.
   Do not delete the original tree, overwrite an existing backup, or change
   files inside it.
3. Rerun Window 2 setup once so fresh state binds to the current Auth UID.

This archival step is operator-driven. It is not automatic recovery.

## Local credentials

Printed again in `ai/evaluation/SensorReplay/auth_fall_demo/demo_manifest.json`.

| Account | Email | Password |
|---|---|---|
| Patient (this demo) | `fall.replay@efrps.local` | `LocalTest-FallReplay-2026!` |
| Other Patient (access denial only) | `other.replay@efrps.local` | `LocalTest-OtherReplay-2026!` |

These are Auth-emulator accounts. A Firestore `users` document alone is not a
login.

## Manual checklist

1. **Sign in** as `fall.replay@efrps.local` on `http://127.0.0.1:5210`. Confirm
   the local-test banner and that development-preview links stay hidden.
2. Open **Emergency incident log** (or the dashboard incident entry). Open the
   one published event. Expect **Possible fall awaiting response** /
   `POSSIBLE_FALL`, event id `PFE_0001`, started at the assigned replay clock
   `2026-03-02 10:00:00.995`, **Not resolved**. No patient response or
   notification delivery is recorded.
3. Open **Risk assessment**. Expect **LOW** / score **0**. That is the existing
   engine result for an unresolved event with unavailable activity/mobility —
   not an emergency outcome and not live monitoring. Dashboard risk should
   match this screen.
4. Activity history may show one finalized window over the **14.995 s**
   assigned span with **no activity segments** (live UCI withheld).
5. **Sign out**. The other Patient account must not see these records.

Do not treat a positive event as temporal onset detection: the recorded run
had every SisFall window positive, and alignment with the actual fall onset
was not evaluated.

## Honest recorded outputs

- Training recording `SE06/F01/R01` (`sisfall_F01_SE06_R01_complete`)
- Assigned naive 5 ms clock starting `2026-03-02T10:00:00`
- Runtime event: `POSSIBLE_FALL`
- Risk snapshot: `LOW` / `final_score=0` with unavailable mobility/activity
- No invented responses, notifications, or activity labels

## Evidence classes (keep separate)

| Class | What it covers |
|---|---|
| **Automated assertions** | `python -m ai.verification.verify_recorded_fall_auth_demo` / `npm run test:recorded-fall-auth` — Auth binding, incompatible-state refusal, and authenticated reads of publisher-written documents. Latest: **7/7**. Reuses unchanged recorded-fall model/publisher evidence; does not rerun those suites. |
| **User-reported manual passes (2026-10-12)** | Patient sign-in and expected `POSSIBLE_FALL` incident details; dashboard and Risk assessment matched, with unavailable activity/mobility; short activity window had no invented segments; sign-out/account switching showed no replay records to the other Patient; local-test banner present; development-preview links hidden. Not a substitute for the automated checks. |

## What this does / does not prove

| Proves | Does not prove |
|---|---|
| Auth-emulator Patient can read publisher-written training-fall records in the existing Flutter screens | Production ingestion or live Firebase |
| Other Patient cannot read those documents; client clinical writes stay denied | Temporal detection accuracy or live monitoring |
| Setup fails closed on incompatible local state | Automatic UID repair or emulator reset |
