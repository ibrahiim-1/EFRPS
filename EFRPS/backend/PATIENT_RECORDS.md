# Patient clinical records (contract)

Spark-compatible Firestore contract for Activity history, Risk assessment, and
Emergency Incident Log. Source of truth for `firestore.rules` under
`patients/{patientId}/…`. Record **read** rules and the `activitySegments`
composite are **live** on `efrps-development-35b58` / `(default)` as of
ruleset `9d006239-fd9f-49f2-9f40-b04c8163f953` (see `README.md`). Authenticated
Flutter read screens are in scope. **Client writes remain denied.** An
emulator-only privileged publication path exists under `ai/runtime/records/`
(see `ai/runtime/RECORDS_PUBLICATION.md`); it is **not** a deployed ingestion
service and must not target live projects.

Emulator rules tests prove **authorization only**. They do not prove model
inference, scoring correctness, or populated live clinical data.

## Paths

| Path | Purpose |
|---|---|
| `patients/{patientId}/activityWindows/{windowId}` | One **finalized** reporting interval |
| `patients/{patientId}/activitySegments/{segmentId}` | One activity segment (belongs to a window) |
| `patients/{patientId}/riskSnapshots/{snapshotId}` | One computed risk **display** snapshot |
| `patients/{patientId}/fallEvents/{eventId}` | One fall / incident event |
| `patients/{patientId}/fallResponseCommands/{commandId}` | Patient response **command** (not a clinical record) |
| `patients/{patientId}/fallResponseDecisions/{fallDocumentId}` | Trusted processor **admission/decision gate** (client R/W denied) |

`patientId` in the path is the Auth UID of the patient and is the
**authorization subject**. Payload field `patientId` must equal the path id.
Future adapters/writers must reject mismatches before write; rules currently
deny all **clinical-record** client writes and, on **get** of an existing
clinical document, require `resource.data.patientId == patientId`.

### Fall response commands (Stage 1)

Create-only channel for an **active Patient** to submit `IM_OK` or
`CALL_FOR_HELP` against their own existing `POSSIBLE_FALL` document. Runtime
`PFE_*` alone is insufficient — `fallDocumentId` must be the durable Firestore
fall document id. `NO_RESPONSE` is processor-generated only and is not a client
action.

Exact create fields: `schemaVersion` (1), `commandId` (== path id),
`patientId` (== Auth UID), `fallDocumentId`, `action` (`IM_OK`|`CALL_FOR_HELP`),
`submittedAt` (== server `request.time`). Create is allowed only while admission
is open (no `fallResponseDecisions/{fallDocumentId}` document). Update and
delete are denied. Other patients, caretakers, and unauthenticated clients
cannot create or read these commands. Processing outcomes are not forged by
clients; see `ai/runtime/FALL_RESPONSE.md`.

**List** authorization is path + access context + bounded `limit` only. That
does **not** prevent downloading a misfiled payload under the correct path.
Adapter validation cannot replace correct privileged-writer routing.

There is no client-readable `patients/{patientId}` parent document.

Demo assets under `frontend/assets/demo/` and
`ai/evaluation/DecisionEngine/` use synthetic clinical ids such as
`EFRPS_DEMO_PATIENT_001`. Those are **not** Firebase Auth UIDs and must never
be relabeled as live patient accounts. Stage-0 harness fixtures use separate
synthetic Auth UIDs and contract-shaped payloads.

## Schema version

Every record document includes `schemaVersion: 1` (integer). Unknown versions
must be treated as unreadable by future clients (malformed), not silently
upgraded.

## Field mapping (Firestore ↔ runtime ↔ Flutter)

### Naming convention

| Layer | Style |
|---|---|
| Firestore document **envelope** (auth, identity, path keys) | camelCase |
| Nested **clinical payload** copied from `calculate_risk` / activity / fall runtime JSON | preserve runtime **snake_case** keys inside nested maps (`risk`, `mobility_inputs`, `components`, …) |
| Flutter domain models | camelCase properties parsed from runtime JSON today; future adapters map envelope + nested payload explicitly |

Intentional conversions (envelope only):

| Runtime / demo JSON | Firestore envelope | Flutter (today / intended) |
|---|---|---|
| `patient_id` (clinical demo id) | `patientId` (**Auth UID**, not demo id) | `patientId` |
| `calculated_at` | `calculatedAt` | `calculatedAt` |
| `interval.start_time` / `end_time` | `intervalStart` / `intervalEnd` | `intervalStart` / `intervalEnd` |
| segment `start_time` / `end_time` | `startTime` / `endTime` | `startTime` / `endTime` |
| `event_id` | `sourceRecordKey` (+ optional `runtimeEventId` string) | `eventId` (display/runtime key) |
| `started_at` / `resolved_at` | `startedAt` / `resolvedAt` | `startedAt` / `resolvedAt` |
| `confirmation_result` | `confirmationResult` | `confirmationResult` |
| `peak_fall_probability` | `peakFallProbability` (optional provenance) | validated, often not kept |
| `positive_window_count` | `positiveWindowCount` (optional provenance) | validated, often not kept |

Nested `risk.*`, `mobility_inputs.*`, and component keys keep runtime snake_case
(`raw_score`, `final_score`, `risk_level`, `recent_serious_fall_event`,
`persistent_shuffling`, `possible_fall_frequency`, `mobility_decline`,
`safety_overrides`, `reasons`, `available`, …).

### Risk snapshot shape (display projection)

Not a Python `export_state()` restore blob. Grounded in
`EFRPSPatientDecisionEngine.calculate_risk` / Step 3D snapshot shape.

Envelope: `schemaVersion`, `patientId`, `snapshotId`, `sourceNamespace`,
`sourceRecordKey`, `calculatedAt`, optional `receivedAt`.

Nested (snake_case, as runtime):

- `risk.raw_score`, `risk.final_score`, `risk.risk_level` (`LOW`\|`MODERATE`\|`HIGH`)
- `risk.components.recent_serious_fall_event` — `points`, `maximum`, …
- `risk.components.persistent_shuffling` — includes `available` / `ratio`
- `risk.components.possible_fall_frequency`
- `risk.components.mobility_decline` — includes `available` / `decline_ratio`
- `risk.safety_overrides` — string codes (e.g. `TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80`)
- `risk.reasons` — supplied explanation strings (preserve; do not re-score)
- `mobility_inputs` — baseline / current-day fields from runtime
- optional provenance: `shuffling_inputs`, `total_fall_events`

Unavailable components use `available: false` and null ratios where the engine
does; do not invent gait/balance factors.

### Activity codes

Uppercase runtime set only: `WALKING`, `WALKING_UPSTAIRS`,
`WALKING_DOWNSTAIRS`, `SITTING`, `STANDING`, `LAYING`, `SHUFFLING`.

### Fall / incident codes

- Status: `POSSIBLE_FALL`, `DISMISSED`, `EMERGENCY_USER_REQUESTED`,
  `EMERGENCY_NO_RESPONSE`
- Confirmation: `IM_OK`, `CALL_FOR_HELP`, `NO_RESPONSE`
- Runtime event ids are **strings** (e.g. `PFE_0001`), not integers

## Timestamps

| Field | Meaning |
|---|---|
| Occurrence times (`intervalStart`, `intervalEnd`, `startTime`, `endTime`, `startedAt`, `resolvedAt`, `calculatedAt`) | **Naive** monitoring-clock strings. Canonical form: `YYYY-MM-DDTHH:mm:ss` (optional fractional seconds up to microsecond precision, matching Python `datetime`), **no** timezone offset. Preserve the original string as stored; when converting to `DateTime`, retain millisecond/microsecond fractions. **Do not** invent UTC offsets. |
| `receivedAt` (optional, server timestamp) | Firestore **receipt** time only. Never occurrence time. |

**Single-clock sorting:** Lexicographic order on canonical naive strings is valid
only under the assumption that all compared values come from the **same**
patient monitoring clock / decision-layer clock family. Naive timestamps do
**not** establish chronology across unknown clock domains or devices.

## Durable record identity

Runtime counters (e.g. PFE) **restart**. An install id that survives process
restarts is **not** enough if the counter resets inside that install.

**`sourceNamespace`** (emulator publication writer; see `ai/runtime/records/`) must include:

1. A durable install / store id, and
2. An **allocation epoch** that changes whenever the relevant runtime counter
   resets (new monitoring session allocation, counter wrap, or explicit reset).

Form (informative): `{installId}:{allocationEpoch}`
Example: `install_7f3a:epoch_20260910T090000`

**`sourceRecordKey`** — id unique within that namespace (e.g. runtime
`event_id` `PFE_0001`, or for segments a stable key such as
`startTime|endTime|activity`).

Firestore document id = deterministic encoding of
`(sourceNamespace, sourceRecordKey)`. Persist **both** fields on every record.

| Scenario | Result |
|---|---|
| Retry / resume of the same logical record | Same `sourceNamespace` + `sourceRecordKey` → **same** document id (idempotent overwrite/merge) |
| Two fresh runtime sessions each emit `PFE_0001` | Different allocation epochs → different namespaces → **different** document ids |
| Resolve an existing fall (status / confirmation / `resolvedAt` update) | Identity fields unchanged → **same** document id |

The same namespace pattern applies to `windowId`, `segmentId`, and
`snapshotId`. Stage 0 tests may use harness-chosen ids; production writers
must follow this mapping.

## Activity windows and complete segment retrieval

**First reader contract: finalized, immutable windows only.**

Readers ignore (or treat as unavailable) windows that are not marked
finalized. After publication, `segmentCount`, interval bounds, and membership
do not change. Open/in-progress windows are out of scope for Stage-0 readers.

**`windowId` semantics:** The Firestore document ID of an activity window
**is** the canonical `windowId`. The same value is the segment foreign key
(`activitySegments.*.windowId`). Readers reject windows whose payload
`windowId` does not equal the document ID. Runtime / session identity stays in
`sourceRecordKey` (+ `sourceNamespace`); it is not interchangeable with
`windowId`.

**Window payload (minimum):**

- `patientId`, `schemaVersion`, `finalized: true`
- `windowId` — **must equal** the Firestore document ID
- `intervalStart`, `intervalEnd` (canonical naive strings; calendar/clock
  components validated; no invented timezone)
- `segmentCount` — integer `0 … 499` inclusive (enforced at parse and assembly)
- `sourceNamespace`, `sourceRecordKey` (when written by a real writer)
- optional `source` (e.g. `EFRPS_DECISION_LAYER`)

**Segment cap:** at most **499** segments per window. Rules list max remains
**500** so readers can request `segmentCount + 1`.

**Completeness algorithm (UI/adapters):**

1. Load the window. Require `finalized == true` and
   `0 <= segmentCount <= 499`. Otherwise → unavailable (no totals / gaps).
2. Query segments: `where windowId == W`, `orderBy startTime asc`,
   `limit == segmentCount + 1` (hence `limit <= 500`).
3. Accept coverage **only** when the result contains **exactly**
   `segmentCount` documents that are pairwise unique by **document id** and by
   **`(sourceNamespace, sourceRecordKey)`** (duplicate logical identity with
   different document ids is rejected; the same runtime key in different
   namespaces is allowed) and each is valid for the window (supported uppercase
   activity, canonical timestamps, `startTime`/`endTime` within
   `[intervalStart, intervalEnd]`, matching `patientId` / `windowId`, no
   overlaps per reader policy). Summary `patientId` / `windowId` must match
   the requested assembly scope.
4. If the query returns `segmentCount + 1` rows → unexpected extra →
   incomplete / error. If fewer than `segmentCount` → incomplete / error.
5. Zero-count windows: `segmentCount == 0`, fetch `limit == 1`, expect
   **zero** rows. A **valid finalized zero-segment window is complete**:
   recorded time is zero and the interval is entirely unrecorded (same as
   `ActivityHistoryRecord.timeline` with no segments). This is **not** a
   missing or incomplete window, and must not be inferred as an activity or
   healthy state.
6. Missing, extra, overlapping, out-of-window, unsupported activity, duplicate,
   or oversized (`segmentCount > 499`) results **must not** produce coverage
   totals or inferred recording gaps.

Browse queries (`orderBy startTime desc limit N` across a patient) must not
drive window gap/coverage math.

**Publication:** the emulator-only publisher writes each bounded window and its
segments atomically (`segmentCount <= 499`; oversized input rejected, never
truncated). Larger future windows may be split by writers so each published
window stays within the cap. Live/production ingestion remains out of scope.

## Risk snapshots (display projections)

Preserve unavailable components, baseline / `mobility_inputs`,
`safety_overrides`, and supplied `reasons`. Do not re-score in the client.

## Fall events

One document per durable identity. Resolving a fall updates status fields
only; it does not allocate a new document id.

## Authentication vs model authenticity

Auth proves the signed-in **account** may access paths under rules. It does
**not** prove that activity/risk/fall payloads were produced by the on-device
model. Client writes remain denied.

## Access (rules)

**Allow read** when:

- Active Patient (`users/{uid}` role patient, status active) reading own
  `patients/{uid}/…`, or
- Active Caretaker reading `patients/{patientId}/…` only if:
  - Caretaker `users/{uid}` exists and is active caretaker
  - Patient account exists and is active patient
  - `patientLinkState/{patientId}` exists with
    `patientId` **equal to the path id**,
    `activeCaretakerId == auth.uid`,
    phase `linked` or `pending_unlink`,
    and required link fields present
  - `activeLinkId` points to `relationships/{linkId}` with `status == active`,
    matching `patientId`, `caretakerId`, and `linkId == activeLinkId`

**Deny** pending/rejected links, approved unlink / ended or replaced
relationships, inactive/missing accounts (including patient becoming inactive
or disappearing while a link doc still looks active), missing caretaker
profile, missing/inconsistent required state or relationship fields,
unrelated users, and **all** client create/update/delete on record
collections.

Private `users/{uid}` access is unchanged (owner get only).

**Missing document get:** path/`patientId` access context only (no
`resource.data`). **Existing get:** payload `patientId` must match path.

**List:** path + access + explicit `limit` within max. Misfiled payloads under
an authorized path remain a writer-routing problem.

## Query shapes and limits (rules-enforced)

| Collection | Shape | Max `limit` |
|---|---|---|
| `activityWindows` | `orderBy intervalStart desc` | 20 |
| `activitySegments` | `where windowId == W` + `orderBy startTime asc` (complete window; use `segmentCount+1`) | 500 |
| `activitySegments` | `orderBy startTime desc` (browse only) | 500 |
| `riskSnapshots` | `orderBy calculatedAt desc` | 5 (UI uses 1) |
| `fallEvents` | `orderBy startedAt desc` | 20 |

Missing `limit` or `limit` above the max is denied for every record collection.
Pagination cursors are bound to one `patientId` + collection scope and must not
be reused across patients or query scopes.

## Indexes

Single-field sorts use automatic single-field indexes — **not** declared as
composites.

**Composite required** (live on `efrps-development-35b58` after 2026-10-09
records deploy; index `CICAgJiHgokK`, state **READY**):

| Collection group | Fields | Why |
|---|---|---|
| `activitySegments` | `windowId` ASC, `startTime` ASC | Complete-window segment query |

Window and fall pages use single-field sorts (`intervalStart` / `startedAt`)
plus `startAfterDocument` cursors for equal-timestamp stability — no extra
composites. See `README.md` for ruleset id, backups, and verification surfaces.

## Caretaker viewing (later UI; documented now)

One patient at a time. Require server-confirmed Ready session and confirmed
link/access before showing records. On unverified or revoked access, hide
content and invalidate in-flight callbacks.

Do **not** promise instantaneous revocation across devices or per-patient
disk-cache erasure.

## Client writes

All client writes to record collections are **denied**. Emulator tests may seed
via the rules-disabled harness or consume Python-projected shared fixtures,
always with synthetic Auth UIDs. Never copy demonstration fixtures into real
Auth accounts or claim demo clinical ids are Auth subjects.

Privileged publication for local emulator demos is documented in
`ai/runtime/RECORDS_PUBLICATION.md` and fails closed unless an explicit local
emulator endpoint and allowed demo project are supplied.
