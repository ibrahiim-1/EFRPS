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
- All other paths: denied

Spark-compatible design: client transactions/batches + Security Rules only.
No Cloud Functions, Cloud Run, or paid search services.

## Deployment status

**Project / database:** `efrps-development-35b58` / `(default)`

**Rules source verified equal to checkpoint** `570045d`
(`git hash-object` blob `299f40db61743e1c85d8dd64ac21f9dd63931705`).

**Pre-deploy emulator result reused:** `npm run test:rules` → **52/52**
(inputs unchanged from that checkpoint).

### Pre-deploy live rules (preserved)

| Field | Value |
|---|---|
| Ruleset | `projects/efrps-development-35b58/rulesets/0577c00f-d3f1-4d37-9ccc-51040bc15302` |
| Release `updateTime` | `2026-10-03T09:55:32.276112Z` |
| Local backup | `backend/.deploy-backup/pre-deploy-firestore.rules` (+ release JSON / diff) |

**Pre-deploy full diff vs intended local file:** not identical (~812 vs ~885
lines). Expected deltas investigated and accepted before overwrite:

- Caretaker-directory `get`/`list`: any signed-in → active Patient (+ owner `get`)
- Profile/directory integrity: canonical `nameKey` (`trim`/`lower`) and
  caretaker create/rename `getAfter` directory consistency
- Link helper renames/refactors (`isLinkAcceptUpdate` → `isLinkRequestAccept`,
  companion checks) with the same participant-`get` constraint on
  `linkRequests` / `relationships`

No unexpected collection removals or emergency-contact intent changes.

### Rules deploy (authorized this task)

Command used (rules **only**; indexes not deployed in this step):

```bash
firebase deploy --only firestore:rules --project efrps-development-35b58
```

| Field | Post-deploy verified value |
|---|---|
| Ruleset | `projects/efrps-development-35b58/rulesets/a07f7968-9ca3-488e-9dd4-cb9fad84463e` |
| Release `updateTime` | `2026-10-03T12:43:29.024578Z` |
| Equality check | Live ruleset content **equals** local `firestore.rules` after CR/LF normalize |
| CLI result | `firestore: released rules firestore.rules to cloud.firestore` |

Compiler warnings during deploy (`isActiveCaretakerAfter` unused;
`existsAfter`/`getAfter` “Invalid function name” in the static checker) did
**not** block release; the rules compiled and the post-deploy content match
confirmed the intended file is live.

### Composite indexes (read-only; not deployed here)

Compared `firestore.indexes.json` (9 required composites) to the live
Firestore Admin indexes API for `(default)`:

| Result | Detail |
|---|---|
| Required | 9 |
| Live matching | 9 |
| Missing | **0** |
| Not `READY` | **0** (all **READY**) |
| Extra live composites beyond the file | **0** |

Index deploy/delete was **not** performed in this task.

### Manual verification timeline

| When | Status |
|---|---|
| Eight Patient/Caretaker link/unlink + profile/contact checks | **User-reported 8/8 passed** on the **pre-deploy** ruleset (`0577c00f-…`) / checkpoint app |
| Post-deployment manual re-check against ruleset `a07f7968-…` | **User-reported 8/8 passed** (link/unlink regression after rules deploy) |
| Caretaker rename + patient discovery | **User-reported passed:** rename saves and persists after reload; patient search finds the updated name; link request still delivers to the same caretaker account |

Live UI names for linked/pending caretakers prefer the current
`caretakerDirectory` projection; historical `caretakerDisplayName` values on
`linkRequests` / `relationships` / `unlinkRequests` remain unchanged.

### Automated verification (checkpoint)

| Suite | Result |
|---|---|
| JS Firestore emulator (`npm run test:rules`) | **52/52** reused — backend rules/test inputs unchanged since `570045d` |
| Flutter analyze | No issues |
| Flutter test (full suite, final working tree) | **332/332 passed** |

Deployment + content equality prove the rules file is live. The rows above
record the signed-in UI checks that followed.

```bash
# Rules-only (used above). Indexes are separate and were not deployed here:
firebase deploy --only firestore:rules --project efrps-development-35b58

# Indexes only — do not run unless explicitly authorized later:
# firebase deploy --only firestore:indexes --project efrps-development-35b58
```

Do not treat this README as authorization to deploy other Firebase services.
Do not confuse this project with the sibling `efrps-development` project.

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

**Latest automated result (unchanged inputs):** `npm run test:rules` → **52/52 passed**
(2026-10-03, project `demo-efrps-accounts`).

Concurrent link races use **separate authenticated client instances** and
overlapping `runTransaction` first-pass reads. That is **JavaScript emulator
coverage**, not Flutter adapter integration and not a live
`efrps-development-35b58` write test.
