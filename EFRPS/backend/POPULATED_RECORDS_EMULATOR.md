# Populated-records Flutter emulator (local only)

Run the **real** authenticated Flutter Patient/Caretaker screens against local
Auth + Firestore emulators, displaying clinical documents written by the
Python `PatientRecordPublisher` (not fixture JSON, not Flutter seeding).

**Synthetic data only** — not real monitoring and not clinical validation.

## Prerequisites

- Java (Firebase emulators)
- Node + `firebase-tools` (as used by backend tests)
- Python 3 with the EFRPS `ai` package importable from the EFRPS root
- Flutter (web) for the UI preview

Demo project (shared by Auth, Firestore, publisher, Flutter):
`demo-efrps-accounts`

Default ports (`backend/firebase.json`):

| Service | Host:port |
|---|---|
| Firestore | `127.0.0.1:8080` |
| Auth | `127.0.0.1:9099` |

## Commands

From `EFRPS/backend` (path may contain spaces / `#`):

**Manual testing requires persistent emulators.** Start them and leave them
running, then provision in a second shell:

```bash
# 1) Start Auth + Firestore emulators (leave running)
npm run emulators:local

# 2) In a second shell: provision Auth users, profiles, harness link, publish records
npm run setup:populated-records
```

`npm run setup:populated-records:exec` starts emulators, runs setup, then
**stops** the emulators — use it only for one-shot CI-style provisioning, not
for interactive Flutter manual testing.

Manifest (gitignored local state):

`ai/evaluation/RecordPublication/populated_emulator_state/expected_results_manifest.json`

## Local-only login credentials

Printed again in the manifest under `accounts.*`. Defaults:

| Account | Email | Password |
|---|---|---|
| Patient A | `patient.a@efrps.local` | `LocalTest-PatientA-2026!` |
| Patient B | `patient.b@efrps.local` | `LocalTest-PatientB-2026!` |
| Caretaker | `caretaker@efrps.local` | `LocalTest-Caretaker-2026!` |

### Linking / caretaker switching

- **Patient A ↔ Caretaker** is **harness-seeded** (active relationship documents
  written by setup, including `establishedAt` / `endedAt: null`). That is
  distinct from exercising the Flutter link/unlink UI.
- **Patient B is not harness-linked.** Before a caretaker can open Patient B
  records, complete the normal **request → accept** link workflow (or
  explicitly harness-seed a B relationship in a future change). Do not expect
  Patient B to appear under linked patients immediately after setup.

Setup is **create-only** for relationship / `patientLinkState` / companion
`linkRequests`: reruns do not overwrite an in-progress link/unlink workflow.

If an older seed omitted timestamps (caretaker list empty; unlink approve
denied), repair without reset:

```bash
npm run repair:populated-relationship
```

## Fixture revision 2 (partial gap + page-boundary ties)

Rev2 Patient A fixtures use durable identities under
`epoch_populated_a_v2` / local state `patient_a_rev2`. They include:

- A **partial-gap** finalized window (segments on both sides of an unrecorded
  interval; 30 min recorded / 30 min unrecorded in a 60 min window)
- A separate **zero-segment** fully unrecorded window
- **Equal-timestamp** activity windows and fall events that **cross the
  page-size-20 boundary** (exact ordered document IDs and page splits are in
  the manifest `patientA.ordering`)

Previously published v1 immutable documents are **never overwritten**. Resume
of an old local replay bundle keeps publishing that bundle (noop).

### Currently running long-lived emulator session

Leave it intact. It may still hold **prior** fixture documents and the
repaired A↔Caretaker relationship. Do **not** run rev2 setup against that
session if you want to preserve its current records/link state.

### Starting the revised fixture scenario (manual)

**Persistent emulators only** — do not use `setup:populated-records:exec` for
interactive UI testing (it stops emulators after provisioning).

Keep any existing long-lived session on **8080/9099** intact when starting a
side-by-side rev2 stack. From `EFRPS/backend`:

```bash
# Terminal A — leave running (Auth 9200, Firestore 8200)
npm run emulators:populated-rev2

# Terminal B — provision against those ports
set FIRESTORE_EMULATOR_HOST=127.0.0.1:8200
set FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9200
python -m ai.verification.populate_emulator_records ^
  --firestore-host 127.0.0.1:8200 ^
  --auth-host 127.0.0.1:9200 ^
  --state-root ai/evaluation/RecordPublication/populated_emulator_state_rev2_manual
```

(Or `npm run setup:populated-records` with the same `FIRESTORE_*` /
`FIREBASE_AUTH_*` env vars if using the default state root.)

Confirm the manifest shows `meta.fixtureRevision: 2` and
`patientA.allocationEpoch: epoch_populated_a_v2`. Then (safe-path `subst`
to frontend), on a free web port:

```bash
flutter run -d edge -t lib/main_emulator.dart \
  --web-port 5200 \
  --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8200 \
  --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9200
```

Isolated automated validation (disposable Firestore on port **8088**, does not
touch 8080/9099 or the rev2 manual ports):

```bash
npm run test:populated-fixtures
# or bundle-only without publish:
#   python -m ai.verification.verify_populated_fixture_revision
```

## Flutter web (emulator entry)

Normal `lib/main.dart` is unchanged (live `DefaultFirebaseOptions`).

Emulator entry: `lib/main_emulator.dart` — demo project only, Auth + Firestore
emulators, persistence disabled, injected Firebase instances, local-test banner,
`enableDevelopmentPreviews: false` (login development-preview links stay hidden).

Because the repo path contains `#`, use the established safe-path workaround
(e.g. `subst E: ...\frontend`), then:

```bash
flutter run -d chrome -t lib/main_emulator.dart \
  --web-port 5199 \
  --dart-define=EFRPS_FIRESTORE_EMULATOR=127.0.0.1:8080 \
  --dart-define=EFRPS_AUTH_EMULATOR=127.0.0.1:9099
```

Keep normal and emulator builds on different ports / entry points.

## Guards

- Setup and publisher refuse non-demo projects and non-loopback hosts.
- No Application Default / cloud credentials.
- Clinical writes only via Python publisher + `EmulatorFirestoreStorage`.
- Retrying setup reuses durable record identities (noop), does not duplicate.
- Retrying setup does not clobber existing harness link / unlink workflow state.

## Evidence classes (keep separate)

| Class | What it covers |
|---|---|
| **Automated assertions** | Flutter analyze + full suite + release web build (checkpoint); `npm run test:populated-fixtures` / `verify_populated_fixture_revision`; `npm run test:populated-relationship`; focused dashboard/preview widget tests |
| **User-reported manual passes (4/4, earlier session)** | Caretaker records access; patient switching (among already-linked patients); unlink access behavior; reload/sign-out isolation — **reported 2026-10-10**. Not substitutes for automated tests. |
| **User-reported rev2 manual passes (2026-10-11)** | Dashboard risk matches Risk assessment screen; partial-gap window shows **30 min recorded / 30 min unrecorded**; activity and incident pagination retain expected page-boundary equal-timestamp ties; emulator login has **no** development-preview links |

## Final checkpoint verification (populated-emulator milestone)

Recorded at commit time on baseline `8d6280a` (see git history for hash):

| Check | Result |
|---|---|
| Flutter analyze (full package) | **No issues** |
| Flutter test (full suite) | **444/444** |
| Release web build (`subst` safe path → `flutter build web --release`) | **Successful** |
| Fixture revision (**reused** — populate/verify inputs unchanged since last run) | **PASS** — `verify_populated_fixture_revision` + `npm run test:populated-fixtures` (isolated 8088) |
| Relationship harness (**reused** — harness/rules inputs unchanged) | **PASS** — `npm run test:populated-relationship` (4/4) |

## What this does / does not prove

| Proves | Does not prove |
|---|---|
| Authenticated UI against emulator-written synthetic records | Production ingestion |
| Pagination / selection / unlink access against populated lists | Wearables / live clinical monitoring |
| Emulator Auth sign-in with disposable accounts | Populated **live** Firebase project UI |
