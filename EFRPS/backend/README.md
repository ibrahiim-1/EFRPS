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

Read-only Firebase Rules API check against `efrps-development-35b58`
(release `cloud.firestore`, ruleset
`projects/efrps-development-35b58/rulesets/0577c00f-d3f1-4d37-9ccc-51040bc15302`,
release `updateTime` `2026-10-03T09:55:32.276112Z`):

| Path | Live release (read-only evidence) | LOCAL `firestore.rules` in this tree |
|---|---|---|
| `users/{uid}` | Present (account-profile rules) | Corrected: caretaker create/rename requires atomic directory consistency (`getAfter`) |
| `users/{uid}/emergencyContacts/{contactId}` | Present (patient contact rules) | Same intent as prior contact rules |
| Link / directory / state / unlink paths | Present in the live ruleset | Local file is **not identical** to the live ruleset |
| Composite indexes (`firestore.indexes.json`) | Declared in this tree; live index state not re-verified here | Required for directory/link/unlink queries |

**LOCAL vs deployed (evidence-backed):** The live ruleset and this repository file
differ (normalized content hashes did not match; local ~885 lines vs deployed
~812). Confirmed **shared** behavior that matters for send/accept: participant
`get` on `linkRequests` / `relationships` still requires
`resource.data.patientId|caretakerId` (so a transaction `get` of a missing fresh
document is denied). Confirmed **local-only or divergent** areas include
tighter caretaker-directory `get`/`list` (active Patient / owner vs broader
signed-in access on the live release) and directory `nameKey` /
`trim()` / `lower()` integrity checks. Emulator tests validate **this file only**.
Do not assume local corrections are live until an explicit rules deploy is
authorized and re-checked.

```bash
# From this directory, only when intentionally updating the development project:
firebase deploy --only firestore:rules,firestore:indexes --project efrps-development-35b58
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

## Caretaker directory (LOCAL policy)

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
