# Caretaker emergency-alert inbox demo (Stage 2, local only)

Read-only Flutter **latest-20** emergency-alert inbox for one selected linked
patient. Alerts are created only by the fall-response processor (help /
timeout). Dismissed (`IM_OK`) outcomes are excluded. This is **not** push
delivery, acknowledgment, complete history, or live Firebase.

## Isolated stack

Leaves **8230 / 9230 / 5230** and Stage-1 **:8240** untouched.

| Service | Host:port |
|---|---|
| Firestore | `127.0.0.1:8250` |
| Auth | `127.0.0.1:9250` |
| Flutter web | `http://localhost:5255` (canonical; not `127.0.0.1`) |
| Demo project | `demo-efrps-accounts` |

Local state: `ai/evaluation/FallResponse/caretaker_alert_inbox_demo/`
(gitignored evaluation tree).

## Persistence

| Mechanism | When |
|---|---|
| `--import=…/emulator_data` | Subsequent emulator start when export metadata exists |
| `--export-on-exit` | Graceful emulator shutdown only |
| `npm run setup:caretaker-alert-inbox` | Setup + immediate checkpoint export |
| `npm run export:caretaker-alert-inbox` | Explicit checkpoint while emulators run |

If `demo_manifest.json` exists without `emulator_data/firebase-export-metadata.json`,
start/setup **fail clearly** and refuse silent reseeding of new Auth identities.

## Persistent startup (Windows CMD)

**Window 1 — emulators** (leave running):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run emulators:caretaker-alert-inbox
```

**Window 2 — setup** (first time / empty stack; accounts + link + processor-published alerts):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8250
set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9250
npm run setup:caretaker-alert-inbox
```

**Checkpoint** (after manual changes you want to keep):

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\backend"
npm run export:caretaker-alert-inbox
```

**Window 3 — Flutter** (path has `#`; reuse `E:` subst when already mapped):

```bat
subst E: "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS\frontend"
cd /d E:\
flutter run -d web-server -t lib/main_emulator.dart --web-hostname localhost --web-port 5255 --dart-define=EFRPS_EMERGENCY_ALERT_INBOX=true --dart-define=EFRPS_FALL_RESPONSE_UI=true --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8250 --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9250
```

Preview URL: **`http://localhost:5255`**

Auth session restore on refresh requires this **localhost** origin in a **debug**
web build. Opening `http://127.0.0.1:5255` redirects to localhost before Firebase
init; switching origins still needs **one initial sign-in**.

### Emulator startup shell (visible progress)

`main_emulator.dart` paints an immediate **Connecting to local emulators** shell
on the first Flutter frame, then runs bootstrap (Auth/Firestore bind + LOCAL
Auth persistence) with stage text and per-stage timeouts. Session controllers
are created only after bootstrap succeeds. Login is expected after that shell
completes successfully. Automated tests do not prove browser login rendering.

## Local credentials

| Role | Email | Password |
|---|---|---|
| Patient (linked) | `alert.inbox.patient@efrps.local` | `LocalTest-AlertInboxPatient-2026!` |
| Caretaker (inbox) | `alert.inbox.care@efrps.local` | `LocalTest-AlertInboxCare-2026!` |
| Other patient (denied) | `alert.inbox.other@efrps.local` | `LocalTest-AlertInboxOther-2026!` |

## Expected processor outcomes (setup)

| Case | In inbox? |
|---|---|
| `CALL_FOR_HELP` → `EMERGENCY_USER_REQUESTED` | Yes |
| Timeout → `EMERGENCY_NO_RESPONSE` | Yes |
| `IM_OK` → dismissed / skipped | No |

## Manual checklist (user-performed; not claimed automated)

1. Sign in as **Caretaker**; open the linked patient → **Emergency alerts**.
2. Confirm the screen labels **latest 20** (not complete history) and does not
   claim delivery, unread counts, or acknowledgment.
3. See **Help requested** and **No response** entries; dismissed fall absent.
4. Open an alert’s incident detail (read-only); no Patient response buttons.
5. Sign in as **Patient** — no Emergency alerts inbox entry; self-access must
   not authorize the inbox.
6. Sign in as **Other** — no access to the linked patient’s alerts.
7. Sign out / switch account — inbox content clears; no stale late updates.
8. Refresh on `localhost:5255` — Auth session restores (existing localhost fix).
9. Pending unlink / rejection retains caretaker access; approved unlink hides
   an already-open detail; relink does not restore old-relationship alerts.

**Do not claim manual UI success from automation.** User performs the checklist.

## USER-REPORTED manual evidence (2026-10-16)

Separate from automated Flutter/Python/rules checks. User-performed on
localhost:5255 / Auth 9250 / Firestore 8250 after the startup-shell fix.

| Check | Result |
|---|---|
| Help and no-response alerts visible; dismissed excluded | Pass |
| Correct read-only incident details | Pass |
| Refresh and sign-out / re-login | Pass |
| Patient cannot access caretaker inbox | Pass |
| Pending unlink / rejection retain access | Pass |
| Approved unlink hides an already-open detail | Pass |
| Relink does not restore old-relationship alerts | Pass |
| Other-account isolation and refresh | Pass |
| Explicit emulator export succeeded | Pass |
| Connecting shell → bootstrap → login reached | Pass |

## Limitations

Emulator-only; inbox default-off; latest-20 only; no push/SMS/email/
acknowledgment; no production or hardware validation.
