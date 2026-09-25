# Backend (local Firebase artifacts)

This directory holds **local** Firestore security rules and emulator unit tests
for the account-profile foundation. It does **not** replace
`frontend/firebase.json` (FlutterFire Android/Web mappings).

## Scope

- Rules file: `firestore.rules`
- Emulator config: `firebase.json` (Firestore emulator only)
- Demo project ID used by tests: `demo-efrps-accounts`
- Collection covered: `users/{uid}`
- All other collections: denied

Do **not** deploy these rules from this step. No production database is created
or modified by the test suite.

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

## Run rules tests

Requires Java (Firestore emulator), Node.js, and network access on first
`npm install` / emulator download.

```bash
cd backend
npm install
npm run test:rules
```

`test:rules` starts the Firestore emulator, runs `node --test`, then shuts the
emulator down.
