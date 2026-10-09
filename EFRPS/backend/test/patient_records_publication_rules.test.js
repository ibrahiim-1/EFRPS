/**
 * Fixture-seeded rules authorization (shared projector JSON).
 *
 * Documents are written with rules disabled from
 * `projected_records_schema_v1.json`. This does **not** prove the Python
 * publisher path — see `patient_records_adapter_auth.test.js` for
 * adapter-written authorization.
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
  doc,
  getDoc,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');
const FIXTURE = JSON.parse(
  readFileSync(
    join(
      __dirname,
      '..',
      '..',
      'frontend',
      'test',
      'support',
      'shared_record_fixtures',
      'projected_records_schema_v1.json',
    ),
    'utf8',
  ),
);

const PATIENT = FIXTURE.meta.patientId;
const CARETAKER = 'caretaker_uid_pub_1';
const OTHER = 'other_uid_pub_1';
const LINK_ID = 'rel_pub_1';

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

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
  if (/maximum of \d+ expressions|evaluation exceeded|expression limit/i.test(msg)) {
    assert.fail(`evaluation-limit failure (not auth denial): ${msg}`);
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

async function seedLink() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_pub_1',
      status: 'active',
      patientDisplayName: 'Pub Patient',
      caretakerDisplayName: 'Pub Care',
      establishedAt: new Date(),
      endedAt: null,
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
}

async function seedProjectedFixtures() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const window = FIXTURE.activityWindow;
    await setDoc(
      doc(db, 'patients', PATIENT, 'activityWindows', window.documentId),
      window.data,
    );
    for (const segment of FIXTURE.activitySegments) {
      await setDoc(
        doc(db, 'patients', PATIENT, 'activitySegments', segment.documentId),
        segment.data,
      );
    }
    const risk = FIXTURE.riskSnapshot;
    await setDoc(
      doc(db, 'patients', PATIENT, 'riskSnapshots', risk.documentId),
      risk.data,
    );
    const fall = FIXTURE.fallResolved;
    await setDoc(
      doc(db, 'patients', PATIENT, 'fallEvents', fall.documentId),
      fall.data,
    );
  });
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules: RULES },
  });
});

afterEach(async () => {
  await testEnv.clearFirestore();
});

after(async () => {
  await testEnv.cleanup();
});

test('publication fixtures: owning patient can read projected records', async () => {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Pub Patient');
  await seedProjectedFixtures();
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  const windowId = FIXTURE.activityWindow.documentId;
  const snap = await assertSucceeds(
    getDoc(doc(db, 'patients', PATIENT, 'activityWindows', windowId)),
  );
  assert.equal(snap.data().schemaVersion, 1);
  assert.equal(snap.data().patientId, PATIENT);
  const fallId = FIXTURE.fallResolved.documentId;
  const fall = await assertSucceeds(
    getDoc(doc(db, 'patients', PATIENT, 'fallEvents', fallId)),
  );
  assert.equal(fall.data().status, 'EMERGENCY_USER_REQUESTED');
});

test('publication fixtures: linked caretaker can read; unrelated denied', async () => {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Pub Patient');
  await seedUser(CARETAKER, 'caretaker', 'care@example.com', 'Pub Care');
  await seedUser(OTHER, 'patient', 'other@example.com', 'Other');
  await seedLink();
  await seedProjectedFixtures();
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'care@example.com',
  }).firestore();
  const riskId = FIXTURE.riskSnapshot.documentId;
  await assertSucceeds(
    getDoc(doc(careDb, 'patients', PATIENT, 'riskSnapshots', riskId)),
  );
  const otherDb = testEnv.authenticatedContext(OTHER, {
    email: 'other@example.com',
  }).firestore();
  await assertAuthDenied(
    getDoc(doc(otherDb, 'patients', PATIENT, 'riskSnapshots', riskId)),
  );
});

test('publication fixtures: revoked link denies caretaker; client writes denied', async () => {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Pub Patient');
  await seedUser(CARETAKER, 'caretaker', 'care@example.com', 'Pub Care');
  await seedLink();
  await seedProjectedFixtures();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_pub_1',
      status: 'ended',
      patientDisplayName: 'Pub Patient',
      caretakerDisplayName: 'Pub Care',
      establishedAt: new Date(),
      endedAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(context.firestore(), 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'care@example.com',
  }).firestore();
  const windowId = FIXTURE.activityWindow.documentId;
  await assertAuthDenied(
    getDoc(doc(careDb, 'patients', PATIENT, 'activityWindows', windowId)),
  );
  const patientDb = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  await assertAuthDenied(
    setDoc(doc(patientDb, 'patients', PATIENT, 'fallEvents', 'forged'), {
      schemaVersion: 1,
      patientId: PATIENT,
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(patientDb, 'patients', PATIENT, 'activityWindows', windowId), {
      segmentCount: 99,
    }),
  );
});
