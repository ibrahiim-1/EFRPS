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
  runTransaction,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

const PATIENT = 'uid-patient';
const CARETAKER = 'uid-caretaker';
const CARETAKER_B = 'uid-caretaker-b';
const OTHER = 'uid-other';

function disambiguator(uid) {
  return uid.length >= 6 ? uid.slice(0, 6) : uid;
}

/**
 * Fail the test if a denial is caused by Rules evaluation/expression limits
 * rather than an intentional authorization check.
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
  if (
    /maximum of \d+ expressions|expressions to evaluate has been reached|evaluation exceeded|expression limit|resource exhausted/i.test(
      msg,
    )
  ) {
    assert.fail(`evaluation-limit failure (not auth denial): ${msg}`);
  }
}

/** Barrier that releases only after `expected` first-pass callers arrive. */
function createFirstPassBarrier(expected) {
  let arrivals = 0;
  /** @type {Array<() => void>} */
  let waiters = [];
  let released = false;
  return async function syncFirstPass() {
    if (released) {
      return;
    }
    arrivals += 1;
    if (arrivals < expected) {
      await new Promise((resolve) => {
        waiters.push(resolve);
      });
      return;
    }
    released = true;
    for (const resolve of waiters) {
      resolve();
    }
    waiters = [];
  };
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
      disambiguator: disambiguator(uid),
      status,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

async function seedBaseAccounts() {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Alex Patient');
  await seedUser(CARETAKER, 'caretaker', 'caretaker@example.com', 'Casey Caretaker');
  await seedUser(CARETAKER_B, 'caretaker', 'caretakerb@example.com', 'Blake Caretaker');
  await seedDirectory(CARETAKER, 'Casey Caretaker');
  await seedDirectory(CARETAKER_B, 'Blake Caretaker');
}

function patientCtx() {
  return testEnv.authenticatedContext(PATIENT, { email: 'patient@example.com' });
}

function caretakerCtx() {
  return testEnv.authenticatedContext(CARETAKER, {
    email: 'caretaker@example.com',
  });
}

function caretakerBCtx() {
  return testEnv.authenticatedContext(CARETAKER_B, {
    email: 'caretakerb@example.com',
  });
}

function otherCtx() {
  return testEnv.authenticatedContext(OTHER, { email: 'other@example.com' });
}

async function sendLinkRequest(requestId, caretakerId = CARETAKER, caretakerName = 'Casey Caretaker') {
  const ctx = patientCtx();
  const db = ctx.firestore();
  const batch = writeBatch(db);
  batch.set(doc(db, 'linkRequests', requestId), {
    requestId,
    patientId: PATIENT,
    caretakerId,
    status: 'pending',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: caretakerName,
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_link',
    pendingLinkRequestId: requestId,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());
}

async function acceptLinkRequest(requestId, actor = caretakerCtx, caretakerId = CARETAKER, caretakerName = 'Casey Caretaker') {
  const ctx = actor();
  const db = ctx.firestore();
  const linkId = `rel_${requestId}`;
  const batch = writeBatch(db);
  batch.update(doc(db, 'linkRequests', requestId), {
    status: 'accepted',
    resolvedAt: serverTimestamp(),
  });
  batch.set(doc(db, 'relationships', linkId), {
    linkId,
    patientId: PATIENT,
    caretakerId,
    sourceLinkRequestId: requestId,
    status: 'active',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: caretakerName,
    establishedAt: serverTimestamp(),
    endedAt: null,
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: linkId,
    activeCaretakerId: caretakerId,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());
  return linkId;
}

async function requestUnlink(unlinkId, linkId, caretakerId = CARETAKER, caretakerName = 'Casey Caretaker') {
  const ctx = patientCtx();
  const db = ctx.firestore();
  const batch = writeBatch(db);
  batch.set(doc(db, 'unlinkRequests', unlinkId), {
    requestId: unlinkId,
    linkId,
    patientId: PATIENT,
    caretakerId,
    status: 'pending',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: caretakerName,
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_unlink',
    pendingLinkRequestId: null,
    activeLinkId: linkId,
    activeCaretakerId: caretakerId,
    pendingUnlinkRequestId: unlinkId,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());
}

async function approveUnlink(unlinkId, linkId) {
  const ctx = caretakerCtx();
  const db = ctx.firestore();
  const batch = writeBatch(db);
  batch.update(doc(db, 'unlinkRequests', unlinkId), {
    status: 'approved',
    resolvedAt: serverTimestamp(),
  });
  batch.update(doc(db, 'relationships', linkId), {
    status: 'ended',
    endedAt: serverTimestamp(),
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'free',
    pendingLinkRequestId: null,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());
}

/**
 * Production-shaped send transaction for concurrent race tests.
 * Uses a separate Firestore client instance; aborts if state is not free.
 */
async function attemptSendTransaction(db, requestId, caretakerId, caretakerName, syncFirstPass) {
  return runTransaction(db, async (transaction) => {
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const requestRef = doc(db, 'linkRequests', requestId);
    const stateSnap = await transaction.get(stateRef);
    await syncFirstPass();
    if (stateSnap.exists()) {
      const phase = stateSnap.data().phase;
      if (phase !== 'free') {
        throw new Error('patientAlreadyPendingOrLinked');
      }
    }
    transaction.set(requestRef, {
      requestId,
      patientId: PATIENT,
      caretakerId,
      status: 'pending',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: caretakerName,
      createdAt: serverTimestamp(),
      resolvedAt: null,
    });
    transaction.set(stateRef, {
      patientId: PATIENT,
      phase: 'pending_link',
      pendingLinkRequestId: requestId,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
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

test('authorized lifecycle: send, accept, unlink request, approve, then relink', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-1');
  const linkId = await acceptLinkRequest('req-1');

  const patient = patientCtx();
  const rel = await assertSucceeds(
    getDoc(doc(patient.firestore(), 'relationships', linkId)),
  );
  assert.equal(rel.data().status, 'active');

  await requestUnlink('unlink-1', linkId);
  const duringUnlink = await assertSucceeds(
    getDoc(doc(patient.firestore(), 'relationships', linkId)),
  );
  assert.equal(duringUnlink.data().status, 'active');

  await approveUnlink('unlink-1', linkId);
  const ended = await assertSucceeds(
    getDoc(doc(patient.firestore(), 'relationships', linkId)),
  );
  assert.equal(ended.data().status, 'ended');

  await sendLinkRequest('req-2');
  const state = await assertSucceeds(
    getDoc(doc(patient.firestore(), 'patientLinkState', PATIENT)),
  );
  assert.equal(state.data().phase, 'pending_link');
  assert.equal(state.data().pendingLinkRequestId, 'req-2');
});

test('participant-only reads; strangers denied', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-read');

  await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'linkRequests', 'req-read')),
  );
  await assertSucceeds(
    getDoc(doc(caretakerCtx().firestore(), 'linkRequests', 'req-read')),
  );
  await assertAuthDenied(
    getDoc(doc(otherCtx().firestore(), 'linkRequests', 'req-read')),
  );
  await assertAuthDenied(
    getDoc(doc(otherCtx().firestore(), 'patientLinkState', PATIENT)),
  );
});

test('linked caretaker can get selected patientLinkState; non-active denied', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-state-read');
  await acceptLinkRequest('req-state-read');

  // Selected-patient access watch uses a single-document get on the
  // patient's link-state path (same shape as watchSelectedPatientLinkState).
  await assertSucceeds(
    getDoc(doc(caretakerCtx().firestore(), 'patientLinkState', PATIENT)),
  );
  await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'patientLinkState', PATIENT)),
  );
  await assertAuthDenied(
    getDoc(doc(otherCtx().firestore(), 'patientLinkState', PATIENT)),
  );
});

test('caretaker can query own link requests; patient can query own', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-q1');

  const caretakerListed = await assertSucceeds(
    getDocs(
      query(
        collection(caretakerCtx().firestore(), 'linkRequests'),
        where('caretakerId', '==', CARETAKER),
        orderBy('createdAt', 'desc'),
      ),
    ),
  );
  assert.equal(caretakerListed.size, 1);

  const patientListed = await assertSucceeds(
    getDocs(
      query(
        collection(patientCtx().firestore(), 'linkRequests'),
        where('patientId', '==', PATIENT),
        orderBy('createdAt', 'desc'),
      ),
    ),
  );
  assert.equal(patientListed.size, 1);

  await assertAuthDenied(
    getDocs(
      query(
        collection(otherCtx().firestore(), 'linkRequests'),
        where('caretakerId', '==', CARETAKER),
      ),
    ),
  );
});

test('wrong actor cannot accept or reject link request', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-wrong');

  const wrong = caretakerBCtx();
  const db = wrong.firestore();
  const batch = writeBatch(db);
  batch.update(doc(db, 'linkRequests', 'req-wrong'), {
    status: 'accepted',
    resolvedAt: serverTimestamp(),
  });
  batch.set(doc(db, 'relationships', 'rel_req-wrong'), {
    linkId: 'rel_req-wrong',
    patientId: PATIENT,
    caretakerId: CARETAKER_B,
    sourceLinkRequestId: 'req-wrong',
    status: 'active',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: 'Blake Caretaker',
    establishedAt: serverTimestamp(),
    endedAt: null,
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: 'rel_req-wrong',
    activeCaretakerId: CARETAKER_B,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(batch.commit());
});

test('missing directory or inactive caretaker cannot be targeted', async () => {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Alex Patient');
  await seedUser(CARETAKER, 'caretaker', 'caretaker@example.com', 'Casey Caretaker');
  // No directory entry.

  const ctx = patientCtx();
  const db = ctx.firestore();
  const noDir = writeBatch(db);
  noDir.set(doc(db, 'linkRequests', 'req-nodir'), {
    requestId: 'req-nodir',
    patientId: PATIENT,
    caretakerId: CARETAKER,
    status: 'pending',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: 'Casey Caretaker',
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  noDir.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_link',
    pendingLinkRequestId: 'req-nodir',
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(noDir.commit());

  // Stale directory cannot grant eligibility when account is inactive.
  await seedDirectory(CARETAKER, 'Casey Caretaker');
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', CARETAKER), {
      displayName: 'Casey Caretaker',
      email: 'caretaker@example.com',
      role: 'caretaker',
      status: 'inactive',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
  const stale = writeBatch(db);
  stale.set(doc(db, 'linkRequests', 'req-inactive'), {
    requestId: 'req-inactive',
    patientId: PATIENT,
    caretakerId: CARETAKER,
    status: 'pending',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: 'Casey Caretaker',
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  stale.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_link',
    pendingLinkRequestId: 'req-inactive',
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(stale.commit());
});

test('sequential overwrite: second pending while first is pending is rejected', async () => {
  // Sequential batch overwrite (not overlapping client transactions).
  await seedBaseAccounts();
  await sendLinkRequest('req-first', CARETAKER, 'Casey Caretaker');

  const ctx = patientCtx();
  const db = ctx.firestore();
  const batch = writeBatch(db);
  batch.set(doc(db, 'linkRequests', 'req-second'), {
    requestId: 'req-second',
    patientId: PATIENT,
    caretakerId: CARETAKER_B,
    status: 'pending',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: 'Blake Caretaker',
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_link',
    pendingLinkRequestId: 'req-second',
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(batch.commit());
});

test('concurrent send race: exactly one pending request wins for same patient', async () => {
  await seedBaseAccounts();

  // Two separate client instances, same patient auth, different caretakers.
  const clientA = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  });
  const clientB = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  });
  const dbA = clientA.firestore();
  const dbB = clientB.firestore();
  const syncFirstPass = createFirstPassBarrier(2);

  const settled = await Promise.allSettled([
    attemptSendTransaction(
      dbA,
      'req-race-a',
      CARETAKER,
      'Casey Caretaker',
      syncFirstPass,
    ),
    attemptSendTransaction(
      dbB,
      'req-race-b',
      CARETAKER_B,
      'Blake Caretaker',
      syncFirstPass,
    ),
  ]);

  const fulfilled = settled.filter((r) => r.status === 'fulfilled');
  const rejected = settled.filter((r) => r.status === 'rejected');
  assert.equal(fulfilled.length, 1, `expected one winner, got ${JSON.stringify(settled)}`);
  assert.equal(rejected.length, 1);

  /** @type {{ state: import('firebase/firestore').DocumentSnapshot, reqA: import('firebase/firestore').DocumentSnapshot, reqB: import('firebase/firestore').DocumentSnapshot } | null} */
  let admin = null;
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    admin = {
      state: await getDoc(doc(db, 'patientLinkState', PATIENT)),
      reqA: await getDoc(doc(db, 'linkRequests', 'req-race-a')),
      reqB: await getDoc(doc(db, 'linkRequests', 'req-race-b')),
    };
  });
  assert.ok(admin);

  assert.equal(admin.state.exists(), true);
  assert.equal(admin.state.data().phase, 'pending_link');
  const winnerId = admin.state.data().pendingLinkRequestId;
  assert.ok(
    winnerId === 'req-race-a' || winnerId === 'req-race-b',
    `unexpected winner ${winnerId}`,
  );

  if (winnerId === 'req-race-a') {
    assert.equal(admin.reqA.exists(), true);
    assert.equal(admin.reqA.data().status, 'pending');
    assert.equal(admin.reqA.data().caretakerId, CARETAKER);
    assert.equal(admin.reqB.exists(), false, 'orphan losing request must not exist');
  } else {
    assert.equal(admin.reqB.exists(), true);
    assert.equal(admin.reqB.data().status, 'pending');
    assert.equal(admin.reqB.data().caretakerId, CARETAKER_B);
    assert.equal(admin.reqA.exists(), false, 'orphan losing request must not exist');
  }
});

test('concurrent accept versus reject: one consistent terminal outcome', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-decide');

  const acceptClient = testEnv.authenticatedContext(CARETAKER, {
    email: 'caretaker@example.com',
  });
  const rejectClient = testEnv.authenticatedContext(CARETAKER, {
    email: 'caretaker@example.com',
  });
  const syncFirstPass = createFirstPassBarrier(2);
  const linkId = 'rel_req-decide';

  const attemptAccept = runTransaction(acceptClient.firestore(), async (transaction) => {
    const db = acceptClient.firestore();
    const requestRef = doc(db, 'linkRequests', 'req-decide');
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const relRef = doc(db, 'relationships', linkId);
    const requestSnap = await transaction.get(requestRef);
    const stateSnap = await transaction.get(stateRef);
    await syncFirstPass();
    if (!requestSnap.exists() || requestSnap.data().status !== 'pending') {
      throw new Error('requestNotPending');
    }
    if (!stateSnap.exists() || stateSnap.data().phase !== 'pending_link') {
      throw new Error('stateNotPendingLink');
    }
    transaction.update(requestRef, {
      status: 'accepted',
      resolvedAt: serverTimestamp(),
    });
    transaction.set(relRef, {
      linkId,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'req-decide',
      status: 'active',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      establishedAt: serverTimestamp(),
      endedAt: null,
    });
    transaction.set(stateRef, {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: linkId,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
    });
  });

  const attemptReject = runTransaction(rejectClient.firestore(), async (transaction) => {
    const db = rejectClient.firestore();
    const requestRef = doc(db, 'linkRequests', 'req-decide');
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const requestSnap = await transaction.get(requestRef);
    const stateSnap = await transaction.get(stateRef);
    await syncFirstPass();
    if (!requestSnap.exists() || requestSnap.data().status !== 'pending') {
      throw new Error('requestNotPending');
    }
    if (!stateSnap.exists() || stateSnap.data().phase !== 'pending_link') {
      throw new Error('stateNotPendingLink');
    }
    transaction.update(requestRef, {
      status: 'rejected',
      resolvedAt: serverTimestamp(),
    });
    transaction.set(stateRef, {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
    });
  });

  const settled = await Promise.allSettled([attemptAccept, attemptReject]);
  const fulfilled = settled.filter((r) => r.status === 'fulfilled');
  assert.equal(fulfilled.length, 1, `expected one decide winner: ${JSON.stringify(settled)}`);

  /** @type {{ request: import('firebase/firestore').DocumentSnapshot, state: import('firebase/firestore').DocumentSnapshot, rel: import('firebase/firestore').DocumentSnapshot } | null} */
  let admin = null;
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    admin = {
      request: await getDoc(doc(db, 'linkRequests', 'req-decide')),
      state: await getDoc(doc(db, 'patientLinkState', PATIENT)),
      rel: await getDoc(doc(db, 'relationships', linkId)),
    };
  });
  assert.ok(admin);

  const status = admin.request.data().status;
  assert.ok(status === 'accepted' || status === 'rejected', status);
  if (status === 'accepted') {
    assert.equal(admin.state.data().phase, 'linked');
    assert.equal(admin.state.data().activeLinkId, linkId);
    assert.equal(admin.rel.exists(), true);
    assert.equal(admin.rel.data().status, 'active');
  } else {
    assert.equal(admin.state.data().phase, 'free');
    assert.equal(admin.rel.exists(), false);
  }
});

test('partial forged write of link request without state update fails', async () => {
  await seedBaseAccounts();
  const ctx = patientCtx();
  await assertAuthDenied(
    setDoc(doc(ctx.firestore(), 'linkRequests', 'req-partial'), {
      requestId: 'req-partial',
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'pending',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: serverTimestamp(),
      resolvedAt: null,
    }),
  );
});

test('partial forged accept without relationship/state fails', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-partial-accept');
  const ctx = caretakerCtx();
  await assertAuthDenied(
    updateDoc(doc(ctx.firestore(), 'linkRequests', 'req-partial-accept'), {
      status: 'accepted',
      resolvedAt: serverTimestamp(),
    }),
  );
});

test('partial forged unlink approval without ending relationship fails', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-partial-unl');
  const linkId = await acceptLinkRequest('req-partial-unl');
  await requestUnlink('unlink-partial', linkId);

  const ctx = caretakerCtx();
  await assertAuthDenied(
    updateDoc(doc(ctx.firestore(), 'unlinkRequests', 'unlink-partial'), {
      status: 'approved',
      resolvedAt: serverTimestamp(),
    }),
  );
});

test('reject then opposite accept conflicts; duplicate reject is idempotent', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-rej');

  const ctx = caretakerCtx();
  const db = ctx.firestore();
  const rejectBatch = writeBatch(db);
  rejectBatch.update(doc(db, 'linkRequests', 'req-rej'), {
    status: 'rejected',
    resolvedAt: serverTimestamp(),
  });
  rejectBatch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'free',
    pendingLinkRequestId: null,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(rejectBatch.commit());

  const rejectedSnap = await assertSucceeds(
    getDoc(doc(db, 'linkRequests', 'req-rej')),
  );
  await assertSucceeds(
    updateDoc(doc(db, 'linkRequests', 'req-rej'), {
      status: 'rejected',
      resolvedAt: rejectedSnap.data().resolvedAt,
    }),
  );

  const acceptBatch = writeBatch(db);
  acceptBatch.update(doc(db, 'linkRequests', 'req-rej'), {
    status: 'accepted',
    resolvedAt: serverTimestamp(),
  });
  acceptBatch.set(doc(db, 'relationships', 'rel_req-rej'), {
    linkId: 'rel_req-rej',
    patientId: PATIENT,
    caretakerId: CARETAKER,
    sourceLinkRequestId: 'req-rej',
    status: 'active',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: 'Casey Caretaker',
    establishedAt: serverTimestamp(),
    endedAt: null,
  });
  acceptBatch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: 'rel_req-rej',
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(acceptBatch.commit());
});

test('stale accept cannot resurrect ended relationship after unlink', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-stale');
  const linkId = await acceptLinkRequest('req-stale');
  await requestUnlink('unlink-stale', linkId);
  await approveUnlink('unlink-stale', linkId);

  const ctx = caretakerCtx();
  const db = ctx.firestore();
  const batch = writeBatch(db);
  batch.update(doc(db, 'linkRequests', 'req-stale'), {
    status: 'accepted',
    resolvedAt: serverTimestamp(),
  });
  batch.set(doc(db, 'relationships', linkId), {
    linkId,
    patientId: PATIENT,
    caretakerId: CARETAKER,
    sourceLinkRequestId: 'req-stale',
    status: 'active',
    patientDisplayName: 'Alex Patient',
    caretakerDisplayName: 'Casey Caretaker',
    establishedAt: serverTimestamp(),
    endedAt: null,
  });
  batch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: linkId,
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(batch.commit());
});

test('stale unlink approval after replacement cannot end the wrong relationship', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-old');
  const oldLinkId = await acceptLinkRequest('req-old');
  await requestUnlink('unlink-old', oldLinkId);

  // Reject old unlink, then end via a fresh unlink, free the patient, and
  // link to a different caretaker before retrying the old approval payload.
  const rejectCtx = caretakerCtx();
  const rejectDb = rejectCtx.firestore();
  const rejectBatch = writeBatch(rejectDb);
  rejectBatch.update(doc(rejectDb, 'unlinkRequests', 'unlink-old'), {
    status: 'rejected',
    resolvedAt: serverTimestamp(),
  });
  rejectBatch.set(doc(rejectDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: oldLinkId,
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(rejectBatch.commit());

  await requestUnlink('unlink-end-old', oldLinkId);
  await approveUnlink('unlink-end-old', oldLinkId);

  await sendLinkRequest('req-new', CARETAKER_B, 'Blake Caretaker');
  const newLinkId = await acceptLinkRequest(
    'req-new',
    caretakerBCtx,
    CARETAKER_B,
    'Blake Caretaker',
  );

  // Retry old unlink approval against the replaced relationship graph.
  const stale = writeBatch(rejectDb);
  stale.update(doc(rejectDb, 'unlinkRequests', 'unlink-old'), {
    status: 'approved',
    resolvedAt: serverTimestamp(),
  });
  stale.update(doc(rejectDb, 'relationships', oldLinkId), {
    status: 'ended',
    endedAt: serverTimestamp(),
  });
  stale.set(doc(rejectDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'free',
    pendingLinkRequestId: null,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertAuthDenied(stale.commit());

  const patient = patientCtx();
  const state = await assertSucceeds(
    getDoc(doc(patient.firestore(), 'patientLinkState', PATIENT)),
  );
  assert.equal(state.data().phase, 'linked');
  assert.equal(state.data().activeLinkId, newLinkId);
  assert.equal(state.data().activeCaretakerId, CARETAKER_B);

  const newRel = await assertSucceeds(
    getDoc(doc(patient.firestore(), 'relationships', newLinkId)),
  );
  assert.equal(newRel.data().status, 'active');
});

test('directory nameKey must match canonical displayName; forged ownership denied', async () => {
  await seedBaseAccounts();

  await assertAuthDenied(
    setDoc(doc(patientCtx().firestore(), 'caretakerDirectory', CARETAKER), {
      caretakerId: CARETAKER,
      displayName: 'Casey Caretaker',
      nameKey: 'casey caretaker',
      disambiguator: disambiguator(CARETAKER),
      status: 'active',
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );

  await assertAuthDenied(
    setDoc(doc(caretakerCtx().firestore(), 'caretakerDirectory', CARETAKER), {
      caretakerId: CARETAKER,
      displayName: 'Fake Name',
      nameKey: 'fake name',
      disambiguator: disambiguator(CARETAKER),
      status: 'active',
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );

  // Matching displayName but forged nameKey.
  await assertAuthDenied(
    updateDoc(doc(caretakerCtx().firestore(), 'caretakerDirectory', CARETAKER), {
      displayName: 'Casey Caretaker',
      nameKey: 'forged-key',
      disambiguator: disambiguator(CARETAKER),
      status: 'active',
      updatedAt: serverTimestamp(),
    }),
  );

  await assertAuthDenied(getDoc(doc(patientCtx().firestore(), 'users', CARETAKER)));
  await assertAuthDenied(getDocs(collection(patientCtx().firestore(), 'users')));
});

test('directory delete is denied; owner can initialize matching entry', async () => {
  await seedUser(CARETAKER, 'caretaker', 'caretaker@example.com', 'Casey Caretaker');
  const ctx = caretakerCtx();
  await assertSucceeds(
    setDoc(doc(ctx.firestore(), 'caretakerDirectory', CARETAKER), {
      caretakerId: CARETAKER,
      displayName: 'Casey Caretaker',
      nameKey: 'casey caretaker',
      disambiguator: disambiguator(CARETAKER),
      status: 'active',
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );

  await assertAuthDenied(
    deleteDoc(doc(ctx.firestore(), 'caretakerDirectory', CARETAKER)),
  );
});

test('directory list is active-patient only; owner get for maintenance', async () => {
  await seedBaseAccounts();

  const patientListed = await assertSucceeds(
    getDocs(
      query(
        collection(patientCtx().firestore(), 'caretakerDirectory'),
        where('status', '==', 'active'),
        where('nameKey', '>=', 'ca'),
        where('nameKey', '<=', 'ca\uf8ff'),
        orderBy('nameKey'),
        limit(20),
      ),
    ),
  );
  assert.ok(patientListed.size >= 1);

  // Prefix filtering is application query shape, not an anti-enumeration
  // guarantee for authorized patients.
  await assertAuthDenied(
    getDocs(
      query(
        collection(caretakerCtx().firestore(), 'caretakerDirectory'),
        where('status', '==', 'active'),
        limit(20),
      ),
    ),
  );

  await assertSucceeds(
    getDoc(doc(caretakerCtx().firestore(), 'caretakerDirectory', CARETAKER)),
  );

  await seedUser(OTHER, 'patient', 'other@example.com', 'Other Patient', 'inactive');
  const inactivePatient = testEnv.authenticatedContext(OTHER, {
    email: 'other@example.com',
  });
  await assertAuthDenied(
    getDocs(
      query(
        collection(inactivePatient.firestore(), 'caretakerDirectory'),
        where('status', '==', 'active'),
        limit(20),
      ),
    ),
  );
});

test('reject unlink retains active relationship; approve ends it', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-unl');
  const linkId = await acceptLinkRequest('req-unl');
  await requestUnlink('unlink-rej', linkId);

  const ctx = caretakerCtx();
  const db = ctx.firestore();
  const rejectBatch = writeBatch(db);
  rejectBatch.update(doc(db, 'unlinkRequests', 'unlink-rej'), {
    status: 'rejected',
    resolvedAt: serverTimestamp(),
  });
  rejectBatch.set(doc(db, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: linkId,
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(rejectBatch.commit());

  const rel = await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'relationships', linkId)),
  );
  assert.equal(rel.data().status, 'active');

  await requestUnlink('unlink-ok', linkId);
  await approveUnlink('unlink-ok', linkId);
  const ended = await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'relationships', linkId)),
  );
  assert.equal(ended.data().status, 'ended');
});

test('account and emergency-contact rules remain intact beside link paths', async () => {
  const ctx = patientCtx();
  await assertSucceeds(
    setDoc(doc(ctx.firestore(), 'users', PATIENT), {
      displayName: 'Alex Patient',
      email: 'patient@example.com',
      role: 'patient',
      status: 'active',
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );
  await assertSucceeds(
    setDoc(
      doc(ctx.firestore(), 'users', PATIENT, 'emergencyContacts', 'c1'),
      {
        patientId: PATIENT,
        fullName: 'Sam Contact',
        contactNumber: '+1 555-0100',
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      },
    ),
  );
  await assertAuthDenied(
    setDoc(doc(ctx.firestore(), 'hospitals', 'h1'), { name: 'nope' }),
  );
});

test('unauthenticated access to link collections is denied', async () => {
  await seedBaseAccounts();
  await sendLinkRequest('req-unauth');
  const unauth = testEnv.unauthenticatedContext();
  await assertAuthDenied(getDoc(doc(unauth.firestore(), 'linkRequests', 'req-unauth')));
  await assertAuthDenied(
    getDoc(doc(unauth.firestore(), 'patientLinkState', PATIENT)),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(unauth.firestore(), 'caretakerDirectory'),
        where('status', '==', 'active'),
        limit(20),
      ),
    ),
  );
});
