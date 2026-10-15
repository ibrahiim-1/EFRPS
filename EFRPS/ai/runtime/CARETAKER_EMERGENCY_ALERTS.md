# Caretaker emergency alerts (Stage 1–2 checkpoint)

Emulator-only durable alert foundation (Stage 1) plus a default-off Flutter
read-only latest-20 inbox (Stage 2). Baseline for this checkpoint: `f1864a9`.

**Alert record created ≠ push delivered ≠ caretaker viewed ≠ acknowledged ≠ help dispatched.**

## Trigger (authoritative finals only)

| Resolution | Source action | Alert |
|---|---|---|
| `EMERGENCY_USER_REQUESTED` | `CALL_FOR_HELP` | Create (if eligible caretaker) |
| `EMERGENCY_NO_RESPONSE` | processor `NO_RESPONSE` | Create (if eligible caretaker) |
| `DISMISSED` | `IM_OK` | `skipped_non_emergency` |
| `POSSIBLE_FALL` | (unresolved) | Not considered |

Eligibility does **not** depend on the numerical risk score.

## Identity and path

```text
relationships/{linkId}/emergencyAlerts/{fallDocumentId}
```

Bound fields: `fallDocumentId`, `patientId`, `caretakerId`, `linkId`.
Runtime `PFE_*` alone is not unique. Create uses `require_absent`; identical
retry is a noop; conflicting content fails closed. Existing rows with
missing/malformed `createdAt` are **not** treated as successful publication.

### Minimal schema (`schemaVersion: 1`)

| Field | Meaning |
|---|---|
| `alertId` | Equals path `fallDocumentId` |
| `fallDocumentId` | Equals path id |
| `patientId` / `caretakerId` / `linkId` | Locked recipient binding |
| `resolutionStatus` | `EMERGENCY_USER_REQUESTED` \| `EMERGENCY_NO_RESPONSE` |
| `resolutionAction` | `CALL_FOR_HELP` \| `NO_RESPONSE` |
| `clinicalResolvedAt` | Clinical occurrence timeline (from fall journal) |
| `createdAt` | Operational UTC, **fixed six-digit fraction** (`…SS.ffffffZ`) |

No risk score, peak probability, or clinical narrative dump. `createdAt` is
locked onto the publication journal with the recipient plan so retries reuse
the same payload (string DESC order matches time order).

### Intended caretaker list query

```text
collection('relationships').doc(linkId).collection('emergencyAlerts')
  .orderBy('createdAt', 'desc')
  .limit(20)
```

List authorization is **relationship-path-scoped** (bound caretaker + limit).
It does **not** re-check resource payload fields (that would break this query).
Payload integrity for listed documents is the **trusted publisher's**
responsibility; `get` still verifies path/payload binding.

## Recipient lock

Eligibility (evaluated once, then locked on the publication journal):

- Active Patient profile
- Active Caretaker profile
- `patientLinkState.phase` in `{linked, pending_unlink}`
- `activeLinkId` / `activeCaretakerId` consistent with an **active** relationship

If none eligible → journal status `skipped_no_eligible_caretaker` (explicit skip).

`PublicationJournalStore` treats locked `alert_publication_status` /
`alert_link_id` / `alert_caretaker_id` / `alert_created_at` as **immutable**.
Conflicting same-phase saves are rejected without mutating the stored record.
Unknown statuses, incomplete `created` bindings, invalid flag types (including
string `"false"`), and contradictory `alerts_published` states fail closed on
create/save before mutation.

Retries **must not** retarget a locked skip/create to a newly linked caretaker
or revive an old emergency after relinking.

## Recovery vs clinical workflow

Alert publication runs **after** journal `completed` and client projections.
It is **not** part of mandatory clinical resume:

| Path | Behavior |
|---|---|
| `_resume_outstanding` / arm | Clinical journals + projections only |
| Completing **this** fall | Projections then this fall's alert |
| `retry_pending_alerts_for_patient` | Best-effort alert sweep (worker uses this) |

One fall's persistent alert write failure must not block another fall's arm,
command, timeout, or clinical completion. Alert failures remain observable
(exceptions / worker `phase: 'alert'` errors) and retryable. Recovery must
produce exactly one alert per eligible fall without duplicate clinical/risk
writes.

Flags on `PublicationJournal`:

| Field | Role |
|---|---|
| `projections_published` | Clinical client projections |
| `alerts_published` | Alert path finished (create or terminal skip) |
| `alert_publication_status` | `created` \| `skipped_non_emergency` \| `skipped_no_eligible_caretaker` |
| `alert_link_id` / `alert_caretaker_id` | Locked recipient (when created) |
| `alert_created_at` | Locked operational `createdAt` (when created) |

## Authorization

Only the bound active caretaker with **currently valid access to that exact
`linkId`** may `get` / list. For existing gets: payload `patientId` must match
the relationship's `patientId`, and `alertId` / `fallDocumentId` must equal the
document path id. Authorized missing-document get remains allowed.

Pending unlink retains access. Approved unlink uses patientLinkState phase
`free` (not a fictional `unlinked`). Ended/replaced relationships,
inactive/missing/wrong-role profiles, and inconsistent state deny. A new
relationship — even to the same caretaker — does **not** restore access to
alerts under the old `linkId`. All client alert writes are denied.

## Stage 2 client (Flutter inbox)

Read-only caretaker **latest-20** inbox for one selected linked patient:

- Gate: `--dart-define=EFRPS_EMERGENCY_ALERT_INBOX=true` (default off)
- Injected Firestore service only (`main_emulator.dart`); no mock fallback
- Ready Caretaker + server-confirmed access to the exact relationship
- Patient self-access never authorizes the inbox
- Server-confirmed observations only; cache/pending hide content and open actions
- Subscription token invalidation on access loss / error / done / dispose
- Incident detail pinned to validated viewer/patient/link/fall; open routes do
  not adopt a new relationship grant
- Manual demo: `backend/CARETAKER_EMERGENCY_ALERT_INBOX_DEMO.md`
  (ports **8250 / 9250 / 5255**)

### Emulator startup shell (`main_emulator.dart`)

Immediate **connecting** shell paints on the first Flutter frame. Bootstrap
(Auth/Firestore bind, LOCAL Auth persistence) runs after that frame with stage
diagnostics and per-stage timeouts. Auth/session controllers are created only
after successful bootstrap — never during the shell. A hung pre-`runApp` await
previously could leave a silent white screen; this shell makes progress and
timeouts visible. The original stall’s underlying SDK/browser cause is **not**
claimed here.

## Limitations (unchanged)

- Emulator-only; not production or multi-host delivery
- Inbox default-off; latest-20 view (not complete history)
- No FCM / SMS / email / acknowledgment / unread counts / delivery claims
- No production or hardware validation
- Fall-response processor still uses a per-patient local operation lock

## Automated evidence

Keep separate from user-reported manual UI checks.

From `backend/` (isolated ports; leave **8230/9230/5230** untouched):

```bash
npm run test:caretaker-emergency-alerts
npm run test:caretaker-emergency-alerts-emulator   # Firestore :8240
npm run test:caretaker-emergency-alerts-rules
npm run test:fall-response
```

| Category | What it proves |
|---|---|
| Python in-memory | Emergencies, skip, isolation under alert-write faults, journal immutability / flag-type rejection, createdAt ordering, worker sweep |
| Emulator publisher (:8240) | Trusted processor writes on real Firestore emulator |
| SDK rules | Get/list auth matrix (free-phase unlink, relink, payload/path mismatch, limits) |
| Flutter suite | Inbox parser/controller/widget regressions + full suite after final inputs |
| Flutter analyze | No issues on affected libraries |

In-memory fault injection is **not** a substitute for the isolated emulator
publisher/auth suites.

## USER-REPORTED manual evidence (2026-10-16)

Separate from automated checks. User-performed on the localhost:5255 /
Auth 9250 / Firestore 8250 stack after the startup-shell fix. **Not** automated
browser evidence.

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
| Connecting shell → bootstrap → login reached | Pass (user-observed) |

## Still out of scope

Push/SMS/email, acknowledgment UX, multi-host workers, live Firebase,
production/hardware validation.
