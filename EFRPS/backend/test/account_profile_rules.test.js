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
  doc,
  getDoc,
  getDocs,
  serverTimestamp,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

function patientPayload(overrides = {}) {
  return {
    displayName: 'Alex Patient',
    email: 'patient@example.com',
    role: 'patient',
    status: 'active',
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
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

test('authenticated owner can create a patient profile with server timestamps', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const ref = doc(ctx.firestore(), 'users', 'uid-patient');
  await assertSucceeds(setDoc(ref, patientPayload()));
  await assertSucceeds(getDoc(ref));
});

test('authenticated owner can create a caretaker profile with directory', async () => {
  const ctx = testEnv.authenticatedContext('uid-caretaker', {
    email: 'caretaker@example.com',
  });
  const db = ctx.firestore();
  const batch = writeBatch(db);
  batch.set(doc(db, 'users', 'uid-caretaker'), patientPayload({
    displayName: 'Casey Caretaker',
    email: 'caretaker@example.com',
    role: 'caretaker',
  }));
  batch.set(doc(db, 'caretakerDirectory', 'uid-caretaker'), {
    caretakerId: 'uid-caretaker',
    displayName: 'Casey Caretaker',
    nameKey: 'casey caretaker',
    disambiguator: 'uid-ca',
    status: 'active',
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());
});

test('caretaker profile create without matching directory is denied', async () => {
  const ctx = testEnv.authenticatedContext('uid-caretaker', {
    email: 'caretaker@example.com',
  });
  await assertFails(
    setDoc(doc(ctx.firestore(), 'users', 'uid-caretaker'), patientPayload({
      displayName: 'Casey Caretaker',
      email: 'caretaker@example.com',
      role: 'caretaker',
    })),
  );
});

test('caretaker displayName update requires atomic directory sync', async () => {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', 'uid-caretaker'), {
      displayName: 'Casey Caretaker',
      email: 'caretaker@example.com',
      role: 'caretaker',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(context.firestore(), 'caretakerDirectory', 'uid-caretaker'), {
      caretakerId: 'uid-caretaker',
      displayName: 'Casey Caretaker',
      nameKey: 'casey caretaker',
      disambiguator: 'uid-ca',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });

  const ctx = testEnv.authenticatedContext('uid-caretaker', {
    email: 'caretaker@example.com',
  });
  const db = ctx.firestore();

  // Profile-only rename leaves directory inconsistent → denied.
  await assertFails(
    updateDoc(doc(db, 'users', 'uid-caretaker'), {
      displayName: 'Casey Renamed',
      updatedAt: serverTimestamp(),
    }),
  );

  const batch = writeBatch(db);
  batch.update(doc(db, 'users', 'uid-caretaker'), {
    displayName: 'Casey Renamed',
    updatedAt: serverTimestamp(),
  });
  batch.update(doc(db, 'caretakerDirectory', 'uid-caretaker'), {
    displayName: 'Casey Renamed',
    nameKey: 'casey renamed',
    disambiguator: 'uid-ca',
    status: 'active',
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());
});

test('owner can update only displayName and updatedAt', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const ref = doc(ctx.firestore(), 'users', 'uid-patient');
  await assertSucceeds(setDoc(ref, patientPayload()));
  await assertSucceeds(
    updateDoc(ref, {
      displayName: 'Alex Updated',
      updatedAt: serverTimestamp(),
    }),
  );
});

test('unauthenticated access is denied', async () => {
  const ctx = testEnv.unauthenticatedContext();
  const ref = doc(ctx.firestore(), 'users', 'uid-patient');
  await assertFails(getDoc(ref));
  await assertFails(setDoc(ref, patientPayload()));
});

test('wrong UID cannot read or write another account profile', async () => {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', 'uid-patient'), {
      displayName: 'Alex Patient',
      email: 'patient@example.com',
      role: 'patient',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });

  const other = testEnv.authenticatedContext('uid-other', {
    email: 'other@example.com',
  });
  const ref = doc(other.firestore(), 'users', 'uid-patient');
  await assertFails(getDoc(ref));
  await assertFails(
    updateDoc(ref, {
      displayName: 'Hijacked',
      updatedAt: serverTimestamp(),
    }),
  );
});

test('collection listing is denied', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertFails(getDocs(collection(ctx.firestore(), 'users')));
});

test('create with mismatched auth email is denied', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertFails(
    setDoc(
      doc(ctx.firestore(), 'users', 'uid-patient'),
      patientPayload({ email: 'different@example.com' }),
    ),
  );
});

test('create with admin or hospital role is denied for clients', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertFails(
    setDoc(
      doc(ctx.firestore(), 'users', 'uid-patient'),
      patientPayload({ role: 'admin' }),
    ),
  );
  await assertFails(
    setDoc(
      doc(ctx.firestore(), 'users', 'uid-patient'),
      patientPayload({ role: 'hospital' }),
    ),
  );
});

test('create with extra privilege fields is denied', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertFails(
    setDoc(doc(ctx.firestore(), 'users', 'uid-patient'), {
      ...patientPayload(),
      hospitalId: 'hospital-1',
    }),
  );
});

test('create without server timestamps is denied', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertFails(
    setDoc(doc(ctx.firestore(), 'users', 'uid-patient'), {
      displayName: 'Alex Patient',
      email: 'patient@example.com',
      role: 'patient',
      status: 'active',
      createdAt: new Date('2026-01-01T00:00:00.000Z'),
      updatedAt: new Date('2026-01-01T00:00:00.000Z'),
    }),
  );
});

test('client cannot escalate role, email, status, or createdAt', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const ref = doc(ctx.firestore(), 'users', 'uid-patient');
  await assertSucceeds(setDoc(ref, patientPayload()));

  await assertFails(
    updateDoc(ref, {
      role: 'admin',
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(
    updateDoc(ref, {
      email: 'other@example.com',
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(
    updateDoc(ref, {
      status: 'disabled',
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(
    updateDoc(ref, {
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(
    updateDoc(ref, {
      hospitalId: 'hospital-1',
      updatedAt: serverTimestamp(),
    }),
  );
});

test('client deletion is denied', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const ref = doc(ctx.firestore(), 'users', 'uid-patient');
  await assertSucceeds(setDoc(ref, patientPayload()));
  await assertFails(deleteDoc(ref));
});

test('other collections are denied even for authenticated users', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertFails(
    setDoc(doc(ctx.firestore(), 'hospitals', 'hospital-1'), { name: 'Demo' }),
  );
  await assertFails(getDoc(doc(ctx.firestore(), 'incidents', 'incident-1')));
});

test('owner can read a trusted-seeded admin profile but cannot escalate further', async () => {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', 'uid-admin'), {
      displayName: 'Sara Admin',
      email: 'admin@example.com',
      role: 'admin',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });

  const admin = testEnv.authenticatedContext('uid-admin', {
    email: 'admin@example.com',
  });
  const ref = doc(admin.firestore(), 'users', 'uid-admin');
  const snap = await assertSucceeds(getDoc(ref));
  assert.equal(snap.data().role, 'admin');

  await assertFails(
    updateDoc(ref, {
      role: 'patient',
      updatedAt: serverTimestamp(),
    }),
  );
  await assertSucceeds(
    updateDoc(ref, {
      displayName: 'Sara Malik',
      updatedAt: serverTimestamp(),
    }),
  );
});
