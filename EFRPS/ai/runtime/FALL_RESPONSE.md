# Authenticated fall-response workflow (Stage 1)

Emulator-only foundation: an active Patient submits a response command to their
own existing fall; a trusted processor resolves the durable Firestore fall
document using the existing confirmation engine and publisher.

This stage does **not** include Flutter buttons, notification delivery, live
Firebase writes, UCI unlocking, or model/threshold changes.

## Reused contracts

| Concern | Source |
|---|---|
| Patient actions / finals | `fall_events.FallConfirmationEngine` — `IM_OK`, `CALL_FOR_HELP`; processor-only `NO_RESPONSE` |
| Fall update safety | `records/publisher.py` — immutable identity; stale `POSSIBLE_FALL` cannot reopen a final |
| Risk after resolution | Authoritative patient engine (`export_state` / `from_state` / `calculate_risk`) |
| Trusted receipt time | Firestore `request.time` on command `submittedAt` |

Runtime `PFE_*` alone is insufficient. Commands target the durable fall
**document id** under `patients/{patientId}/fallEvents/{fallDocumentId}`.

## Command contract

Path: `patients/{patientId}/fallResponseCommands/{commandId}`

| Field | Rule |
|---|---|
| `schemaVersion` | `1` |
| `commandId` | equals path id |
| `patientId` | equals path id and Auth UID |
| `fallDocumentId` | durable fall document id |
| `action` | `IM_OK` or `CALL_FOR_HELP` only |
| `submittedAt` | server `request.time` |

Create-only for the owning active Patient when the target fall exists, is
`POSSIBLE_FALL`, **and admission is still open**. Update/delete denied.

### Admission close (enforced)

Path: `patients/{patientId}/fallResponseDecisions/{fallDocumentId}`

- Trusted processor creates this document (**create-only**, `require_absent`) to
  **close admission** before final arbitration.
- After close, Security Rules deny further client command creates for that fall.
- Commands accepted **before** close remain listable and **must** be included in
  arbitration. Timeout cannot silently ignore them.
- Clients cannot read/write decision documents.

**When admission closes:** at the start of timeout processing (after deadline)
or when processing a timely patient command — whichever runs the close first.
Close is the server-side boundary; local file locks are not the admission
guarantee.

Processor receipts remain local under
`ai/evaluation/FallResponse/{patientId}/receipts/` (not Flutter-readable yet;
client projection is a later wiring stage).

## Clocks

| Clock | Role |
|---|---|
| **Workflow clock** (injectable) | Arms the response period; evaluates deadlines and timeout eligibility |
| **Clinical timestamps** | Naive `startedAt` / `resolvedAt` on fall documents (occurrence timeline) |

The response period starts when the workflow is **explicitly armed** after a
published `POSSIBLE_FALL`. Historical clinical `startedAt` must not cause an
immediate timeout.

```text
clinical_resolved_at = started_at + max(1ms, workflow_anchor - armed_at)
```

Exact deadline equality is timely: `submittedAt <= deadlineAt`.

## Response-versus-timeout policy (enforced)

1. Close admission (Firestore decision create-only).
2. List commands for the fall (stable accepted set).
3. Winner among timely commands = earliest `submittedAt`, then smallest
   `commandId`.
4. If a timely winner exists → apply it (`applied`), even if timeout was the
   caller.
5. Else if `workflow_now >= deadlineAt` → `NO_RESPONSE` (`timeout_applied`).
6. First durable local publication journal for the fall wins; losers resume it.
7. Same-action losers read the durable winner (journal/workflow), never adopt
   their own timestamp or an empty risk id.

## Recoverable publication journal (local)

Path: `ai/evaluation/FallResponse/{patientId}/journals/{fallDocumentId}.json`

Phases (monotonic): `decided` → `fall_published` → `risk_published` → `completed`.

Create publishes a fully-written unique temp then exclusives the final name.
Corrupt/empty journals fail closed (not deleted, not marked completed).
Restart resumes the same winner, payloads, and risk identity.

## Authoritative patient engine (enforced on this host)

Path: `ai/evaluation/FallResponse/{patientId}/patient_engine.json`

- Exclusive file lock + version CAS for updates.
- **Applied decision ids** record which durable resolutions were committed;
  version alone is not proof that *this* journal was applied.
- Internal engine `event_id` = durable `fallDocumentId` (unique across epochs).
  Bindings preserve published `runtimeEventId` / `sourceNamespace` /
  `sourceRecordKey`. Risk formulas unchanged.
- Outstanding journals are resumed before arming another fall for the same
  patient.
- Journal completion requires the resolution to be present in authoritative
  engine history.
- **Per-patient operation lock** (single host): arm, resume, and all process
  entry points serialize recover → decide → publish → complete for one patient
  via a cross-process file lock plus same-process thread mutex. Nested internal
  calls reenter; a crashed holder releases the OS lock. Different patients may
  proceed in parallel. Engine CAS is unchanged.

## Fail-closed identity

`profile_lookup` is required. Missing/inactive/wrong-role profiles and
mismatched ownership/state produce zero clinical writes.

## Guarantees vs limitations

| Enforced now | Still limited / out of scope |
|---|---|
| Firestore admission close vs client command creates | Privileged emulator admin can still write commands after close |
| Close-then-list arbitration for timeout | Multi-host distributed locking of local journal/engine files |
| Deterministic timely winner + deadline equality | Production response-window default (still unresolved) |
| Journal resume without reminting risk/timestamps | Flutter-readable receipt projection |
| Namespace-qualified fall identity in patient history | Notifications, live Firebase, UCI unlock |
| Per-patient op lock (two falls / two processors, one host) | Cross-machine processor fleets |

## Client projections (Stage 2)

Trusted processor publishes owner-readable (client-write-denied) documents:

| Path | Purpose |
|---|---|
| `fallResponseWorkflows/{fallDocumentId}` | armed / processing / completed + deadline |
| `fallResponseReceipts/{receiptId}` | per-command (and timeout) outcomes |

Never mark workflow `completed` before the local journal is `completed`.
Restart repairs missing projections. Admission-gate rules unchanged. Engine and
journal payloads stay local-only. Caretakers use clinical fall/risk reads only.

After emergency finals (`CALL_FOR_HELP` / timeout `NO_RESPONSE`), Stage-1
caretaker emergency alerts may be published under
`relationships/{linkId}/emergencyAlerts/{fallDocumentId}` — see
`CARETAKER_EMERGENCY_ALERTS.md` (Stage 1–2 checkpoint). Alert publication is
separate from clinical completion and does not mean push delivery. Stage 2
Flutter inbox demo: `backend/CARETAKER_EMERGENCY_ALERT_INBOX_DEMO.md`.

UI demo + persistent worker: `backend/FALL_RESPONSE_UI_DEMO.md` (ports
**8230 / 9230 / 5230**). Preview origin is **`http://localhost:5230`** (debug
web). FlutterFire Auth web restores the Auth emulator marker only on
`localhost` + `kDebugMode`; loopback IP URLs redirect to localhost before
Firebase init. Auth/Firestore emulator export under
`ai/evaluation/FallResponse/ui_demo/emulator_data/` (gitignored) is imported on
subsequent starts; `npm run export:fall-response-ui` checkpoints while running.
`--export-on-exit` does not cover crash/forced kill. Manifest without export
fails closed (no silent reseed).

USER-REPORTED Stage-2 UI + Auth refresh passes for **2026-10-15** are listed in
`backend/FALL_RESPONSE_UI_DEMO.md` (separate from automated evidence).

## Checks

```bash
python -m ai.verification.verify_fall_response
cd backend && npm run test:fall-response-emulator
cd backend && npm run test:rules
```

Isolated Stage-1 processor E2E uses Firestore **:8220**. Stage-2 UI demo uses
**8230/9230**. Do not disturb 8210/9210 or other manual stacks.

## Remaining limitations

- Emulator-only; no live Firebase Auth/Firestore deployment of this workflow.
- No real notification delivery or outbound emergency calls.
- No production ingestion / hardware validation.
- Auth refresh restore on web is **debug + localhost** (FlutterFire 6.3.0).
- Production response-window default remains unresolved (arm with explicit seconds).
