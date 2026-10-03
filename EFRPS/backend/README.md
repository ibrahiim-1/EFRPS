# Backend Firebase artifacts

This directory holds Firestore security rules and emulator unit tests for the
account-profile and patient emergency-contact foundations. It does **not**
replace `frontend/firebase.json` (FlutterFire Android/Web mappings).

## Scope

- Rules file: `firestore.rules`
- Emulator config: `firebase.json` (Firestore emulator only; default database)
- Demo project ID used by tests: `demo-efrps-accounts`
- Paths covered:
  - `users/{uid}` (account profiles)
  - `users/{uid}/emergencyContacts/{contactId}` (patient emergency contacts)
- All other paths: denied

## Deployment status

Firestore security rules for **both** account profiles and emergency contacts
are deployed to the development project `efrps-development-35b58` (default
database only), without Functions, Hosting, or indexes.

| Path | Deployed to `efrps-development-35b58` |
|---|---|
| `users/{uid}` | Yes (account-profile rules) |
| `users/{uid}/emergencyContacts/{contactId}` | Yes (patient contact rules) |

**Deployment is not live application verification.** Emulator tests and a
successful `firestore:rules` deploy do not replace manual Patient contact
CRUD against the signed-in app. Live Auth/UI contact testing remains a
separate manual step after the client is pointed at this project.

```bash
# From this directory, when intentionally updating the development rules:
firebase deploy --only firestore:rules --project efrps-development-35b58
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
`users/{uid}` with `role == patient` and `status == active`. Other
patients, caretakers, hospital/admin clients, signed-out callers, and
missing/inactive parents are denied. Contacts are external recipients only —
creating one does not create Auth accounts, caretaker links, or notifications.

## Run rules tests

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
