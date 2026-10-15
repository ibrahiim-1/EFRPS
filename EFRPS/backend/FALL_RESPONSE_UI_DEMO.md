# Authenticated fall-response UI demo (Stage 2, local only)

Patient signs in to the Flutter emulator app, sees armed pending falls, and
submits **I'm OK** / **Call for help**. A persistent local worker processes
commands/timeouts and publishes client-readable projections.

This is **not** live Firebase, not recorded-sensor replay evidence, not
notification delivery, and not hospital acknowledgement.

## Isolated stack

Preferred ports only when free. Existing stacks (8080/9099, 8200/9200/5200,
8210/9210/5210, Stage-1 :8220) are left running.

| Service | Host:port |
|---|---|
| Firestore | `127.0.0.1:8230` |
| Auth | `127.0.0.1:9230` |
| Flutter web | `http://localhost:5230` (canonical; not `127.0.0.1`) |
| Demo project | `demo-efrps-accounts` |

Local state: `ai/evaluation/FallResponse/ui_demo/` (gitignored evaluation tree).

Archived prior demos (if any) sit beside it as `ui_demo_archived_<UTC stamp>/`.
Do not reuse archived journals with new Auth UIDs.

## Persistence (Auth + Firestore emulator export)

| Mechanism | When |
|---|---|
| `--import=ui_demo/emulator_data` | Subsequent `npm run emulators:fall-response-ui` when `firebase-export-metadata.json` exists |
| `--export-on-exit` | Graceful emulator shutdown only |
| `npm run setup:fall-response-ui` | Runs setup, then **immediate** checkpoint export |
| `npm run export:fall-response-ui` | Explicit checkpoint while emulators are running |

**`--export-on-exit` does not guarantee recovery after a crash or forced kill.**
After important manual-test changes, run the checkpoint export command.

If `demo_manifest.json` exists but `emulator_data/firebase-export-metadata.json`
is missing, start/setup **fail clearly** and refuse silent reseeding of new
Auth identities.

## Persistent startup (Windows CMD)

**Window 1 — emulators** (leave running; imports prior export when present):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run emulators:fall-response-ui
```

**Window 2 — setup** (first time / empty stack; accounts + three unarmed
POSSIBLE_FALL fixtures; writes checkpoint export immediately):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8230
set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9230
npm run setup:fall-response-ui
```

**Checkpoint** (after manual changes you want to keep):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run export:fall-response-ui
```

**Window 3 — worker** (leave running; resumes unfinished work; publishes projections):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8230
npm run worker:fall-response-ui
```

**Window 4 — Flutter** (path has `#`; reuse `E:` subst when already mapped):

```bat
subst E: "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
cd /d E:\
flutter run -d web-server -t lib/main_emulator.dart --web-hostname localhost --web-port 5230 --dart-define=EFRPS_FALL_RESPONSE_UI=true --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8230 --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9230
```

Preview URL: **`http://localhost:5230`**

Auth session restore on refresh requires this **localhost** origin in a **debug**
web build (FlutterFire Auth web only auto-applies the emulator marker when
`hostname == 'localhost' && kDebugMode`). Opening `http://127.0.0.1:5230`
redirects to the localhost URL before Firebase init; switching origins still
needs **one initial sign-in**, then refreshes on localhost restore the session.

## Arm when ready (explicit; does not re-arm on reload)

Production response duration remains unresolved. Pass an explicit test window.

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8230
npm run arm:fall-response-ui -- im_ok 120
npm run arm:fall-response-ui -- call_for_help 120
npm run arm:fall-response-ui -- timeout 30
```

Scenarios: `im_ok`, `call_for_help`, `timeout`. Arming starts that fall’s countdown only.

## Local credentials

| Role | Email | Password |
|---|---|---|
| Patient (owner) | `fall.response@efrps.local` | `LocalTest-FallResponse-2026!` |
| Caretaker (read-only clinical) | `fall.response.care@efrps.local` | `LocalTest-FallRespCare-2026!` |
| Other patient (denied) | `fall.response.other@efrps.local` | `LocalTest-FallRespOther-2026!` |

Auth UID mismatches vs saved `demo_manifest.json` refuse silent rewrite — archive
`ui_demo` explicitly if Auth data was wiped (see persistence rules above).

## Manual checklist (user-performed; not claimed automated)

1. Sign in as the Patient; open Incident log → a pending fall.
2. Before arming: response buttons absent / unavailable.
3. Arm `im_ok` with a 120s window; refresh incident — buttons appear with countdown.
4. Tap **I'm OK**; buttons disable; pending → confirmed DISMISSED; risk updates.
5. Arm `call_for_help`; submit **Call for help**; confirm emergency outcome without implying a phone call.
6. Arm `timeout` with a short window; let countdown hit zero — UI awaits processor; do **not** treat client zero as NO_RESPONSE; wait for worker.
7. Sign in as caretaker — no response buttons; clinical fall/risk still readable if linked (demo may be unlinked).
8. Sign out / switch account — no late callback applies a prior submission.

## USER-REPORTED manual evidence (2026-10-15)

Separate from automated checks. User-performed on the localhost:5230 /
Auth 9230 / Firestore 8230 stack after the Auth refresh fix and fresh
persistent demo. **Not** automated browser evidence.

| Check | Result |
|---|---|
| Patient refresh / session restoration | Pass |
| Caretaker refresh / session restoration | Pass |
| Explicit sign-out then re-login | Pass |
| Unarmed incidents: no available response actions | Pass |
| Armed Patient actions + countdown; refresh preserves deadline | Pass |
| Caretaker: no response actions | Pass |
| `IM_OK` → dismissed | Pass |
| `CALL_FOR_HELP` → user-requested emergency | Pass |
| Timeout → no-response emergency | Pass |
| Outcomes persist after reload; no duplicate incidents | Pass |
| Dashboard risk matches Risk assessment | Pass |
| Other Patient isolation + session restoration | Pass |
| Emulator export checkpoint completed successfully | Pass |

Does **not** claim: real phone calls or push notifications, production
ingestion, live Firebase deployment, or hardware / sensor validation.

## Automated checks (no browser)

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8230
set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9230
npm run test:fall-response-ui
npm run test:fall-response-ui-auth
```

Live `main.dart` keeps fall-response UI **disabled** until a live processor and
rules are deliberately deployed. Emulator entry requires
`--dart-define=EFRPS_FALL_RESPONSE_UI=true`.
