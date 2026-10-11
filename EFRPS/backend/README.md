# Backend Firebase artifacts

This directory holds Firestore security rules, indexes, and emulator unit tests
for account profiles, patient emergency contacts, caretaker directory discovery,
and patient–caretaker link/unlink workflows. It does **not** replace
`frontend/firebase.json` (FlutterFire Android/Web mappings).

## Scope

- Rules file: `firestore.rules`
- Indexes file: `firestore.indexes.json`
- Emulator config: `firebase.json` (Firestore emulator only; default database)
- Demo project ID used by tests: `demo-efrps-accounts`
- Paths covered:
  - `users/{uid}` (account profiles)
  - `users/{uid}/emergencyContacts/{contactId}` (patient emergency contacts)
  - `caretakerDirectory/{caretakerId}` (public caretaker search projection)
  - `patientLinkState/{patientId}` (per-patient link concurrency lock)
  - `linkRequests/{requestId}`
  - `relationships/{linkId}`
  - `unlinkRequests/{requestId}`
  - `patients/{patientId}/activityWindows|activitySegments|riskSnapshots|fallEvents`
    (contract in `PATIENT_RECORDS.md`; **live** on `efrps-development-35b58`
    after the 2026-10-09 records rules/index deploy — see below)
- All other paths: denied

Spark-compatible design: client transactions/batches + Security Rules only.
No Cloud Functions, Cloud Run, or paid search services.

## Verification surfaces (do not conflate)

| Surface | What it proves | Status |
|---|---|---|
| Local Flutter analyze + full suite | Client session/access/list/detail UI against fakes | **Analysis clean**; **432/432** (includes shared projector fixtures) |
| Release web build | Safe-path `flutter build web --release` via `subst` | **Successful** at authenticated-records checkpoint (reused; not re-run this pass) |
| Emulator authorization tests (`npm run test:rules`) | Security Rules allow/deny against `firestore.rules` | **107/107** (fixture-seeded publication auth + adapter-written auth) |
| Python projection / publication harness | Engine → docs; identity; destination guards; replay | **PASS** (`verify_record_projection`, `verify_record_publication`) |
| Python emulator adapter | Real `EmulatorFirestoreStorage` under local emulator | **PASS** (`npm run test:publication-emulator`; cwd fixed via `scripts/run_publication_emulator_python.mjs`) |
| Verified live rules/index deployment | Live ruleset equals local file; required composites `READY` | **Done** 2026-10-09 (details below; not re-deployed this pass) |
| Real-account UI checks | Empty-state record access, link/unlink, session protection, profile/contact regressions | **9/9 user-reported passes** at records-read checkpoint (not re-run this pass) |

Populated live clinical records, production ingestion, wearables, and notifications
remain **pending**. Emulator-only publication is documented in
`ai/runtime/RECORDS_PUBLICATION.md`. No clinical-record fixtures were written to
real Auth accounts.

Contract highlights (see `PATIENT_RECORDS.md`): durable ids use
`sourceNamespace` = install + **allocation epoch** (counter resets change
epoch); finalized windows with `segmentCount` 0…499 and fetch
`segmentCount+1` (rules max 500); nested risk payload keeps runtime
snake_case (`raw_score`, component keys, `reasons`); envelope fields are
camelCase Auth-scoped `patientId`.

## Deployment status

**Project / database:** `efrps-development-35b58` / `(default)`
**Spark plan:** unchanged. Hosting / Functions / Cloud Run / billing: not touched.

### Pre-deploy live snapshot (2026-10-09 records deploy)

Dated backup (does **not** overwrite earlier `.deploy-backup/*` files):
`backend/.deploy-backup/2026-10-09T0128-records-predeploy/`

| Field | Value |
|---|---|
| Ruleset | `projects/efrps-development-35b58/rulesets/a07f7968-9ca3-488e-9dd4-cb9fad84463e` |
| Release `updateTime` | `2026-10-03T12:43:29.024578Z` |
| Live vs local | **Not equal** — only intended records additions missing live (`patients/{patientId}/…` reads + helpers). Existing account, emergency-contact, directory, and link/unlink paths/functions present on both; no unexpected live-only paths |
| Live composites | **9** indexes, all `READY`; missing only `activitySegments` (`windowId` ASC, `startTime` ASC) |
| Live-only indexes absent from local file | **none** |

Older backups retained: `.deploy-backup/pre-deploy-*`, `post-deploy-*` (link/profile era).

### Rules deploy (authorized 2026-10-09)

```bash
firebase deploy --only firestore:rules --project efrps-development-35b58
```

| Field | Post-deploy verified value |
|---|---|
| Ruleset | `projects/efrps-development-35b58/rulesets/9d006239-fd9f-49f2-9f40-b04c8163f953` |
| Release `updateTime` | `2026-10-08T20:39:49.878377Z` |
| Equality check | Live ruleset content **equals** local `firestore.rules` after CR/LF normalize |
| CLI result | `firestore: released rules firestore.rules to cloud.firestore` |
| Post-deploy backup | `backend/.deploy-backup/2026-10-09T0138-records-postdeploy/` |

Compiler warnings during deploy (`isActiveCaretakerAfter` unused;
`existsAfter`/`getAfter` “Invalid function name” in the static checker) did
**not** block release.

### Composite index create (authorized 2026-10-09)

Created **only** the missing composite via Firestore Admin API
(`POST …/collectionGroups/activitySegments/indexes`). Did **not** run
`firebase deploy --only firestore:indexes` and did **not** approve deletions.

| Collection group | Fields | Query scope | Result |
|---|---|---|---|
| `activitySegments` | `windowId` ASC, `startTime` ASC | `COLLECTION` | Index `…/indexes/CICAgJiHgokK` → **READY** (polled; create alone is not proof) |

Post-create inventory: **10** composites, **all READY**. The prior 9 link/directory
indexes remain available. Single-field record sorts (`intervalStart`,
`calculatedAt`, `startedAt`, browse `startTime`) continue to use automatic
single-field indexes.

### Prior link/profile deploy (historical)

| Field | Value |
|---|---|
| Ruleset | `a07f7968-9ca3-488e-9dd4-cb9fad84463e` |
| Release `updateTime` | `2026-10-03T12:43:29.024578Z` |
| Manual link/unlink + profile/contact | User-reported 8/8 on that ruleset |

### Automated verification (deploy + Flutter milestone)

| Suite | Result |
|---|---|
| JS Firestore emulator (`npm run test:rules`) against intended `firestore.rules` | **102/102 passed**, run for deploy (client write denial on record collections + caretaker access predicate) |
| Flutter analyze / full suite | **Clean** / **428/428** — reused for this git checkpoint (implementation unchanged since that run) |
| Release web build | **Successful** (safe-path subst); local preview used for manual checks |
| Live rules equality after deploy | **equal** (normalized) to local `firestore.rules` |
| Index readiness | `activitySegments` **READY**; **10/10** composites **READY** |

```bash
firebase deploy --only firestore:rules --project efrps-development-35b58
# Index created via Admin API create (not full indexes deploy / no force delete).
```

Do not treat this README as authorization to deploy other Firebase services.
Do not confuse this project with the sibling `efrps-development` project.

### Manual live checks (user-reported 9/9 — empty-state / access / regressions)

Performed against deployed ruleset `9d006239-…` on `efrps-development-35b58`
with the corrected local preview. These checks cover **empty-state** record
access, link/unlink, session protection, and existing-feature regressions —
**not** populated clinical data.

**Patient**
- [x] Sign in → Activity history / Incident log / Risk open; empty or confirming states only
- [x] Pending / rejected / approved unlink still behave as before
- [x] Reload and sign-out clear authorized record views
- [x] Profile display-name + emergency contacts still read/write as before

**Linked Caretaker**
- [x] Select linked Patient → same record screens; empty/confirming only
- [x] Pending / rejected / approved unlink hide or restore access correctly
- [x] Reload and sign-out; selection/access behavior as expected
- [x] Directory search / rename regressions still pass
- [x] Session/access protection on record routes (denied/confirming when unauthorized)

### Still pending (explicit)

- Populated live clinical records in real accounts
- Record ingestion / writers
- Wearable inference in the authenticated product path
- Notifications (FCM or other delivery)

## Account profile document

Path: `users/{uid}` (document ID = Firebase Auth UID)

| Field | Notes |
|---|---|
| `displayName` | Non-empty string |
| `email` | Must match authenticated token email on create |
| `role` | `patient` \| `caretaker` \| `hospital` \| `admin` |
| `status` | Client create: `active` only |
| `createdAt` / `updatedAt` | Server timestamps |

Client self-create: Patient/Caretaker + active only. Client updates: `displayName`
and `updatedAt` only. Role/email/status/`hospitalId` escalation is denied.

## Emergency contact document

Path: `users/{uid}/emergencyContacts/{contactId}`

| Field | Notes |
|---|---|
| `patientId` | Must equal parent `uid`; immutable on update |
| `fullName` | Non-empty string |
| `contactNumber` | Allowed characters only; **7–15 digits** after stripping formatting |
| `createdAt` / `updatedAt` | Server timestamps; `createdAt` immutable on update |

Access requires `request.auth.uid == uid` and an existing parent
`users/{uid}` with `role == patient` and `status == active`. Contacts are
external recipients only — creating one does not create Auth accounts,
caretaker links, or notifications.

## Caretaker directory

Path: `caretakerDirectory/{caretakerId}` (document ID = Auth UID)

Minimal public projection: `caretakerId`, `displayName`, `nameKey`,
`disambiguator`, `status`, timestamps. No email/phone/private profile fields.

**Consistency**

- Canonical `displayName` is trimmed; `nameKey` must equal `displayName.trim().lower()`
  (Rules `String.trim()` / `String.lower()` — see Firebase Rules String reference).
- Directory writes must match the authoritative caretaker `users/{uid}` profile
  after the batch (`getAfter`).
- Caretaker registration and display-name changes must keep profile + directory
  consistent in one atomic write. Patient registration/name editing does not
  touch the directory.
- Directory `delete` is denied (prevents bypassing consistency).
- Existing caretaker accounts remain recoverable via **owner-authorized**
  directory initialization (`ensureOwnDirectoryEntry` / matching create).

**Access**

- `list` / search: **active Patient** accounts only, `status == active`,
  `limit <= 20`.
- `get`: active Patient **or** the caretaker **owner** (maintenance).
- Prefix filtering (`nameKey` range) is **application query behavior**. It is
  not a guarantee that authorized patients cannot enumerate discoverable names
  through repeated queries. Rules do not inspect arbitrary query predicates
  beyond the active-entry + limit constraints above.

**Link eligibility**

Creating/deciding links rechecks authoritative `users/{uid}` active Patient /
active Caretaker status. A stale directory entry alone cannot grant eligibility.

**Inactive / orphan cleanup (honest limits)**

Clients cannot delete directory docs and cannot write non-`active` directory
status under these rules. Inactive accounts or orphaned projections are therefore
not fully cleaned up by client paths. That limitation does **not** mean every
consistency check requires Cloud Functions — registration, rename, forged
writes, and link transitions are enforced here with client transactions + Rules.
Trusted admin/console cleanup remains out of band for this Spark design.

## Link workflow documents

- `patientLinkState/{patientId}` — phases `free` | `pending_link` | `linked` | `pending_unlink`
- `linkRequests/{requestId}` — patient-initiated; addressed caretaker decides
- `relationships/{linkId}` — `rel_{sourceLinkRequestId}`; `active` or `ended`
- `unlinkRequests/{requestId}` — patient-initiated; linked caretaker decides

Atomic multi-document writes are required. Partial/forged writes and ownership
tampering are denied by rules (`getAfter` companion checks).

Expression evaluation limits are **per request**. A denial that surfaces as an
evaluation/expression-limit error is **not** proof of the intended authorization
check; emulator tests fail explicitly if a deny path hits that limit.

## Run rules tests (JavaScript emulator)

Requires Java (Firestore emulator), Node.js, and network access on first
`npm install` / emulator download.

```bash
cd backend
npm install
npm run test:rules
```

`test:rules` starts the Firestore emulator, runs `node --test` with
**serial** file execution (`--test-concurrency=1`) so suites do not clear a
shared emulator database concurrently, then shuts the emulator down.

Suites:

| File | What it proves |
|---|---|
| `test/account_profile_rules.test.js` | Account profile + directory dual-write rules |
| `test/emergency_contact_rules.test.js` | Patient emergency-contact rules |
| `test/link_workflow_rules.test.js` | Link/unlink lifecycle, races, forgery denials |
| `test/link_adapter_transaction_rules.test.js` | Adapter-shaped read/write order under rules (JS SDK, not Flutter) |
| `test/patient_records_rules.test.js` | Patient/Caretaker record reads, link-phase matrix, missing-doc gets, bounded queries, client write denial, regression on profile/contact/directory/link |
| `test/patient_records_publication_rules.test.js` | **Fixture-seeded** auth: rules-disabled harness loads shared projector JSON |
| `test/patient_records_adapter_auth.test.js` | **Adapter-written** auth: launches Python `PatientRecordPublisher`, then client reads (users/links only seeded by harness) |

**Baseline before Stage 0 records:** `npm run test:rules` → **52/52** (checkpoint `b48de44` / prior link suite).

**Authenticated records read milestone:** `npm run test:rules` → **102/102** (checkpoint `c80592d`).

**Projection / emulator-publication milestone:** see `ai/runtime/RECORDS_PUBLICATION.md`.
Rules suite is **107/107** (fixture-seeded + adapter-written publication auth).

**Populated-records Flutter emulator milestone:** see `POPULATED_RECORDS_EMULATOR.md`
(Auth + Firestore + Python publisher + `main_emulator.dart`). Relationship harness
`npm run test:populated-relationship` → **4/4**; fixture revision
`npm run test:populated-fixtures` → **PASS**.

Concurrent link races use **separate authenticated client instances** and
overlapping `runTransaction` first-pass reads. That is **JavaScript emulator
coverage**, not Flutter adapter integration and not a live
`efrps-development-35b58` write test. Client writes to clinical record
collections remain denied; fixture tests seed via the rules-disabled harness,
while adapter-auth tests read documents written by the Python publisher.
