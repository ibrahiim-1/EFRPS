/**
 * Patient records security rules — Stage 0 foundation (authorization only).
 *
 * These tests prove Firestore Security Rules allow/deny paths for synthetic
 * Auth UIDs and harness-seeded documents. They do NOT prove model inference,
 * scoring correctness, or Flutter parsing of clinical payloads.
 *
 * Fixtures are contract-shaped (uppercase activities; Step-3D-like risk /
 * fall fields) but use synthetic Auth patientIds — never demo clinical ids
 * such as EFRPS_DEMO_PATIENT_001.
 *
 * Seeds via withSecurityRulesDisabled only. Client record writes stay denied.
 * assertAuthDenied fails on evaluation-limit / unsafe field-access errors.
 */

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, afterEach, before, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  limit,
  orderBy,
  query,
  setDoc,
  startAfter,
  updateDoc,
  where,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

const PATIENT = 'patient_uid_1';
const PATIENT_B = 'patient_uid_2';
const CARETAKER = 'caretaker_uid_1';
const CARETAKER_B = 'caretaker_uid_2';
const OTHER = 'other_uid_1';
const INACTIVE_PATIENT = 'inactive_patient_uid';
const INACTIVE_CARETAKER = 'inactive_caretaker_uid';

const LINK_ID = 'rel_records_1';
const LINK_ID_B = 'rel_records_2';

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

/**
 * Fail the test if a denial is caused by Rules evaluation/expression limits
 * or unsafe field access, rather than an intentional authorization check.
 */
async function assertAuthDenied(promise) {
  let error;
  try {
    await promise;
  } catch (e) {
    error = e;
  }
  assert.ok(error, 'expected operation to be denied');
  const msg = String(error?.message || error);
  const code = String(error?.code || '');
  if (
    /maximum of \d+ expressions|expressions to evaluate has been reached|evaluation exceeded|expression limit|resource exhausted/i.test(
      msg,
    )
  ) {
    assert.fail(`evaluation-limit failure (not auth denial): ${msg}`);
  }
  if (/Null value error|Property \w+ is undefined on object/i.test(msg)) {
    assert.fail(`rules evaluation error (not clean auth denial): ${msg}`);
  }
  const intentional =
    /permission-denied|PERMISSION_DENIED/i.test(code) ||
    /permission-denied|PERMISSION_DENIED|false for '/i.test(msg);
  assert.ok(intentional, `expected intentional auth denial, got: ${msg}`);
}

async function seedUser(uid, role, email, displayName, status = 'active') {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', uid), {
      displayName,
      email,
      role,
      status,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

async function seedDirectory(uid, displayName, status = 'active') {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'caretakerDirectory', uid), {
      caretakerId: uid,
      displayName,
      nameKey: displayName.trim().toLowerCase(),
      disambiguator: uid.slice(-4).toUpperCase(),
      status,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

async function seedLinkedState({
  patientId = PATIENT,
  caretakerId = CARETAKER,
  linkId = LINK_ID,
  phase = 'linked',
  relationshipStatus = 'active',
  caretakerName = 'Casey Caretaker',
} = {}) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', linkId), {
      linkId,
      patientId,
      caretakerId,
      sourceLinkRequestId: `lr_${linkId}`,
      status: relationshipStatus,
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: caretakerName,
      establishedAt: new Date(),
      endedAt: relationshipStatus === 'active' ? null : new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', patientId), {
      patientId,
      phase,
      pendingLinkRequestId: null,
      activeLinkId: phase === 'free' ? null : linkId,
      activeCaretakerId: phase === 'free' ? null : caretakerId,
      pendingUnlinkRequestId:
        phase === 'pending_unlink' ? `ul_${linkId}` : null,
      updatedAt: new Date(),
    });
  });
}

async function seedPendingLinkState(requestId = 'lr_pending_1') {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'linkRequests', requestId), {
      requestId,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'pending',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: new Date(),
      resolvedAt: null,
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'pending_link',
      pendingLinkRequestId: requestId,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
}

async function seedBaseAccounts() {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Alex Patient');
  await seedUser(PATIENT_B, 'patient', 'patientb@example.com', 'Blake Patient');
  await seedUser(CARETAKER, 'caretaker', 'caretaker@example.com', 'Casey Caretaker');
  await seedUser(CARETAKER_B, 'caretaker', 'caretakerb@example.com', 'Blake Caretaker');
  await seedUser(OTHER, 'patient', 'other@example.com', 'Other User');
  await seedUser(
    INACTIVE_PATIENT,
    'patient',
    'inactivep@example.com',
    'Inactive Patient',
    'inactive',
  );
  await seedUser(
    INACTIVE_CARETAKER,
    'caretaker',
    'inactivec@example.com',
    'Inactive Caretaker',
    'inactive',
  );
  await seedDirectory(CARETAKER, 'Casey Caretaker');
  await seedDirectory(CARETAKER_B, 'Blake Caretaker');
  await seedDirectory(INACTIVE_CARETAKER, 'Inactive Caretaker', 'inactive');
}

/** Synthetic install+epoch namespace (not a live writer). */
const SOURCE_NS = 'install_test7f3a:epoch_20260315T100000';

/**
 * Contract-valid synthetic fixtures grounded in runtime / Step 3D shapes.
 * patientId is always a synthetic Auth UID — never EFRPS_DEMO_PATIENT_001.
 */
const SAMPLE_WINDOW = {
  schemaVersion: 1,
  windowId: 'win_1',
  patientId: PATIENT,
  sourceNamespace: SOURCE_NS,
  sourceRecordKey: 'win|2026-03-15T10:00:00|2026-03-15T10:05:00',
  finalized: true,
  intervalStart: '2026-03-15T10:00:00',
  intervalEnd: '2026-03-15T10:05:00',
  segmentCount: 2,
  source: 'EFRPS_DECISION_LAYER',
  createdAt: new Date(),
};

const SAMPLE_SEGMENT_A = {
  schemaVersion: 1,
  segmentId: 'seg_1',
  windowId: 'win_1',
  patientId: PATIENT,
  sourceNamespace: SOURCE_NS,
  sourceRecordKey: '2026-03-15T10:00:00|2026-03-15T10:02:30|STANDING',
  startTime: '2026-03-15T10:00:00',
  endTime: '2026-03-15T10:02:30',
  activity: 'STANDING',
  source: 'EFRPS_DECISION_LAYER',
  createdAt: new Date(),
};

const SAMPLE_SEGMENT_B = {
  schemaVersion: 1,
  segmentId: 'seg_2',
  windowId: 'win_1',
  patientId: PATIENT,
  sourceNamespace: SOURCE_NS,
  sourceRecordKey: '2026-03-15T10:02:30|2026-03-15T10:05:00|WALKING',
  startTime: '2026-03-15T10:02:30',
  endTime: '2026-03-15T10:05:00',
  activity: 'WALKING',
  source: 'EFRPS_DECISION_LAYER',
  createdAt: new Date(),
};

/** Nested risk/mobility keep runtime snake_case; envelope is camelCase. */
const SAMPLE_RISK = {
  schemaVersion: 1,
  snapshotId: 'risk_1',
  patientId: PATIENT,
  sourceNamespace: SOURCE_NS,
  sourceRecordKey: 'risk|2026-03-15T10:05:00',
  calculatedAt: '2026-03-15T10:05:00',
  risk: {
    raw_score: 64,
    final_score: 80,
    risk_level: 'HIGH',
    components: {
      recent_serious_fall_event: {
        points: 40,
        maximum: 40,
        most_recent_age_hours: 0.08,
        serious_events_7d: 2,
      },
      persistent_shuffling: {
        points: 18,
        maximum: 25,
        ratio: 0.25,
        available: true,
      },
      possible_fall_frequency: {
        points: 6,
        maximum: 15,
        dismissed_events_24h: 2,
      },
      mobility_decline: {
        points: 0,
        maximum: 20,
        decline_ratio: null,
        available: false,
      },
    },
    safety_overrides: ['TWO_OR_MORE_SERIOUS_EVENTS_7D_MINIMUM_80'],
    reasons: [
      'A serious fall-related emergency occurred within the last 24 hours.',
      '2 dismissed Possible Fall Event(s) occurred within the last 24 hours.',
      'Persistent shuffling was observed during 25.0% of recent locomotion observations.',
      'Personal mobility-decline scoring is currently unavailable.',
    ],
  },
  mobility_inputs: {
    current_active_ratio: null,
    baseline_active_ratio: 0.49,
    valid_baseline_days: 7,
    current_day_valid: false,
    current_day_waking_hours: 0.0,
    baseline_available: true,
    baseline_days_used: [
      '2026-03-14',
      '2026-03-13',
      '2026-03-12',
      '2026-03-11',
      '2026-03-10',
      '2026-03-09',
      '2026-03-08',
    ],
  },
  shuffling_inputs: {
    locomotion_observations_24h: 100,
    persistent_shuffling_observations_24h: 25,
  },
  total_fall_events: 1,
  createdAt: new Date(),
};

const SAMPLE_FALL = {
  schemaVersion: 1,
  eventId: 'fall_pfe_0001',
  patientId: PATIENT,
  sourceNamespace: SOURCE_NS,
  sourceRecordKey: 'PFE_0001',
  runtimeEventId: 'PFE_0001',
  startedAt: '2026-03-15T10:04:12',
  resolvedAt: '2026-03-15T10:04:22',
  status: 'DISMISSED',
  confirmationResult: 'IM_OK',
  peakFallProbability: 0.71,
  positiveWindowCount: 2,
  createdAt: new Date(),
};

const FALL_DOC_ID = 'fall_pfe_0001';

async function seedRecords(patientId = PATIENT) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const window = { ...SAMPLE_WINDOW, patientId };
    const segA = { ...SAMPLE_SEGMENT_A, patientId };
    const segB = { ...SAMPLE_SEGMENT_B, patientId };
    const risk = { ...SAMPLE_RISK, patientId };
    const fall = { ...SAMPLE_FALL, patientId };
    await setDoc(doc(db, 'patients', patientId, 'activityWindows', 'win_1'), window);
    await setDoc(doc(db, 'patients', patientId, 'activitySegments', 'seg_1'), segA);
    await setDoc(doc(db, 'patients', patientId, 'activitySegments', 'seg_2'), segB);
    await setDoc(doc(db, 'patients', patientId, 'riskSnapshots', 'risk_1'), risk);
    await setDoc(doc(db, 'patients', patientId, 'fallEvents', FALL_DOC_ID), fall);
  });
}

function patientCtx(uid = PATIENT, email = 'patient@example.com') {
  return testEnv.authenticatedContext(uid, { email });
}

function caretakerCtx(uid = CARETAKER, email = 'caretaker@example.com') {
  return testEnv.authenticatedContext(uid, { email });
}

function otherCtx() {
  return testEnv.authenticatedContext(OTHER, { email: 'other@example.com' });
}

function unauthCtx() {
  return testEnv.unauthenticatedContext();
}

function windowRef(db, patientId = PATIENT, id = 'win_1') {
  return doc(db, 'patients', patientId, 'activityWindows', id);
}

function segmentRef(db, patientId = PATIENT, id = 'seg_1') {
  return doc(db, 'patients', patientId, 'activitySegments', id);
}

function riskRef(db, patientId = PATIENT, id = 'risk_1') {
  return doc(db, 'patients', patientId, 'riskSnapshots', id);
}

function fallRef(db, patientId = PATIENT, id = FALL_DOC_ID) {
  return doc(db, 'patients', patientId, 'fallEvents', id);
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: RULES,
      host: '127.0.0.1',
      port: 8080,
    },
  });
});

afterEach(async () => {
  await testEnv.clearFirestore();
});

after(async () => {
  await testEnv.cleanup();
});

// --- Authorized patient reads ---

test('records: patient get existing activityWindow', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  const snap = await assertSucceeds(getDoc(windowRef(db)));
  assert.equal(snap.exists(), true);
  assert.equal(snap.data().windowId, 'win_1');
});

test('records: patient get missing activityWindow (authorized miss)', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  const snap = await assertSucceeds(getDoc(windowRef(db, PATIENT, 'win_missing')));
  assert.equal(snap.exists(), false);
});

test('records: patient get existing and missing across all record collections', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  assert.equal((await assertSucceeds(getDoc(segmentRef(db)))).exists(), true);
  assert.equal(
    (await assertSucceeds(getDoc(segmentRef(db, PATIENT, 'seg_missing')))).exists(),
    false,
  );
  assert.equal((await assertSucceeds(getDoc(riskRef(db)))).exists(), true);
  assert.equal(
    (await assertSucceeds(getDoc(riskRef(db, PATIENT, 'risk_missing')))).exists(),
    false,
  );
  assert.equal((await assertSucceeds(getDoc(fallRef(db)))).exists(), true);
  assert.equal(
    (await assertSucceeds(getDoc(fallRef(db, PATIENT, 'fall_missing')))).exists(),
    false,
  );
});

test('records: patient bounded empty and populated activityWindows query', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  const populated = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
  assert.equal(populated.size, 1);

  await testEnv.withSecurityRulesDisabled(async (context) => {
    await deleteDoc(
      doc(context.firestore(), 'patients', PATIENT, 'activityWindows', 'win_1'),
    );
  });
  const empty = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
  assert.equal(empty.size, 0);
});

test('records: patient activitySegments query by windowId (compound shape)', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  const snap = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activitySegments'),
        where('windowId', '==', 'win_1'),
        orderBy('startTime', 'asc'),
        limit(500),
      ),
    ),
  );
  assert.equal(snap.size, 2);
  assert.equal(snap.docs[0].data().segmentId, 'seg_1');
  assert.equal(snap.docs[1].data().segmentId, 'seg_2');
});

test('records: patient riskSnapshots and fallEvents bounded queries', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  const risks = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'riskSnapshots'),
        orderBy('calculatedAt', 'desc'),
        limit(5),
      ),
    ),
  );
  assert.equal(risks.size, 1);
  const falls = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
  assert.equal(falls.size, 1);
});

test('records auth: missing limit denied for all four record collections', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activitySegments'),
        where('windowId', '==', 'win_1'),
        orderBy('startTime', 'asc'),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'riskSnapshots'),
        orderBy('calculatedAt', 'desc'),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
      ),
    ),
  );
});

test('records auth: over-limit denied for all four record collections', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(21),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activitySegments'),
        where('windowId', '==', 'win_1'),
        orderBy('startTime', 'asc'),
        limit(501),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'riskSnapshots'),
        orderBy('calculatedAt', 'desc'),
        limit(6),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(21),
      ),
    ),
  );
});

test('records auth: complete-window query uses segmentCount+1 bound', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = patientCtx().firestore();
  // Contract: fetch segmentCount+1 (here 3) within rules max 500.
  const snap = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activitySegments'),
        where('windowId', '==', 'win_1'),
        orderBy('startTime', 'asc'),
        limit(3),
      ),
    ),
  );
  assert.equal(snap.size, 2);
});

test('records auth: adapter pagination shapes use startAfterDocument', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'patients', PATIENT, 'fallEvents', 'fall_tie_a'), {
      ...SAMPLE_FALL,
      eventId: 'fall_tie_a',
      sourceNamespace: 'install_test7f3a:epoch_b',
      sourceRecordKey: 'PFE_0002',
      runtimeEventId: 'PFE_0002',
      startedAt: SAMPLE_FALL.startedAt,
    });
  });

  const db = patientCtx().firestore();
  const falls = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
  assert.ok(falls.size >= 2);

  const firstFall = falls.docs[0];
  const nextFalls = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        startAfter(firstFall),
        limit(20),
      ),
    ),
  );
  assert.ok(nextFalls.size >= 1);

  const latestRisk = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'riskSnapshots'),
        orderBy('calculatedAt', 'desc'),
        limit(1),
      ),
    ),
  );
  assert.equal(latestRisk.size, 1);
});

/**
 * Equal-timestamp multi-page pagination (JS emulator).
 *
 * Mirrors the Flutter adapter shape: orderBy single field + startAfter(doc)
 * after a cursor-document get. Asserts exact ordered document IDs across all
 * pages with no skips/duplicates. Covers Patient and authorized Caretaker,
 * then denial after access revocation.
 */
async function seedEqualTimestampFalls(patientId = PATIENT) {
  const startedAt = '2026-03-15T10:00:00';
  const ids = ['fall_eq_a', 'fall_eq_b', 'fall_eq_c', 'fall_eq_d', 'fall_eq_e'];
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    for (let i = 0; i < ids.length; i += 1) {
      const id = ids[i];
      await setDoc(doc(db, 'patients', patientId, 'fallEvents', id), {
        ...SAMPLE_FALL,
        patientId,
        eventId: id,
        sourceNamespace: `install_test7f3a:epoch_eq_${i}`,
        sourceRecordKey: `PFE_EQ_${i}`,
        runtimeEventId: `PFE_EQ_${i}`,
        startedAt,
        resolvedAt: '2026-03-15T10:00:10',
      });
    }
  });
  return ids;
}

async function seedEqualTimestampWindows(patientId = PATIENT) {
  const intervalStart = '2026-03-15T09:00:00';
  const ids = ['win_eq_a', 'win_eq_b', 'win_eq_c', 'win_eq_d', 'win_eq_e'];
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    for (let i = 0; i < ids.length; i += 1) {
      const id = ids[i];
      await setDoc(doc(db, 'patients', patientId, 'activityWindows', id), {
        ...SAMPLE_WINDOW,
        patientId,
        windowId: id,
        sourceNamespace: `install_test7f3a:epoch_win_${i}`,
        sourceRecordKey: `win|eq|${id}`,
        intervalStart,
        intervalEnd: '2026-03-15T09:05:00',
        segmentCount: 0,
      });
    }
  });
  return ids;
}

/**
 * Page through a collection with pageSize=1 using startAfter(doc), matching
 * the adapter's cursor-document + startAfterDocument flow. Returns ordered ids.
 */
async function collectPagedDocumentIds(db, collectionPath, orderField, pageSize = 1) {
  const collected = [];
  let cursorDoc = null;
  for (;;) {
    const constraints = [
      orderBy(orderField, 'desc'),
      limit(pageSize),
    ];
    if (cursorDoc) {
      // Adapter: get(cursor document) then startAfterDocument(snap).
      const cursorSnap = await assertSucceeds(getDoc(cursorDoc.ref));
      assert.equal(cursorSnap.exists(), true);
      assert.equal(cursorSnap.data()[orderField], cursorDoc.data()[orderField]);
      constraints.push(startAfter(cursorSnap));
    }
    const page = await assertSucceeds(
      getDocs(query(collection(db, ...collectionPath), ...constraints)),
    );
    if (page.empty) {
      break;
    }
    for (const d of page.docs) {
      collected.push(d.id);
    }
    if (page.size < pageSize) {
      break;
    }
    cursorDoc = page.docs[page.docs.length - 1];
  }
  return collected;
}

test('records auth: equal startedAt fallEvents paginate without skip/dup (patient)', async () => {
  await seedBaseAccounts();
  await seedEqualTimestampFalls();
  const db = patientCtx().firestore();

  const full = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
  const expectedIds = full.docs.map((d) => d.id);
  assert.equal(expectedIds.length, 5);
  assert.equal(new Set(expectedIds).size, 5);

  const paged = await collectPagedDocumentIds(
    db,
    ['patients', PATIENT, 'fallEvents'],
    'startedAt',
    1,
  );
  assert.deepEqual(paged, expectedIds);

  const pageSize2 = await collectPagedDocumentIds(
    db,
    ['patients', PATIENT, 'fallEvents'],
    'startedAt',
    2,
  );
  assert.deepEqual(pageSize2, expectedIds);
});

test('records auth: equal intervalStart windows paginate without skip/dup (patient)', async () => {
  await seedBaseAccounts();
  await seedEqualTimestampWindows();
  const db = patientCtx().firestore();

  const full = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
  const expectedIds = full.docs.map((d) => d.id);
  assert.equal(expectedIds.length, 5);

  const paged = await collectPagedDocumentIds(
    db,
    ['patients', PATIENT, 'activityWindows'],
    'intervalStart',
    1,
  );
  assert.deepEqual(paged, expectedIds);
});

test('records auth: equal-timestamp pagination for linked caretaker then revoke', async () => {
  await seedBaseAccounts();
  await seedEqualTimestampFalls();
  await seedEqualTimestampWindows();
  await seedLinkedState();

  const caretakerDb = caretakerCtx().firestore();
  const fallFull = await assertSucceeds(
    getDocs(
      query(
        collection(caretakerDb, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
  const fallExpected = fallFull.docs.map((d) => d.id);
  const fallPaged = await collectPagedDocumentIds(
    caretakerDb,
    ['patients', PATIENT, 'fallEvents'],
    'startedAt',
    1,
  );
  assert.deepEqual(fallPaged, fallExpected);

  const winFull = await assertSucceeds(
    getDocs(
      query(
        collection(caretakerDb, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
  const winExpected = winFull.docs.map((d) => d.id);
  const winPaged = await collectPagedDocumentIds(
    caretakerDb,
    ['patients', PATIENT, 'activityWindows'],
    'intervalStart',
    2,
  );
  assert.deepEqual(winPaged, winExpected);

  // Revoke access (approved unlink / free state).
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_old',
      status: 'ended',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      establishedAt: new Date(),
      endedAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });

  await assertAuthDenied(
    getDocs(
      query(
        collection(caretakerDb, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(1),
      ),
    ),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(caretakerDb, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(1),
      ),
    ),
  );
});

// --- Cross-account and caretaker access ---

test('records: other patient cannot read patient A records', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  const db = patientCtx(PATIENT_B, 'patientb@example.com').firestore();
  await assertAuthDenied(getDoc(windowRef(db, PATIENT)));
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
});

test('records: unrelated authenticated user denied', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  const db = otherCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
  await assertAuthDenied(getDoc(fallRef(db)));
});

test('records: unauthenticated denied', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  const db = unauthCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records: linked caretaker can get and query patient records', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  const db = caretakerCtx().firestore();
  const win = await assertSucceeds(getDoc(windowRef(db)));
  assert.equal(win.exists(), true);
  const missing = await assertSucceeds(
    getDoc(windowRef(db, PATIENT, 'win_missing')),
  );
  assert.equal(missing.exists(), false);

  const segments = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activitySegments'),
        where('windowId', '==', 'win_1'),
        orderBy('startTime', 'asc'),
        limit(500),
      ),
    ),
  );
  assert.equal(segments.size, 2);

  const risks = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'riskSnapshots'),
        orderBy('calculatedAt', 'desc'),
        limit(5),
      ),
    ),
  );
  assert.equal(risks.size, 1);
});

test('records: unrelated caretaker denied when patient linked to someone else', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  const db = caretakerCtx(CARETAKER_B, 'caretakerb@example.com').firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
});

// --- Link phase matrix ---

test('records: pending_link caretaker denied record reads', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedPendingLinkState();
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
});

test('records: rejected link (free state) caretaker denied', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'linkRequests', 'lr_rejected'), {
      requestId: 'lr_rejected',
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'rejected',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: new Date(),
      resolvedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(riskRef(db)));
});

test('records: pending_unlink retains caretaker record access', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState({ phase: 'pending_unlink' });
  const db = caretakerCtx().firestore();
  const snap = await assertSucceeds(getDoc(windowRef(db)));
  assert.equal(snap.exists(), true);
  const falls = await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
  assert.equal(falls.size, 1);
});

test('records: rejected unlink (still linked) retains caretaker access', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState({ phase: 'linked' });
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'unlinkRequests', 'ul_rej'), {
      requestId: 'ul_rej',
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'rejected',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: new Date(),
      resolvedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertSucceeds(getDoc(segmentRef(db)));
});

test('records: approved unlink revokes old caretaker record access', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_old',
      status: 'ended',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      establishedAt: new Date(),
      endedAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
  await assertAuthDenied(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
});

test('records: link replacement revokes previous caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState({
    caretakerId: CARETAKER_B,
    linkId: LINK_ID_B,
    caretakerName: 'Blake Caretaker',
  });
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_old',
      status: 'ended',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      establishedAt: new Date(),
      endedAt: new Date(),
      updatedAt: new Date(),
    });
  });

  const oldCaretaker = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(oldCaretaker)));

  const newCaretaker = caretakerCtx(
    CARETAKER_B,
    'caretakerb@example.com',
  ).firestore();
  const snap = await assertSucceeds(getDoc(windowRef(newCaretaker)));
  assert.equal(snap.exists(), true);
});

// --- Inactive / inconsistent ---

test('records: inactive patient cannot read own records', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await seedUser(
    PATIENT,
    'patient',
    'patient@example.com',
    'Alex Patient',
    'inactive',
  );
  const db = patientCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records: inactive caretaker denied even when link docs look active', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await seedUser(
    CARETAKER,
    'caretaker',
    'caretaker@example.com',
    'Casey Caretaker',
    'inactive',
  );
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records: missing patientLinkState denies caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await deleteDoc(doc(context.firestore(), 'patientLinkState', PATIENT));
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records: missing relationship denies caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await deleteDoc(doc(context.firestore(), 'relationships', LINK_ID));
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(fallRef(db)));
});

test('records: inconsistent activeCaretakerId vs relationship denies caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: CARETAKER_B,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records: inconsistent relationship patientId denies caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), 'relationships', LINK_ID), {
      patientId: PATIENT_B,
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: mismatched state.patientId denies caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'patientLinkState', PATIENT), {
      patientId: PATIENT_B,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: mismatched relationship.linkId denies caretaker', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), 'relationships', LINK_ID), {
      linkId: 'rel_other_identity',
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: missing required state fields denied without unsafe access', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'patientLinkState', PATIENT), {
      // Intentionally omit activeCaretakerId / activeLinkId / patientId.
      phase: 'linked',
      pendingLinkRequestId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: missing required relationship fields denied without unsafe access', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'relationships', LINK_ID), {
      // Omit patientId / caretakerId / linkId / status.
      sourceLinkRequestId: 'lr_incomplete',
      updatedAt: new Date(),
    });
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: linked caretaker denied when patient becomes inactive', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await seedUser(
    PATIENT,
    'patient',
    'patient@example.com',
    'Alex Patient',
    'inactive',
  );
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: linked caretaker denied when patient account disappears', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await deleteDoc(doc(context.firestore(), 'users', PATIENT));
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: missing caretaker profile denies record reads', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await deleteDoc(doc(context.firestore(), 'users', CARETAKER));
  });
  const db = caretakerCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

test('records auth: existing get denied when payload patientId mismatches path', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), 'patients', PATIENT, 'activityWindows', 'win_bad'),
      {
        ...SAMPLE_WINDOW,
        windowId: 'win_bad',
        patientId: PATIENT_B,
      },
    );
  });
  const db = patientCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db, PATIENT, 'win_bad')));
});

test('records: missing users/{patientId} denies patient self-read', async () => {
  await seedBaseAccounts();
  await seedRecords(PATIENT);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await deleteDoc(doc(context.firestore(), 'users', PATIENT));
  });
  const db = patientCtx().firestore();
  await assertAuthDenied(getDoc(windowRef(db)));
});

// --- Client writes denied ---

async function assertAllRecordWritesDenied(db) {
  await assertAuthDenied(
    setDoc(windowRef(db, PATIENT, 'win_new'), {
      ...SAMPLE_WINDOW,
      windowId: 'win_new',
    }),
  );
  await assertAuthDenied(updateDoc(windowRef(db), { segmentCount: 999 }));
  await assertAuthDenied(deleteDoc(windowRef(db)));

  await assertAuthDenied(
    setDoc(segmentRef(db, PATIENT, 'seg_new'), {
      ...SAMPLE_SEGMENT_A,
      segmentId: 'seg_new',
    }),
  );
  await assertAuthDenied(updateDoc(segmentRef(db), { activity: 'LAYING' }));
  await assertAuthDenied(deleteDoc(segmentRef(db)));

  await assertAuthDenied(
    setDoc(riskRef(db, PATIENT, 'risk_new'), {
      ...SAMPLE_RISK,
      snapshotId: 'risk_new',
    }),
  );
  await assertAuthDenied(
    updateDoc(riskRef(db), { calculatedAt: '2099-01-01T00:00:00' }),
  );
  await assertAuthDenied(deleteDoc(riskRef(db)));

  await assertAuthDenied(
    setDoc(fallRef(db, PATIENT, 'fall_new'), {
      ...SAMPLE_FALL,
      eventId: 'fall_new',
      sourceRecordKey: 'PFE_9999',
      runtimeEventId: 'PFE_9999',
    }),
  );
  await assertAuthDenied(
    updateDoc(fallRef(db), { status: 'EMERGENCY_USER_REQUESTED' }),
  );
  await assertAuthDenied(deleteDoc(fallRef(db)));
}

test('records: patient client writes denied on all record collections', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  await seedRecords(PATIENT);
  await assertAllRecordWritesDenied(patientCtx().firestore());
});

test('records: linked caretaker client writes denied on all record collections', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  await seedRecords(PATIENT);
  await assertAllRecordWritesDenied(caretakerCtx().firestore());
});

test('records: other user client writes denied on all record collections', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  await seedRecords(PATIENT);
  await assertAllRecordWritesDenied(otherCtx().firestore());
});

test('records: unauthenticated client writes denied on all record collections', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  await seedRecords(PATIENT);
  await assertAllRecordWritesDenied(unauthCtx().firestore());
});

test('records: parent patients/{patientId} document client access denied', async () => {
  await seedBaseAccounts();
  const db = patientCtx().firestore();
  await assertAuthDenied(getDoc(doc(db, 'patients', PATIENT)));
  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT), { patientId: PATIENT }),
  );
});

// --- Existing profile / contact / directory / link protections ---

test('records regression: patient can read own profile; other cannot', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  const own = await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'users', PATIENT)),
  );
  assert.equal(own.exists(), true);
  await assertAuthDenied(getDoc(doc(otherCtx().firestore(), 'users', PATIENT)));
});

test('records regression: caretaker directory readable by authenticated patient', async () => {
  await seedBaseAccounts();
  const snap = await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'caretakerDirectory', CARETAKER)),
  );
  assert.equal(snap.exists(), true);
});

test('records regression: patient emergency contact remains owner-only', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), 'users', PATIENT, 'emergencyContacts', 'c1'),
      {
        patientId: PATIENT,
        fullName: 'Emergency Contact',
        contactNumber: '1234567890',
        createdAt: new Date(),
        updatedAt: new Date(),
      },
    );
  });
  await assertSucceeds(
    getDoc(
      doc(patientCtx().firestore(), 'users', PATIENT, 'emergencyContacts', 'c1'),
    ),
  );
  await assertAuthDenied(
    getDoc(
      doc(
        caretakerCtx().firestore(),
        'users',
        PATIENT,
        'emergencyContacts',
        'c1',
      ),
    ),
  );
  await assertAuthDenied(
    getDoc(
      doc(otherCtx().firestore(), 'users', PATIENT, 'emergencyContacts', 'c1'),
    ),
  );
});

test('records regression: linked caretaker cannot forge free patientLinkState', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  const db = caretakerCtx().firestore();
  await assertAuthDenied(
    setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    }),
  );
});

test('records regression: unrelated user cannot read relationship document', async () => {
  await seedBaseAccounts();
  await seedLinkedState();
  await assertAuthDenied(
    getDoc(doc(otherCtx().firestore(), 'relationships', LINK_ID)),
  );
});
