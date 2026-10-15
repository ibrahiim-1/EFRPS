# Patient-record projection and emulator-only publication

Converts canonical `EFRPSPatientDecisionEngine` outputs into schemaVersion 1
Firestore document projections and publishes them through a small storage
interface. **Not** a deployed ingestion service.

## Scope

| In scope | Out of scope |
|---|---|
| Pure Python projection (transport-independent) | Trained models / preprocessing / scoring changes |
| Durable `sourceNamespace` + `sourceRecordKey` identities | Live / production Firestore writes |
| Patient-bound allocation + restart-safe replay bundles | Client record writes (still denied by rules) |
| Emulator-only publication adapter (fail closed) | Notifications, hardware, billing |
| Shared fixtures for Flutter parsers | Populated live UI proof |

Account authorization (active Patient profile / Security Rules) proves path
access only. It does **not** prove model authenticity.

## Executable local replay

From `EFRPS/` with the Firestore emulator running (or via
`npm run test:publication-emulator` in `backend/`):

```bash
# Seed an active Patient profile in the emulator first (harness), then:

python -m ai.runtime.records replay \
  --patient-id emu_patient_replay_001 \
  --project-id demo-efrps-accounts \
  --emulator-host 127.0.0.1:8080 \
  --state-dir ai/evaluation/RecordPublication/replay_state \
  --scenario demo
```

Behavior:

1. Open/resume `AllocationStore` (patient/install/epoch binding).
2. Project records **or** reload a previously persisted `ReplayBundle`.
3. Persist the replay bundle first, then matching allocation, **before** any
   publication writes. Resume rejects allocation/bundle/request mismatches
   (patient, install, epoch, or record `sourceNamespace`) instead of silently
   continuing.
4. `publish_replay_bundle` validates **every** window/fall/risk entry (deep
   copy) before the first write — an invalid later risk cannot leave partial
   window/segment documents.
5. Resume after restart / lost commit response reuses the same document IDs
   and risk `seq_` keys (does **not** reproject a risk with a new sequence).

`--fresh-allocation` mints a new epoch (new monitoring session). Ordinary
retries omit that flag. A crash between bundle and allocation persistence
leaves a detectable mismatch that resume refuses.

Recorded IMU replay (real TFLite, isolated emulator :8210) is a separate
command; see `SENSOR_REPLAY.md`. The sensor-replay command rejects reserved
manual-stack ports 8080/9099/8200/9200 before seeding or publication. Seeded
`emu_patient_sensor_replay_001` (walking) and
`emu_patient_sensor_replay_fall_001` (training fall) are harness Firestore
users documents only — not Firebase Auth accounts. Catalogs use distinct
patient, install, and state identities.

```bash
python -m ai.runtime.records sensor-replay \
  --catalog walking_adl \
  --patient-id emu_patient_sensor_replay_001 \
  --project-id demo-efrps-accounts \
  --emulator-host 127.0.0.1:8210 \
  --state-dir ai/evaluation/SensorReplay/replay_state \
  --install-id install_sensor_replay_1 \
  --seed-profile

python -m ai.runtime.records sensor-replay \
  --catalog fall_train \
  --emulator-host 127.0.0.1:8210 \
  --seed-profile
```

### Generated / state paths

| Path | Purpose |
|---|---|
| `frontend/test/support/shared_record_fixtures/projected_records_schema_v1.json` | Shared projector fixtures |
| `ai/evaluation/RecordPublication/projected_records_schema_v1.json` | Python mirror |
| `ai/evaluation/RecordPublication/replay_state/` | Allocation + replay bundle for local resume |

## Destination validation (fail closed)

`require_emulator_destination` parses the endpoint as a URL and requires:

- Scheme `http` only (or bare `host:port`, which is treated as `http://`)
- Exact loopback hostname: `localhost`, `127.0.0.1`, or `::1`
- Explicit port in `1..65535`
- No userinfo, path, query, or fragment

Rejected examples: `localhost.example.invalid:8080`,
`example.invalid/localhost`, `127.0.0.1@other.invalid:8080`, missing port,
HTTPS, production project ids outside the demo allowlist
(`demo-efrps-accounts`, `demo-efrps-records`).

`EmulatorFirestoreStorage` disables proxies and refuses HTTP redirects so
traffic cannot leave the validated local netloc. Emulator privileged access
uses bearer `owner` only — never Application Default / cloud credentials.

## Publication guarantees

- Deep-copied boundary validation against `PATIENT_RECORDS.md` / Flutter readers
  (schema/numeric types, identities, activities, intervals, risk structure,
  fall status/confirmation consistency). Mutable projector dicts are not trusted.
- Risk/mobility numerics must be finite when present (`decline_ratio`, `ratio`,
  and other optional numeric fields). Root-level canonical `mobility_inputs`
  (engine placement alongside `risk`, not nested under it) is type-checked
  against the Flutter parser contract: finite numbers, bools, ints, and string
  lists; numeric strings and non-finite values are rejected. Legitimate
  `available=false` / `null` unavailable values are preserved. Non-finite JSON
  is also rejected at replay persistence (`allow_nan=False`).
- `publish_document` rejects standalone `activityWindows` / `activitySegments`
  (must use `publish_window`).
- Executable path **requires** `profile_lookup` for an active Patient.
  `create_test_harness_publisher` is the only identified bypass for unit tests.
- `publish_many` and `publish_replay_bundle` validate **every** item before the
  first write.
- Creates/updates use server `currentDocument` preconditions (exists=false or
  `updateTime` from the validated read). Concurrent conflicts raise clearly.
- Identical retries (including after a labeled lost-response fault) are safe
  no-ops when the stored document matches.
- Delayed `POSSIBLE_FALL` cannot overwrite a resolved fall; competing finals
  are rejected; same resolution replay is safe.
- Window + segments commit atomically; oversized input (`>499`) is rejected;
  zero-segment windows are valid complete unrecorded intervals.
- Duplicate segment members in a bundle fail before write (no count/storage skew).
- **Local fault injection** (`fail_before_commit`, `lose_commit_response`) proves
  client-side labeled faults before or after HTTP; it does **not** prove
  emulator atomicity.
- **Server-rejected atomic commits** are proven separately: a multi-document
  `documents:commit` with one deliberately unsatisfied `currentDocument`
  precondition must reach the emulator and leave previously absent
  window/segment members unwritten.

## Verification surfaces (do not conflate)

| Surface | Command | What it proves |
|---|---|---|
| Python projection | `python -m ai.verification.verify_record_projection` | Engine → docs, identity |
| Python publication harness | `python -m ai.verification.verify_record_publication` | Destination parsing, API guards, replay prevalidation, binding consistency, finite numerics |
| Python emulator adapter | `cd backend && npm run test:publication-emulator` | Real `EmulatorFirestoreStorage` writes under emulator (concurrency, atomic reject, profile gates). The npm script runs `node scripts/run_publication_emulator_python.mjs`, which sets cwd to the EFRPS package root so `python -m ai...` resolves without `PYTHONPATH` (safe with spaces/`#` in the path). |
| Fixture-seeded rules | `patient_records_publication_rules.test.js` (via `npm run test:rules`) | Auth matrix against **harness-seeded** shared projector JSON (rules disabled for seeding) |
| Adapter-written rules | `patient_records_adapter_auth.test.js` (via `npm run test:rules`) | Auth matrix against documents **written by the Python publisher** (users/relationships only seeded by harness) |
| Full rules suite | `cd backend && npm run test:rules` | All of the above JS surfaces |
| Flutter shared fixtures | `flutter test test/shared_record_fixture_parsing_test.dart` | Parser/assembly of projector JSON |
| Recorded-sensor replay wiring | `python -m ai.verification.verify_sensor_replay` | SisFall conversion, catalog metadata selection, bound resume evidence, catalog-identity mismatch, real/mock mismatch, profile non-mutation, reserved ports, real TFLite on the walking clip |
| Isolated recorded-sensor emulator | `cd backend && npm run test:sensor-replay-emulator` | Two independent disposable Firestore :8210 invocations, each first-publish + resume on fresh temp state. Harness users document only; not Auth/login UI |
| Isolated recorded-fall emulator | `cd backend && npm run test:sensor-replay-fall-emulator` | One disposable Firestore :8210 first-publish + resume of the catalogued training fall. Latest run: 3000 samples, 29 SisFall inferences (all positive), one `POSSIBLE_FALL`, window/fall/risk publication, resume 3 no-ops. Not temporal onset accuracy. Risk `LOW`/0 is the existing unresolved-event and unavailable-activity result |
| Authenticated recorded-fall demo | `backend/RECORDED_FALL_AUTH_DEMO.md` | Persistent Auth 9210 + Firestore 8210 + `main_emulator.dart` on 5210. Same publisher/rules/screens; Patient Auth UID owns the published fall records. Automated Auth-demo checks **7/7** (reused). User-reported manual passes on **2026-10-12** are listed separately in that doc |
| Fall-response Stage 1 | `ai/runtime/FALL_RESPONSE.md` | Patient `fallResponseCommands` + trusted emulator processor (`IM_OK` / `CALL_FOR_HELP` / timeout `NO_RESPONSE`). Clinical client writes remain denied. Isolated processor E2E on Firestore :8220 |
| Caretaker emergency alerts Stage 1–2 | `ai/runtime/CARETAKER_EMERGENCY_ALERTS.md` | Durable alerts under `relationships/{linkId}/emergencyAlerts/{fallDocumentId}` after emergency finals only. Stage 2 default-off Flutter latest-20 inbox + isolated demo :8250/:9250/:5255. No FCM/SMS/email/ack |
| Fall-response Stage 2 UI demo | `backend/FALL_RESPONSE_UI_DEMO.md` | Persistent Auth **9230** + Firestore **8230** + `main_emulator.dart` on **localhost:5230**, worker + projections. Auth refresh uses real localhost origin (debug web). Automated UI/auth verifies are separate; USER-REPORTED manual passes on **2026-10-15** are listed in that doc |

Synthetic decision-engine replay does **not** prove sensor inference or
populated live clinical UI. Recorded-sensor replay proves the existing live
pipeline on catalogued SisFall training recordings; it does **not** prove
model accuracy, clinical validity, hardware validity, or a populated UI
until a user inspects that isolated emulator.

## Remaining limitations

- No production ingestion service or live project writes.
- Automatic recovery from torn allocation/bundle files is intentionally refused
  when safe reconciliation cannot be proved; operators must clear or repair
  local replay state explicitly.
- Labeled lost-response / fail-before-commit fault injection is test-only and
  is separate evidence from server-rejected multi-document commits
  (`storage.lose_commit_response`, `storage.fail_before_commit` vs emulator
  `currentDocument` precondition failures).
