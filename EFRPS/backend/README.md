# Backend Firebase artifacts

This directory holds Firestore security rules and emulator unit tests for the
account-profile foundation. It does **not** replace `frontend/firebase.json`
(FlutterFire Android/Web mappings).

## Scope

- Rules file: `firestore.rules`
- Emulator config: `firebase.json` (Firestore emulator only)
- Demo project ID used by tests: `demo-efrps-accounts`
- Collection covered: `users/{uid}`
- All other collections: denied

## Deployment status

These rules began as a **local-only foundation** (emulator-tested, not
deployed from the original account-profile step).

They were later deployed **only** as Firestore security rules to the
development project `efrps-development-35b58` (default database), without
Functions, Hosting, or indexes. Emulator tests remain the automated
verification path; deployment success is not end-to-end Auth validation.

```bash
# From this directory, when intentionally updating the development rules:
firebase deploy --only firestore:rules --project efrps-development-35b58
```

Do not treat this README as authorization to deploy other Firebase services.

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
