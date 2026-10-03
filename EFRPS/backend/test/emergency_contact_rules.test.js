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
  serverTimestamp,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

function patientProfile(overrides = {}) {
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

function contactPayload(patientId, overrides = {}) {
  return {
    patientId,
    fullName: 'Sam Contact',
    contactNumber: '+1 555-0100',
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

async function seedActivePatient(uid, email = 'patient@example.com') {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', uid), {
      displayName: 'Alex Patient',
      email,
      role: 'patient',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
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

test('active patient owner can create, read, update, list, and delete contacts', async () => {
  await seedActivePatient('uid-patient');
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const ref = doc(
    ctx.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-1',
  );

  await assertSucceeds(setDoc(ref, contactPayload('uid-patient')));
  const snap = await assertSucceeds(getDoc(ref));
  assert.equal(snap.data().fullName, 'Sam Contact');

  await assertSucceeds(
    updateDoc(ref, {
      fullName: 'Sam Updated',
      contactNumber: '555-0199',
      updatedAt: serverTimestamp(),
    }),
  );

  const listed = await assertSucceeds(
    getDocs(
      collection(ctx.firestore(), 'users', 'uid-patient', 'emergencyContacts'),
    ),
  );
  assert.equal(listed.size, 1);
  assert.equal(listed.docs[0].data().fullName, 'Sam Updated');

  await assertSucceeds(deleteDoc(ref));
});

test('cross-patient contact access is denied', async () => {
  await seedActivePatient('uid-patient');
  await seedActivePatient('uid-other', 'other@example.com');
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(
        context.firestore(),
        'users',
        'uid-patient',
        'emergencyContacts',
        'contact-1',
      ),
      {
        patientId: 'uid-patient',
        fullName: 'Sam Contact',
        contactNumber: '5550100',
        createdAt: new Date(),
        updatedAt: new Date(),
      },
    );
  });

  const other = testEnv.authenticatedContext('uid-other', {
    email: 'other@example.com',
  });
  const ref = doc(
    other.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-1',
  );
  await assertFails(getDoc(ref));
  await assertFails(
    setDoc(ref, contactPayload('uid-patient', { fullName: 'Hijack' })),
  );
  await assertFails(
    getDocs(
      collection(other.firestore(), 'users', 'uid-patient', 'emergencyContacts'),
    ),
  );
});

test('caretaker cannot manage emergency contacts', async () => {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', 'uid-caretaker'), {
      displayName: 'Casey Care',
      email: 'care@example.com',
      role: 'caretaker',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });

  const ctx = testEnv.authenticatedContext('uid-caretaker', {
    email: 'care@example.com',
  });
  const ref = doc(
    ctx.firestore(),
    'users',
    'uid-caretaker',
    'emergencyContacts',
    'contact-1',
  );
  await assertFails(setDoc(ref, contactPayload('uid-caretaker')));
  await assertFails(getDocs(collection(ctx.firestore(), 'users', 'uid-caretaker', 'emergencyContacts')));
});

test('missing or inactive parent profile denies contact writes', async () => {
  const missing = testEnv.authenticatedContext('uid-missing', {
    email: 'missing@example.com',
  });
  await assertFails(
    setDoc(
      doc(
        missing.firestore(),
        'users',
        'uid-missing',
        'emergencyContacts',
        'contact-1',
      ),
      contactPayload('uid-missing'),
    ),
  );

  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', 'uid-inactive'), {
      displayName: 'Inactive',
      email: 'inactive@example.com',
      role: 'patient',
      status: 'disabled',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
  const inactive = testEnv.authenticatedContext('uid-inactive', {
    email: 'inactive@example.com',
  });
  await assertFails(
    setDoc(
      doc(
        inactive.firestore(),
        'users',
        'uid-inactive',
        'emergencyContacts',
        'contact-1',
      ),
      contactPayload('uid-inactive'),
    ),
  );
});

test('ownership tampering extra fields invalid values and timestamps are denied', async () => {
  await seedActivePatient('uid-patient');
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const base = doc(
    ctx.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-1',
  );

  await assertFails(
    setDoc(base, contactPayload('uid-other')),
  );
  await assertFails(
    setDoc(base, {
      ...contactPayload('uid-patient'),
      relationship: 'sibling',
    }),
  );
  await assertFails(
    setDoc(base, contactPayload('uid-patient', { fullName: '' })),
  );
  await assertFails(
    setDoc(base, contactPayload('uid-patient', { contactNumber: 'abc' })),
  );
  await assertFails(
    setDoc(base, {
      patientId: 'uid-patient',
      fullName: 'Sam Contact',
      contactNumber: '5550100',
      createdAt: new Date('2026-01-01T00:00:00.000Z'),
      updatedAt: new Date('2026-01-01T00:00:00.000Z'),
    }),
  );

  await assertSucceeds(setDoc(base, contactPayload('uid-patient')));
  await assertFails(
    updateDoc(base, {
      patientId: 'uid-other',
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(
    updateDoc(base, {
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(
    updateDoc(base, {
      fullName: 'Sam',
      contactNumber: '5550199',
      updatedAt: new Date('2026-01-01T00:00:00.000Z'),
    }),
  );
});

test('creation fields stay immutable on valid update', async () => {
  await seedActivePatient('uid-patient');
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const ref = doc(
    ctx.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-1',
  );
  await assertSucceeds(setDoc(ref, contactPayload('uid-patient')));
  await assertSucceeds(
    updateDoc(ref, {
      fullName: 'Sam Renamed',
      contactNumber: '555-0111',
      updatedAt: serverTimestamp(),
    }),
  );
  const snap = await assertSucceeds(getDoc(ref));
  assert.equal(snap.data().patientId, 'uid-patient');
  assert.equal(snap.data().fullName, 'Sam Renamed');
});

test('signed-out contact access is denied', async () => {
  await seedActivePatient('uid-patient');
  const ctx = testEnv.unauthenticatedContext();
  await assertFails(
    getDocs(
      collection(ctx.firestore(), 'users', 'uid-patient', 'emergencyContacts'),
    ),
  );
  await assertFails(
    setDoc(
      doc(
        ctx.firestore(),
        'users',
        'uid-patient',
        'emergencyContacts',
        'contact-1',
      ),
      contactPayload('uid-patient'),
    ),
  );
});

test('account-profile owner create still succeeds beside contact rules', async () => {
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  await assertSucceeds(
    setDoc(doc(ctx.firestore(), 'users', 'uid-patient'), patientProfile()),
  );
});

test('contact number digit bounds: create and update accept 7 and 15 digits', async () => {
  await seedActivePatient('uid-patient');
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const seven = doc(
    ctx.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-7',
  );
  const fifteen = doc(
    ctx.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-15',
  );

  await assertSucceeds(
    setDoc(seven, contactPayload('uid-patient', { contactNumber: '123-4567' })),
  );
  await assertSucceeds(
    setDoc(
      fifteen,
      contactPayload('uid-patient', { contactNumber: '+12 345-67890-12345' }),
    ),
  );

  await assertSucceeds(
    updateDoc(seven, {
      contactNumber: '(123) 4567',
      updatedAt: serverTimestamp(),
    }),
  );
  await assertSucceeds(
    updateDoc(fifteen, {
      contactNumber: '123456789012345',
      updatedAt: serverTimestamp(),
    }),
  );
});

test('contact number digit bounds: create and update reject invalid digit counts and chars', async () => {
  await seedActivePatient('uid-patient');
  const ctx = testEnv.authenticatedContext('uid-patient', {
    email: 'patient@example.com',
  });
  const base = doc(
    ctx.firestore(),
    'users',
    'uid-patient',
    'emergencyContacts',
    'contact-valid',
  );
  await assertSucceeds(setDoc(base, contactPayload('uid-patient')));

  const cases = [
    '123-456',
    '12-34-56',
    '1234567890123456',
    '1234-5678-9012-3456',
    '---',
    '() + -',
    '   ',
    '555-ABCD',
    '555.0100',
    '555#0100',
  ];

  for (const [index, value] of cases.entries()) {
    const createRef = doc(
      ctx.firestore(),
      'users',
      'uid-patient',
      'emergencyContacts',
      `reject-${index}`,
    );
    await assertFails(
      setDoc(createRef, contactPayload('uid-patient', { contactNumber: value })),
    );
    await assertFails(
      updateDoc(base, {
        contactNumber: value,
        updatedAt: serverTimestamp(),
      }),
    );
  }
});
