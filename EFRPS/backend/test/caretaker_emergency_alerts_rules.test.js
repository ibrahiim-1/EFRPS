/**
 * Stage-1 caretaker emergency alert authorization (SDK get/list).
 *
 * Alerts are written by FallResponseProcessor via Python against the same
 * rules-unit-testing emulator. Proves intended caretaker may get/list;
 * unrelated users denied; pending unlink retains access; approved unlink and
 * relink revoke old-alert access; client writes denied.
 */

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, afterEach, before, test } from 'node:test';

import {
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
  updateDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const EFRPS_ROOT = join(__dirname, '..', '..');
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

const PATIENT = 'emu_cea_auth_patient_1';
const CARETAKER = 'emu_cea_auth_care_1';
const OTHER = 'emu_cea_auth_other_1';
const LINK_ID = 'rel_cea_auth_1';
const NEW_LINK_ID = 'rel_cea_auth_2';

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

async function seedActiveLink(linkId = LINK_ID, caretakerId = CARETAKER) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', linkId), {
      linkId,
      patientId: PATIENT,
      caretakerId,
      sourceLinkRequestId: `lr_${linkId}`,
      status: 'active',
      patientDisplayName: 'CEA Auth Patient',
      caretakerDisplayName: 'CEA Auth Care',
      establishedAt: new Date(),
      endedAt: null,
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: linkId,
      activeCaretakerId: caretakerId,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
}

function publishViaProcessor() {
  const dir = mkdtempSync(join(tmpdir(), 'efrps-cea-auth-'));
  const manifestPath = join(dir, 'manifest.json');
  const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
  const result = spawnSync(
    python,
    [
      '-m',
      'ai.verification.publish_caretaker_emergency_alert_records',
      '--manifest',
      manifestPath,
    ],
    {
      cwd: EFRPS_ROOT,
      env: process.env,
      encoding: 'utf8',
      shell: false,
    },
  );
  if (result.status !== 0) {
    rmSync(dir, { recursive: true, force: true });
    assert.fail(
      `Python alert publisher failed (status=${result.status}):\n${result.stdout || ''}\n${result.stderr || ''}\n${result.error || ''}`,
    );
  }
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
  rmSync(dir, { recursive: true, force: true });
  assert.equal(manifest.meta.patientId, PATIENT);
  assert.equal(manifest.meta.linkId, LINK_ID);
  return manifest;
}

function intendedListQuery(db, linkId) {
  return query(
    collection(db, 'relationships', linkId, 'emergencyAlerts'),
    orderBy('createdAt', 'desc'),
    limit(20),
  );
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

test('publisher-written alert: intended caretaker get/list; others denied; client writes denied', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  await seedUser(OTHER, 'patient', 'cea.auth.other@example.com', 'CEA Auth Other');
  await seedActiveLink();

  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;

  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'cea.auth.care@example.com',
  }).firestore();
  const patientDb = testEnv.authenticatedContext(PATIENT, {
    email: 'cea.auth.patient@example.com',
  }).firestore();
  const otherDb = testEnv.authenticatedContext(OTHER, {
    email: 'cea.auth.other@example.com',
  }).firestore();

  const got = await assertSucceeds(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  assert.equal(got.exists(), true);
  assert.equal(got.data().fallDocumentId, fallId);
  assert.equal(got.data().caretakerId, CARETAKER);
  assert.equal(got.data().linkId, LINK_ID);
  assert.equal(got.data().resolutionStatus, 'EMERGENCY_USER_REQUESTED');

  const listed = await assertSucceeds(getDocs(intendedListQuery(careDb, LINK_ID)));
  assert.equal(listed.size, 1);
  assert.equal(listed.docs[0].id, fallId);

  await assertAuthDenied(
    getDoc(doc(patientDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(patientDb, LINK_ID)));
  await assertAuthDenied(
    getDoc(doc(otherDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(otherDb, LINK_ID)));

  await assertAuthDenied(
    setDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', 'forged'), {
      schemaVersion: 1,
      alertId: 'forged',
      fallDocumentId: 'forged',
      patientId: PATIENT,
      caretakerId: CARETAKER,
      linkId: LINK_ID,
      resolutionStatus: 'EMERGENCY_USER_REQUESTED',
      resolutionAction: 'CALL_FOR_HELP',
      clinicalResolvedAt: '2026-03-02T10:00:00',
      createdAt: new Date().toISOString(),
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId), {
      resolutionStatus: 'DISMISSED',
    }),
  );
  await assertAuthDenied(
    deleteDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
});

test('pending unlink retains alert access; approved unlink revokes', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  await seedActiveLink();
  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;

  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'unlinkRequests', 'ul_cea_auth_1'), {
      requestId: 'ul_cea_auth_1',
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'pending',
      requestedAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'pending_unlink',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: 'ul_cea_auth_1',
      updatedAt: new Date(),
    });
  });

  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'cea.auth.care@example.com',
  }).firestore();
  await assertSucceeds(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertSucceeds(getDocs(intendedListQuery(careDb, LINK_ID)));

  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'unlinkRequests', 'ul_cea_auth_1'), {
      requestId: 'ul_cea_auth_1',
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      status: 'approved',
      requestedAt: new Date(),
      resolvedAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: `lr_${LINK_ID}`,
      status: 'ended',
      patientDisplayName: 'CEA Auth Patient',
      caretakerDisplayName: 'CEA Auth Care',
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
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(careDb, LINK_ID)));
});

test('relink with new relationship does not restore old-alert access', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  await seedActiveLink();
  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;

  // End old link and create a new active relationship to the same caretaker.
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: `lr_${LINK_ID}`,
      status: 'ended',
      patientDisplayName: 'CEA Auth Patient',
      caretakerDisplayName: 'CEA Auth Care',
      establishedAt: new Date(),
      endedAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'relationships', NEW_LINK_ID), {
      linkId: NEW_LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: `lr_${NEW_LINK_ID}`,
      status: 'active',
      patientDisplayName: 'CEA Auth Patient',
      caretakerDisplayName: 'CEA Auth Care',
      establishedAt: new Date(),
      endedAt: null,
      updatedAt: new Date(),
    });
    await setDoc(doc(db, 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: NEW_LINK_ID,
      activeCaretakerId: CARETAKER,
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });

  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'cea.auth.care@example.com',
  }).firestore();
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(careDb, LINK_ID)));
  // New link has no alerts yet; list of empty collection under valid access succeeds.
  const emptyNew = await assertSucceeds(getDocs(intendedListQuery(careDb, NEW_LINK_ID)));
  assert.equal(emptyNew.size, 0);
});

test('unauthenticated and unrelated active caretaker denied get/list', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  const OTHER_CARE = 'emu_cea_auth_care_other';
  await seedUser(OTHER_CARE, 'caretaker', 'cea.auth.care2@example.com', 'CEA Auth Care 2');
  await seedActiveLink();
  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;

  const unauth = testEnv.unauthenticatedContext().firestore();
  await assertAuthDenied(
    getDoc(doc(unauth, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(unauth, LINK_ID)));

  const otherCareDb = testEnv.authenticatedContext(OTHER_CARE, {
    email: 'cea.auth.care2@example.com',
  }).firestore();
  await assertAuthDenied(
    getDoc(doc(otherCareDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(otherCareDb, LINK_ID)));
});

test('inactive/missing/wrong-role profiles deny alert access', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  await seedActiveLink();
  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;

  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care', 'inactive');
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'cea.auth.care@example.com',
  }).firestore();
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(careDb, LINK_ID)));

  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care', 'active');
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient', 'inactive');
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );

  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient', 'active');
  await seedUser(CARETAKER, 'patient', 'cea.auth.care@example.com', 'Wrong Role', 'active');
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
});

test('missing/inconsistent relationship or state denies; list limit required', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  await seedActiveLink();
  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'cea.auth.care@example.com',
  }).firestore();

  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'patientLinkState', PATIENT), {
      patientId: PATIENT,
      phase: 'linked',
      pendingLinkRequestId: null,
      activeLinkId: LINK_ID,
      activeCaretakerId: 'someone_else',
      pendingUnlinkRequestId: null,
      updatedAt: new Date(),
    });
  });
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );

  await seedActiveLink();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: `lr_${LINK_ID}`,
      status: 'ended',
      patientDisplayName: 'CEA Auth Patient',
      caretakerDisplayName: 'CEA Auth Care',
      establishedAt: new Date(),
      endedAt: new Date(),
      updatedAt: new Date(),
    });
  });
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
  await assertAuthDenied(getDocs(intendedListQuery(careDb, LINK_ID)));

  await seedActiveLink();
  await assertAuthDenied(
    getDocs(collection(careDb, 'relationships', LINK_ID, 'emergencyAlerts')),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(careDb, 'relationships', LINK_ID, 'emergencyAlerts'),
        orderBy('createdAt', 'desc'),
        limit(21),
      ),
    ),
  );
  await assertSucceeds(getDocs(intendedListQuery(careDb, LINK_ID)));
});

test('get denies payload/path mismatches; authorized missing get allowed', async () => {
  await seedUser(PATIENT, 'patient', 'cea.auth.patient@example.com', 'CEA Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'cea.auth.care@example.com', 'CEA Auth Care');
  await seedActiveLink();
  const manifest = publishViaProcessor();
  const fallId = manifest.fallDocumentId;
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'cea.auth.care@example.com',
  }).firestore();

  const missing = await assertSucceeds(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', 'missing_alert_doc')),
  );
  assert.equal(missing.exists(), false);

  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID, 'emergencyAlerts', 'wrong_ids'), {
      schemaVersion: 1,
      alertId: 'not_the_path',
      fallDocumentId: 'also_wrong',
      patientId: PATIENT,
      caretakerId: CARETAKER,
      linkId: LINK_ID,
      resolutionStatus: 'EMERGENCY_USER_REQUESTED',
      resolutionAction: 'CALL_FOR_HELP',
      clinicalResolvedAt: '2026-03-02T10:00:05.995000',
      createdAt: '2026-10-15T16:00:00.000000Z',
    });
    await setDoc(doc(db, 'relationships', LINK_ID, 'emergencyAlerts', 'wrong_patient'), {
      schemaVersion: 1,
      alertId: 'wrong_patient',
      fallDocumentId: 'wrong_patient',
      patientId: 'some_other_patient',
      caretakerId: CARETAKER,
      linkId: LINK_ID,
      resolutionStatus: 'EMERGENCY_USER_REQUESTED',
      resolutionAction: 'CALL_FOR_HELP',
      clinicalResolvedAt: '2026-03-02T10:00:05.995000',
      createdAt: '2026-10-15T16:00:00.000000Z',
    });
  });

  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', 'wrong_ids')),
  );
  await assertAuthDenied(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', 'wrong_patient')),
  );
  await assertSucceeds(
    getDoc(doc(careDb, 'relationships', LINK_ID, 'emergencyAlerts', fallId)),
  );
});
