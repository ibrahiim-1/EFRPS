/**
 * Populated-emulator harness relationship contract (real Firestore emulator).
 *
 * Covers: caretaker active query requires establishedAt; repair fills missing
 * timestamps without clobbering unlink workflow; reject retains the link;
 * approve ends it and frees patient state.
 */

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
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
  orderBy,
  query,
  serverTimestamp,
  setDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const EFRPS_ROOT = join(__dirname, '..', '..');
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

const PATIENT = 'uid_populated_harness_patient';
const CARETAKER = 'uid_populated_harness_care';
const LINK_ID = 'rel_populated_harness_1';
const SOURCE_LR = 'lr_populated_harness_1';
const UNLINK_ID = 'ul_populated_harness_1';
const UNLINK_ID_2 = 'ul_populated_harness_2';

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

function pythonBin() {
  return process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
}

function caretakerCtx() {
  return testEnv.authenticatedContext(CARETAKER, {
    email: 'care.harness@efrps.local',
  });
}

function patientCtx() {
  return testEnv.authenticatedContext(PATIENT, {
    email: 'patient.harness@efrps.local',
  });
}

/** Exact query used by watchCaretakerActiveRelationships. */
function caretakerActiveQuery(db) {
  return query(
    collection(db, 'relationships'),
    where('caretakerId', '==', CARETAKER),
    where('status', '==', 'active'),
    orderBy('establishedAt', 'desc'),
  );
}

async function adminGet(pathParts) {
  /** @type {import('firebase/firestore').DocumentData | undefined} */
  let data;
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const snap = await getDoc(doc(context.firestore(), ...pathParts));
    data = snap.data();
  });
  return data;
}

async function seedUsers() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'users', PATIENT), {
      displayName: 'Harness Patient',
      email: 'patient.harness@efrps.local',
      role: 'patient',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'users', CARETAKER), {
      displayName: 'Harness Caretaker',
      email: 'care.harness@efrps.local',
      role: 'caretaker',
      status: 'active',
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

/** Malformed seed matching the pre-fix populate defect (no establishedAt/endedAt). */
async function seedMalformedRelationship() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: SOURCE_LR,
      status: 'active',
      patientDisplayName: 'Harness Patient',
      caretakerDisplayName: 'Harness Caretaker',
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
    await setDoc(doc(db, 'linkRequests', SOURCE_LR), {
      requestId: SOURCE_LR,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'accepted',
      patientDisplayName: 'Harness Patient',
      caretakerDisplayName: 'Harness Caretaker',
      createdAt: new Date(),
      resolvedAt: new Date(),
    });
  });
}

async function seedContractRelationship() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const established = new Date();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: SOURCE_LR,
      status: 'active',
      patientDisplayName: 'Harness Patient',
      caretakerDisplayName: 'Harness Caretaker',
      establishedAt: established,
      endedAt: null,
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: null,
      updatedAt: established,
    });
    await setDoc(doc(db, 'linkRequests', SOURCE_LR), {
      requestId: SOURCE_LR,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'accepted',
      patientDisplayName: 'Harness Patient',
      caretakerDisplayName: 'Harness Caretaker',
      createdAt: established,
      resolvedAt: established,
    });
  });
}

async function seedPendingUnlink(unlinkId) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'unlinkRequests', unlinkId), {
      requestId: unlinkId,
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'pending',
      patientDisplayName: 'Harness Patient',
      caretakerDisplayName: 'Harness Caretaker',
      createdAt: new Date(),
      resolvedAt: null,
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'pending_unlink',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: unlinkId,
      updatedAt: new Date(),
    });
  });
}

function runRepair(linkId = LINK_ID) {
  const host = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
  const result = spawnSync(
    pythonBin(),
    [
      '-m',
      'ai.verification.repair_populated_relationship',
      '--link-id',
      linkId,
      '--firestore-host',
      host,
      '--project-id',
      PROJECT_ID,
      '--no-manifest',
    ],
    {
      cwd: EFRPS_ROOT,
      env: { ...process.env, FIRESTORE_EMULATOR_HOST: host },
      encoding: 'utf8',
      shell: false,
    },
  );
  if (result.status !== 0) {
    throw new Error(
      `repair failed (status=${result.status}):\n${result.stdout}\n${result.stderr}`,
    );
  }
  return result.stdout;
}

async function cleanupHarnessDocs() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const paths = [
      ['relationships', LINK_ID],
      ['patientLinkState', PATIENT],
      ['linkRequests', SOURCE_LR],
      ['unlinkRequests', UNLINK_ID],
      ['unlinkRequests', UNLINK_ID_2],
      ['users', PATIENT],
      ['users', CARETAKER],
    ];
    for (const [col, id] of paths) {
      try {
        await deleteDoc(doc(db, col, id));
      } catch {
        // absent is fine
      }
    }
  });
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules: RULES },
  });
});

afterEach(async () => {
  await cleanupHarnessDocs();
});

after(async () => {
  await cleanupHarnessDocs();
  await testEnv.cleanup();
});

test('malformed harness relationship is invisible to caretaker active query', async () => {
  await seedUsers();
  await seedMalformedRelationship();

  const db = caretakerCtx().firestore();
  const snap = await assertSucceeds(getDocs(caretakerActiveQuery(db)));
  assert.equal(snap.size, 0, 'orderBy(establishedAt) must exclude docs without it');

  const direct = await assertSucceeds(getDoc(doc(db, 'relationships', LINK_ID)));
  assert.equal(direct.exists(), true);
  assert.equal(direct.data()?.establishedAt, undefined);
});

test('repair fills timestamps; relationship appears in exact caretaker query', async () => {
  await seedUsers();
  await seedMalformedRelationship();

  const beforeState = await adminGet(['patientLinkState', PATIENT]);
  assert.ok(beforeState, 'patientLinkState must exist before repair');
  assert.equal(beforeState.phase, 'linked');
  assert.equal(beforeState.activeLinkId, LINK_ID);

  const out = runRepair(LINK_ID);
  assert.match(out, /repaired_active|already_valid/);

  const repaired = await adminGet(['relationships', LINK_ID]);
  assert.ok(repaired?.establishedAt, 'establishedAt must be present after repair');
  assert.equal(repaired.endedAt ?? null, null);
  assert.equal(repaired.status, 'active');
  assert.equal(repaired.patientId, PATIENT);
  assert.equal(repaired.caretakerId, CARETAKER);
  assert.equal(repaired.linkId, LINK_ID);

  const afterState = await adminGet(['patientLinkState', PATIENT]);
  assert.equal(afterState.phase, beforeState.phase);
  assert.equal(afterState.activeLinkId, beforeState.activeLinkId);
  assert.equal(afterState.pendingUnlinkRequestId, beforeState.pendingUnlinkRequestId);

  const db = caretakerCtx().firestore();
  const snap = await assertSucceeds(getDocs(caretakerActiveQuery(db)));
  assert.equal(snap.size, 1);
  assert.equal(snap.docs[0].id, LINK_ID);
});

test('authenticated unlink reject retains active relationship; approve ends and frees', async () => {
  await seedUsers();
  await seedContractRelationship();

  // Patient requests unlink (authenticated batch — same shape as production).
  const patientDb = patientCtx().firestore();
  const unlinkBatch = writeBatch(patientDb);
  unlinkBatch.set(doc(patientDb, 'unlinkRequests', UNLINK_ID), {
    requestId: UNLINK_ID,
    linkId: LINK_ID,
    patientId: PATIENT,
    caretakerId: CARETAKER,
    status: 'pending',
    patientDisplayName: 'Harness Patient',
    caretakerDisplayName: 'Harness Caretaker',
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  unlinkBatch.set(doc(patientDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_unlink',
    pendingLinkRequestId: null,
    activeLinkId: LINK_ID,
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: UNLINK_ID,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(unlinkBatch.commit());

  const careDb = caretakerCtx().firestore();
  const rejectBatch = writeBatch(careDb);
  rejectBatch.update(doc(careDb, 'unlinkRequests', UNLINK_ID), {
    status: 'rejected',
    resolvedAt: serverTimestamp(),
  });
  rejectBatch.set(doc(careDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'linked',
    pendingLinkRequestId: null,
    activeLinkId: LINK_ID,
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(rejectBatch.commit());

  const afterReject = await assertSucceeds(getDocs(caretakerActiveQuery(careDb)));
  assert.equal(afterReject.size, 1);
  assert.equal(afterReject.docs[0].data().status, 'active');

  const stateLinked = await assertSucceeds(
    getDoc(doc(careDb, 'patientLinkState', PATIENT)),
  );
  assert.equal(stateLinked.data().phase, 'linked');
  assert.equal(stateLinked.data().activeLinkId, LINK_ID);

  // Fresh unlink then approve.
  const patientDb2 = patientCtx().firestore();
  const pendingBatch = writeBatch(patientDb2);
  pendingBatch.set(doc(patientDb2, 'unlinkRequests', UNLINK_ID_2), {
    requestId: UNLINK_ID_2,
    linkId: LINK_ID,
    patientId: PATIENT,
    caretakerId: CARETAKER,
    status: 'pending',
    patientDisplayName: 'Harness Patient',
    caretakerDisplayName: 'Harness Caretaker',
    createdAt: serverTimestamp(),
    resolvedAt: null,
  });
  pendingBatch.set(doc(patientDb2, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'pending_unlink',
    pendingLinkRequestId: null,
    activeLinkId: LINK_ID,
    activeCaretakerId: CARETAKER,
    pendingUnlinkRequestId: UNLINK_ID_2,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(pendingBatch.commit());

  const approveBatch = writeBatch(careDb);
  approveBatch.update(doc(careDb, 'unlinkRequests', UNLINK_ID_2), {
    status: 'approved',
    resolvedAt: serverTimestamp(),
  });
  approveBatch.update(doc(careDb, 'relationships', LINK_ID), {
    status: 'ended',
    endedAt: serverTimestamp(),
  });
  approveBatch.set(doc(careDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'free',
    pendingLinkRequestId: null,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(approveBatch.commit());

  const afterApprove = await assertSucceeds(getDocs(caretakerActiveQuery(careDb)));
  assert.equal(afterApprove.size, 0);

  const endedRel = await assertSucceeds(getDoc(doc(careDb, 'relationships', LINK_ID)));
  assert.equal(endedRel.data().status, 'ended');
  assert.ok(endedRel.data().endedAt);

  const freeState = await assertSucceeds(
    getDoc(doc(patientCtx().firestore(), 'patientLinkState', PATIENT)),
  );
  assert.equal(freeState.data().phase, 'free');
  assert.equal(freeState.data().activeLinkId, null);
  assert.equal(freeState.data().pendingUnlinkRequestId, null);
});

test('approve unlink fails when establishedAt missing; succeeds after repair', async () => {
  await seedUsers();
  await seedMalformedRelationship();
  await seedPendingUnlink(UNLINK_ID);

  const careDb = caretakerCtx().firestore();
  const approveBatch = writeBatch(careDb);
  approveBatch.update(doc(careDb, 'unlinkRequests', UNLINK_ID), {
    status: 'approved',
    resolvedAt: serverTimestamp(),
  });
  approveBatch.update(doc(careDb, 'relationships', LINK_ID), {
    status: 'ended',
    endedAt: serverTimestamp(),
  });
  approveBatch.set(doc(careDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'free',
    pendingLinkRequestId: null,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertFails(approveBatch.commit());

  runRepair(LINK_ID);
  await seedPendingUnlink(UNLINK_ID);

  const approve2 = writeBatch(careDb);
  approve2.update(doc(careDb, 'unlinkRequests', UNLINK_ID), {
    status: 'approved',
    resolvedAt: serverTimestamp(),
  });
  approve2.update(doc(careDb, 'relationships', LINK_ID), {
    status: 'ended',
    endedAt: serverTimestamp(),
  });
  approve2.set(doc(careDb, 'patientLinkState', PATIENT), {
    patientId: PATIENT,
    phase: 'free',
    pendingLinkRequestId: null,
    activeLinkId: null,
    activeCaretakerId: null,
    pendingUnlinkRequestId: null,
    updatedAt: serverTimestamp(),
  });
  await assertSucceeds(approve2.commit());

  const freeState = await adminGet(['patientLinkState', PATIENT]);
  assert.equal(freeState.phase, 'free');
  const ended = await adminGet(['relationships', LINK_ID]);
  assert.equal(ended.status, 'ended');
});
