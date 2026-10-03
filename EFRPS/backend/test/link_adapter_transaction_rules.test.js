/**
 * JavaScript emulator coverage matching the Flutter
 * FirestoreCaretakerLinkService transaction read/write order.
 *
 * This is NOT Flutter adapter integration — it exercises Security Rules with
 * the same get/set sequence the production Dart adapter uses.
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
  runTransaction,
  serverTimestamp,
  setDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

const PATIENT = 'uid-patient';
const CARETAKER = 'uid-caretaker';
const OTHER = 'uid-other';

function disambiguator(uid) {
  return uid.length >= 6 ? uid.slice(0, 6) : uid;
}

async function seedUser(uid, role, email, displayName) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', uid), {
      displayName,
      email,
      role,
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

async function seedDirectory(uid, displayName) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'caretakerDirectory', uid), {
      caretakerId: uid,
      displayName,
      nameKey: displayName.trim().toLowerCase(),
      disambiguator: disambiguator(uid),
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

async function seedBase() {
  await seedUser(PATIENT, 'patient', 'patient@example.com', 'Alex Patient');
  await seedUser(CARETAKER, 'caretaker', 'caretaker@example.com', 'Casey Caretaker');
  await seedDirectory(CARETAKER, 'Casey Caretaker');
}

/**
 * Mirrors the FIXED Flutter adapter: read state + directory first; only read
 * requestRef when state already points at that pending id (idempotent retry).
 */
async function adapterShapedSend(db, requestId, caretakerId = CARETAKER) {
  return runTransaction(db, async (tx) => {
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const requestRef = doc(db, 'linkRequests', requestId);
    const directoryRef = doc(db, 'caretakerDirectory', caretakerId);

    const stateSnap = await tx.get(stateRef);
    const directorySnap = await tx.get(directoryRef);
    if (!directorySnap.exists()) {
      throw new Error('unknownCaretaker');
    }

    let pendingMatchesRequest = false;
    if (stateSnap.exists()) {
      const state = stateSnap.data();
      if (state.phase !== 'free') {
        if (
          state.phase === 'pending_link' &&
          state.pendingLinkRequestId === requestId
        ) {
          pendingMatchesRequest = true;
        } else {
          throw new Error('patientAlreadyPendingOrLinked');
        }
      }
    }

    if (pendingMatchesRequest) {
      const requestSnap = await tx.get(requestRef);
      if (requestSnap.exists()) {
        const request = requestSnap.data();
        if (
          request.patientId === PATIENT &&
          request.caretakerId === caretakerId &&
          request.status === 'pending'
        ) {
          return request;
        }
        throw new Error('conflictingRequest');
      }
    }

    tx.set(requestRef, {
      requestId,
      patientId: PATIENT,
      caretakerId,
      status: 'pending',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: serverTimestamp(),
      resolvedAt: null,
    });
    tx.set(stateRef, {
      patientId: PATIENT,
      phase: 'pending_link',
      pendingLinkRequestId: requestId,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
    });
    return null;
  });
}

/** Legacy Flutter order: get requestRef before it exists (expected to fail rules). */
async function legacyFreshRequestRead(db, requestId) {
  return runTransaction(db, async (tx) => {
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const requestRef = doc(db, 'linkRequests', requestId);
    const directoryRef = doc(db, 'caretakerDirectory', CARETAKER);
    await tx.get(stateRef);
    await tx.get(requestRef); // fresh id — document does not exist
    await tx.get(directoryRef);
    tx.set(requestRef, {
      requestId,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'pending',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: serverTimestamp(),
      resolvedAt: null,
    });
    tx.set(stateRef, {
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

/**
 * Mirrors FIXED accept: get request + state; get relationship only when
 * request is already accepted (idempotent path).
 */
async function adapterShapedAccept(db, requestId) {
  const linkId = `rel_${requestId}`;
  return runTransaction(db, async (tx) => {
    const requestRef = doc(db, 'linkRequests', requestId);
    const relationshipRef = doc(db, 'relationships', linkId);
    const requestSnap = await tx.get(requestRef);
    if (!requestSnap.exists()) {
      throw new Error('unknownRequest');
    }
    const request = requestSnap.data();
    if (request.caretakerId !== CARETAKER) {
      throw new Error('actorMismatch');
    }

    if (request.status === 'accepted') {
      const relationshipSnap = await tx.get(relationshipRef);
      if (relationshipSnap.exists() && relationshipSnap.data().status === 'active') {
        return relationshipSnap.data();
      }
      throw new Error('relationshipEnded');
    }
    if (request.status === 'rejected') {
      throw new Error('conflictingDecision');
    }

    const stateRef = doc(db, 'patientLinkState', request.patientId);
    const stateSnap = await tx.get(stateRef);
    if (!stateSnap.exists()) {
      throw new Error('unknownRequest');
    }
    const state = stateSnap.data();
    if (state.phase !== 'pending_link' || state.pendingLinkRequestId !== requestId) {
      throw new Error('patientAlreadyPendingOrLinked');
    }

    tx.update(requestRef, {
      status: 'accepted',
      resolvedAt: serverTimestamp(),
    });
    tx.set(relationshipRef, {
      linkId,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: requestId,
      status: 'active',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      establishedAt: serverTimestamp(),
      endedAt: null,
    });
    tx.set(stateRef, {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: linkId,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
    });
    return null;
  });
}

async function adapterShapedReject(db, requestId) {
  return runTransaction(db, async (tx) => {
    const requestRef = doc(db, 'linkRequests', requestId);
    const requestSnap = await tx.get(requestRef);
    const request = requestSnap.data();
    const stateRef = doc(db, 'patientLinkState', request.patientId);
    await tx.get(stateRef);
    tx.update(requestRef, {
      status: 'rejected',
      resolvedAt: serverTimestamp(),
    });
    tx.set(stateRef, {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
    });
  });
}

async function adapterShapedUnlink(db, unlinkId, linkId) {
  return runTransaction(db, async (tx) => {
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const unlinkRef = doc(db, 'unlinkRequests', unlinkId);
    const stateSnap = await tx.get(stateRef);
    const state = stateSnap.data();
    if (state.phase !== 'linked') {
      throw new Error('noActiveRelationship');
    }
    const relationshipRef = doc(db, 'relationships', linkId);
    await tx.get(relationshipRef);
    tx.set(unlinkRef, {
      requestId: unlinkId,
      linkId,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'pending',
      patientDisplayName: 'Alex Patient',
      caretakerDisplayName: 'Casey Caretaker',
      createdAt: serverTimestamp(),
      resolvedAt: null,
    });
    tx.set(stateRef, {
      patientId: PATIENT,
      phase: 'pending_unlink',
      pendingLinkRequestId: null,
      activeLinkId: linkId,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: unlinkId,
      updatedAt: serverTimestamp(),
    });
  });
}

async function adapterShapedApproveUnlink(db, unlinkId, linkId) {
  return runTransaction(db, async (tx) => {
    const unlinkRef = doc(db, 'unlinkRequests', unlinkId);
    const relationshipRef = doc(db, 'relationships', linkId);
    const stateRef = doc(db, 'patientLinkState', PATIENT);
    const unlinkSnap = await tx.get(unlinkRef);
    const unlink = unlinkSnap.data();
    if (unlink.status === 'approved') {
      return unlink;
    }
    await tx.get(relationshipRef);
    await tx.get(stateRef);
    tx.update(unlinkRef, {
      status: 'approved',
      resolvedAt: serverTimestamp(),
    });
    tx.update(relationshipRef, {
      status: 'ended',
      endedAt: serverTimestamp(),
    });
    tx.set(stateRef, {
      patientId: PATIENT,
      phase: 'free',
      pendingLinkRequestId: null,
      activeLinkId: null,
      activeCaretakerId: null,
      pendingUnlinkRequestId: null,
      updatedAt: serverTimestamp(),
    });
    return null;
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

test('legacy fresh request get is denied (documents the original failure)', async () => {
  await seedBase();
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();

  let captured = null;
  try {
    await legacyFreshRequestRead(db, 'req-fresh-legacy');
  } catch (error) {
    captured = error;
  }
  assert.ok(captured, 'expected legacy transaction to fail');
  const msg = String(captured?.message || captured);
  assert.match(msg, /permission-denied|PERMISSION_DENIED/i, msg);
  console.log('LEGACY_FAIL_CODE_EVIDENCE:', msg.split('\n')[0]);
});

test('adapter-shaped first send with fresh request id succeeds', async () => {
  await seedBase();
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  await assertSucceeds(adapterShapedSend(db, 'req-fresh-1'));
  const request = await assertSucceeds(
    getDoc(doc(db, 'linkRequests', 'req-fresh-1')),
  );
  assert.equal(request.data().status, 'pending');
});

test('adapter-shaped idempotent resend of pending request succeeds', async () => {
  await seedBase();
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  await assertSucceeds(adapterShapedSend(db, 'req-idem'));
  await assertSucceeds(adapterShapedSend(db, 'req-idem'));
});

test('adapter-shaped reject then resend then accept unlink relink', async () => {
  await seedBase();
  const patientDb = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  const caretakerDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'caretaker@example.com',
  }).firestore();

  await assertSucceeds(adapterShapedSend(patientDb, 'req-a'));
  await assertSucceeds(adapterShapedReject(caretakerDb, 'req-a'));
  await assertSucceeds(adapterShapedSend(patientDb, 'req-b'));
  await assertSucceeds(adapterShapedAccept(caretakerDb, 'req-b'));

  const linkId = 'rel_req-b';
  await assertSucceeds(adapterShapedUnlink(patientDb, 'unlink-1', linkId));
  await assertSucceeds(
    adapterShapedApproveUnlink(caretakerDb, 'unlink-1', linkId),
  );

  await assertSucceeds(adapterShapedSend(patientDb, 'req-c'));
  const state = await assertSucceeds(
    getDoc(doc(patientDb, 'patientLinkState', PATIENT)),
  );
  assert.equal(state.data().pendingLinkRequestId, 'req-c');

  const ended = await assertSucceeds(
    getDoc(doc(patientDb, 'relationships', linkId)),
  );
  assert.equal(ended.data().status, 'ended');
});

test('unrelated account cannot read or send for patient', async () => {
  await seedBase();
  const patientDb = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  await assertSucceeds(adapterShapedSend(patientDb, 'req-private'));

  const otherDb = testEnv.authenticatedContext(OTHER, {
    email: 'other@example.com',
  }).firestore();
  await assertFails(getDoc(doc(otherDb, 'linkRequests', 'req-private')));
  await assertFails(adapterShapedSend(otherDb, 'req-hijack'));
});

test('stale accept after unlink cannot revive ended relationship', async () => {
  await seedBase();
  const patientDb = testEnv.authenticatedContext(PATIENT, {
    email: 'patient@example.com',
  }).firestore();
  const caretakerDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'caretaker@example.com',
  }).firestore();

  await assertSucceeds(adapterShapedSend(patientDb, 'req-stale'));
  await assertSucceeds(adapterShapedAccept(caretakerDb, 'req-stale'));
  await assertSucceeds(
    adapterShapedUnlink(patientDb, 'unlink-stale', 'rel_req-stale'),
  );
  await assertSucceeds(
    adapterShapedApproveUnlink(caretakerDb, 'unlink-stale', 'rel_req-stale'),
  );

  // Adapter rejects before writes (matches Flutter CaretakerLinkException).
  await assert.rejects(
    () => adapterShapedAccept(caretakerDb, 'req-stale'),
    (error) => error instanceof Error && error.message === 'relationshipEnded',
  );
});
