/**
 * Client denial for push registration, token ownership, and dispatch documents.
 *
 * Isolated Firestore emulator only (firebase.push-registration-bridge.json).
 * Proves authenticated owners and other roles cannot read or write those
 * paths. Profile get for the owner remains allowed.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, afterEach, before, test } from 'node:test';

import {
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');
const EMULATOR = process.env.FIRESTORE_EMULATOR_HOST || '';
const [HOST, PORT_TEXT] = EMULATOR.split(':');
const PORT = Number(PORT_TEXT);

const CARETAKER = 'push_rules_caretaker';
const PATIENT = 'push_rules_patient';
const REG_ID = 'a'.repeat(64);
const OWNERSHIP_ID = 'b'.repeat(64);
const DISPATCH_ID = 'c'.repeat(64);
const TARGET_ID = 'd'.repeat(64);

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
  if (/DEADLINE|UNAVAILABLE|INTERNAL|network|ECONN|timeout/i.test(msg)) {
    assert.fail(`infrastructure failure (not auth denial): ${msg}`);
  }
  const intentional =
    /permission-denied|PERMISSION_DENIED/i.test(code) ||
    /permission-denied|PERMISSION_DENIED|false for '/i.test(msg);
  assert.ok(intentional, `expected intentional auth denial, got: ${msg}`);
}

before(async () => {
  assert.equal(
    EMULATOR,
    '127.0.0.1:8260',
    'Refusing to run push registration rules against a non-isolated Firestore emulator.',
  );
  assert.equal(HOST, '127.0.0.1');
  assert.equal(PORT, 8260);
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: RULES,
      host: HOST,
      port: PORT,
    },
  });
});

afterEach(async () => {
  await testEnv.clearFirestore();
});

after(async () => {
  await testEnv.cleanup();
});

async function seedPrivilegedDocs() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'users', CARETAKER), {
      displayName: 'Rules Care',
      email: 'rules-care@example.com',
      role: 'caretaker',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'users', PATIENT), {
      displayName: 'Rules Patient',
      email: 'rules-patient@example.com',
      role: 'patient',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'users', CARETAKER, 'deviceRegistrations', REG_ID), {
      registrationDocId: REG_ID,
      ownerUid: CARETAKER,
      registrationToken: 'synthetic-fcm-token-rules',
      active: true,
      bindingGeneration: 1,
    });
    await setDoc(doc(db, 'pushTokenOwnership', OWNERSHIP_ID), {
      ownershipId: OWNERSHIP_ID,
      ownerUid: CARETAKER,
      tokenFingerprint: 'e'.repeat(64),
      bindingGeneration: 1,
    });
    await setDoc(doc(db, 'pushDispatches', DISPATCH_ID), {
      pushDispatchId: DISPATCH_ID,
      caretakerId: CARETAKER,
      status: 'open',
    });
    await setDoc(
      doc(db, 'pushDispatches', DISPATCH_ID, 'targets', TARGET_ID),
      {
        targetId: TARGET_ID,
        status: 'pending',
      },
    );
  });
}

function contexts() {
  return [
    ['owner caretaker', testEnv.authenticatedContext(CARETAKER, {
      email: 'rules-care@example.com',
    })],
    ['patient', testEnv.authenticatedContext(PATIENT, {
      email: 'rules-patient@example.com',
    })],
    ['unauthenticated', testEnv.unauthenticatedContext()],
  ];
}

test('owner can still read their profile', async () => {
  await seedPrivilegedDocs();
  const db = testEnv.authenticatedContext(CARETAKER, {
    email: 'rules-care@example.com',
  }).firestore();
  const snap = await getDoc(doc(db, 'users', CARETAKER));
  assert.equal(snap.exists(), true);
  assert.equal(snap.data().role, 'caretaker');
});

test('clients cannot read or write registration ownership or dispatch state', async () => {
  await seedPrivilegedDocs();
  for (const [label, ctx] of contexts()) {
    const db = ctx.firestore();
    const registration = doc(db, 'users', CARETAKER, 'deviceRegistrations', REG_ID);
    const ownership = doc(db, 'pushTokenOwnership', OWNERSHIP_ID);
    const dispatch = doc(db, 'pushDispatches', DISPATCH_ID);
    const target = doc(db, 'pushDispatches', DISPATCH_ID, 'targets', TARGET_ID);
    const attempts = [
      () => getDoc(registration),
      () => getDocs(collection(db, 'users', CARETAKER, 'deviceRegistrations')),
      () => setDoc(registration, { active: false }),
      () => updateDoc(registration, { active: false }),
      () => deleteDoc(registration),
      () => getDoc(ownership),
      () => getDocs(collection(db, 'pushTokenOwnership')),
      () => setDoc(ownership, { ownerUid: PATIENT }),
      () => updateDoc(ownership, { ownerUid: PATIENT }),
      () => deleteDoc(ownership),
      () => getDoc(dispatch),
      () => getDocs(collection(db, 'pushDispatches')),
      () => setDoc(dispatch, { status: 'completed' }),
      () => updateDoc(dispatch, { status: 'completed' }),
      () => deleteDoc(dispatch),
      () => getDoc(target),
      () => setDoc(target, { status: 'accepted' }),
      () => updateDoc(target, { status: 'accepted' }),
      () => deleteDoc(target),
    ];
    for (const attempt of attempts) {
      await assertAuthDenied(attempt());
    }
    assert.ok(label);
  }
});
