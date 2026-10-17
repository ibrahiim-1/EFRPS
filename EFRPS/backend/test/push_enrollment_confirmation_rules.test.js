/**
 * Client denial for enrollment challenge documents and descendants.
 *
 * Isolated Firestore emulator only (firebase.push-enrollment-confirmation.json,
 * 127.0.0.1:8270). This is rules evidence, not registration durability.
 * It must not use the manual 8260/9260 stack.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, test } from 'node:test';

import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc } from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');
const EMULATOR = process.env.FIRESTORE_EMULATOR_HOST || '';
const [HOST, PORT_TEXT] = EMULATOR.split(':');
const PORT = Number(PORT_TEXT);
const CARETAKER = 'challenge_rules_caretaker';
const CHALLENGE_ID = 'a'.repeat(64);
const CHILD_ID = 'b'.repeat(64);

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
  const intentional =
    /permission-denied|PERMISSION_DENIED/i.test(code) ||
    /permission-denied|PERMISSION_DENIED|false for '/i.test(msg);
  assert.ok(intentional, `expected intentional auth denial, got: ${msg}`);
}

before(async () => {
  assert.equal(
    EMULATOR,
    '127.0.0.1:8270',
    'Refusing to run enrollment challenge rules against a non-isolated Firestore emulator.',
  );
  assert.equal(PORT, 8270);
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: RULES,
      host: HOST,
      port: PORT,
    },
  });
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'users', CARETAKER), {
      displayName: 'Rules Care',
      role: 'caretaker',
      status: 'active',
    });
    await setDoc(doc(db, 'pushEnrollmentChallenges', CHALLENGE_ID), {
      ownerUid: CARETAKER,
      status: 'pending',
      challengeDigest: 'c'.repeat(64),
    });
    await setDoc(
      doc(db, 'pushEnrollmentChallenges', CHALLENGE_ID, 'private', CHILD_ID),
      { note: 'descendant' },
    );
    await setDoc(doc(db, 'pushEnrollmentAdmission', CHALLENGE_ID), {
      ownerUid: CARETAKER,
      heldRequestIds: ['enroll-1'],
    });
    await setDoc(
      doc(db, 'pushEnrollmentAdmission', CHALLENGE_ID, 'private', CHILD_ID),
      { note: 'descendant' },
    );
  });
});

after(async () => {
  await testEnv.cleanup();
});

test('authenticated owner cannot read or write a challenge or its descendant', async () => {
  const db = testEnv.authenticatedContext(CARETAKER, {
    email: 'rules-care@example.com',
  }).firestore();
  const challenge = doc(db, 'pushEnrollmentChallenges', CHALLENGE_ID);
  const child = doc(db, 'pushEnrollmentChallenges', CHALLENGE_ID, 'private', CHILD_ID);
  const admission = doc(db, 'pushEnrollmentAdmission', CHALLENGE_ID);
  const admissionChild = doc(db, 'pushEnrollmentAdmission', CHALLENGE_ID, 'private', CHILD_ID);
  await assertAuthDenied(getDoc(challenge));
  await assertAuthDenied(setDoc(challenge, { status: 'confirmed' }));
  await assertAuthDenied(getDoc(child));
  await assertAuthDenied(setDoc(child, { note: 'nope' }));
  await assertAuthDenied(getDoc(admission));
  await assertAuthDenied(setDoc(admission, { heldRequestIds: [] }));
  await assertAuthDenied(getDoc(admissionChild));
  await assertAuthDenied(setDoc(admissionChild, { note: 'nope' }));
});

test('owner can still read their profile', async () => {
  const db = testEnv.authenticatedContext(CARETAKER, {
    email: 'rules-care@example.com',
  }).firestore();
  const snap = await getDoc(doc(db, 'users', CARETAKER));
  assert.equal(snap.exists(), true);
  assert.equal(snap.data().role, 'caretaker');
});
