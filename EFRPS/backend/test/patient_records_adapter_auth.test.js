/**
 * Adapter-written authorization: JS rules-unit-testing reads documents that
 * PatientRecordPublisher wrote into the emulator (not fixture-seeded records).
 *
 * Harness seeding here creates users and relationships only. Clinical documents
 * come from `python -m ai.verification.publish_adapter_auth_records`.
 *
 * Distinct from patient_records_publication_rules.test.js, which seeds shared
 * projector JSON fixtures with rules disabled.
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
  doc,
  getDoc,
  getDocs,
  limit,
  orderBy,
  query,
  setDoc,
  updateDoc,
  where,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const EFRPS_ROOT = join(__dirname, '..', '..');
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

const PATIENT = 'emu_patient_adapter_auth_001';
const CARETAKER = 'emu_caretaker_adapter_auth_001';
const OTHER = 'emu_other_adapter_auth_001';
const LINK_ID = 'rel_adapter_auth_1';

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

async function seedActiveLink() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_adapter_auth_1',
      status: 'active',
      patientDisplayName: 'Adapter Auth Patient',
      caretakerDisplayName: 'Adapter Auth Care',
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

function publishViaPythonAdapter() {
  const dir = mkdtempSync(join(tmpdir(), 'efrps-adapter-auth-'));
  const manifestPath = join(dir, 'manifest.json');
  const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
  const result = spawnSync(
    python,
    ['-m', 'ai.verification.publish_adapter_auth_records', '--manifest', manifestPath],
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
      `Python publisher failed (status=${result.status}):\n${result.stdout || ''}\n${result.stderr || ''}\n${result.error || ''}`,
    );
  }
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
  rmSync(dir, { recursive: true, force: true });
  assert.equal(manifest.meta.patientId, PATIENT);
  assert.equal(manifest.meta.source, 'PatientRecordPublisher+EmulatorFirestoreStorage');
  return manifest;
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

test('adapter-written: patient + caretaker reads; unrelated denied; lists; client writes denied', async () => {
  await seedUser(PATIENT, 'patient', 'adapter.auth.patient@example.com', 'Adapter Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'adapter.auth.care@example.com', 'Adapter Auth Care');
  await seedUser(OTHER, 'patient', 'adapter.auth.other@example.com', 'Adapter Auth Other');
  await seedActiveLink();

  const manifest = publishViaPythonAdapter();
  const windowId = manifest.activityWindow.documentId;
  const riskId = manifest.riskSnapshot.documentId;
  const fallId = manifest.fallEvent.documentId;
  const segmentId = manifest.activitySegments[0].documentId;

  const patientDb = testEnv.authenticatedContext(PATIENT, {
    email: 'adapter.auth.patient@example.com',
  }).firestore();
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'adapter.auth.care@example.com',
  }).firestore();
  const otherDb = testEnv.authenticatedContext(OTHER, {
    email: 'adapter.auth.other@example.com',
  }).firestore();

  const fallSnap = await assertSucceeds(
    getDoc(doc(patientDb, 'patients', PATIENT, 'fallEvents', fallId)),
  );
  assert.equal(fallSnap.data().status, 'EMERGENCY_USER_REQUESTED');
  assert.equal(fallSnap.data().sourceRecordKey, 'PFE_ADAPTER_AUTH');

  await assertSucceeds(
    getDoc(doc(careDb, 'patients', PATIENT, 'riskSnapshots', riskId)),
  );
  await assertSucceeds(
    getDoc(doc(careDb, 'patients', PATIENT, 'activityWindows', windowId)),
  );

  await assertAuthDenied(
    getDoc(doc(otherDb, 'patients', PATIENT, 'fallEvents', fallId)),
  );

  await assertSucceeds(
    getDocs(
      query(
        collection(patientDb, 'patients', PATIENT, 'activityWindows'),
        orderBy('intervalStart', 'desc'),
        limit(20),
      ),
    ),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(careDb, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(patientDb, 'patients', PATIENT, 'activitySegments'),
        where('windowId', '==', windowId),
        orderBy('startTime', 'asc'),
        limit(500),
      ),
    ),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(careDb, 'patients', PATIENT, 'riskSnapshots'),
        orderBy('calculatedAt', 'desc'),
        limit(5),
      ),
    ),
  );

  await assertAuthDenied(
    setDoc(doc(patientDb, 'patients', PATIENT, 'fallEvents', 'forged_client'), {
      schemaVersion: 1,
      patientId: PATIENT,
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(patientDb, 'patients', PATIENT, 'activityWindows', windowId), {
      segmentCount: 99,
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(careDb, 'patients', PATIENT, 'activitySegments', segmentId), {
      activity: 'LYING',
    }),
  );
});

test('adapter-written: access during pending unlink; denied after approved unlink', async () => {
  await seedUser(PATIENT, 'patient', 'adapter.auth.patient@example.com', 'Adapter Auth Patient');
  await seedUser(CARETAKER, 'caretaker', 'adapter.auth.care@example.com', 'Adapter Auth Care');
  await seedActiveLink();
  const manifest = publishViaPythonAdapter();
  const fallId = manifest.fallEvent.documentId;

  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'unlinkRequests', 'ul_adapter_auth_1'), {
      requestId: 'ul_adapter_auth_1',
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
      pendingUnlinkRequestId: 'ul_adapter_auth_1',
      updatedAt: new Date(),
    });
  });

  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'adapter.auth.care@example.com',
  }).firestore();
  await assertSucceeds(
    getDoc(doc(careDb, 'patients', PATIENT, 'fallEvents', fallId)),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(careDb, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );

  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'unlinkRequests', 'ul_adapter_auth_1'), {
      requestId: 'ul_adapter_auth_1',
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
      sourceLinkRequestId: 'lr_adapter_auth_1',
      status: 'ended',
      patientDisplayName: 'Adapter Auth Patient',
      caretakerDisplayName: 'Adapter Auth Care',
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
    getDoc(doc(careDb, 'patients', PATIENT, 'fallEvents', fallId)),
  );
  await assertAuthDenied(
    getDocs(
      query(
        collection(careDb, 'patients', PATIENT, 'fallEvents'),
        orderBy('startedAt', 'desc'),
        limit(20),
      ),
    ),
  );
});
