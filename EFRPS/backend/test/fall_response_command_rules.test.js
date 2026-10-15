/**
 * Fall-response command rules (Stage 1). Authorization only.
 *
 * Proves owning active Patient may create IM_OK / CALL_FOR_HELP commands for
 * their own POSSIBLE_FALL; others denied; commands immutable; clinical writes
 * remain denied. Does not prove processor outcomes or Flutter UI.
 */

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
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
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = 'demo-efrps-accounts';
const RULES = readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8');

const PATIENT = 'fall_resp_patient_1';
const OTHER = 'fall_resp_other_1';
const CARETAKER = 'fall_resp_care_1';
const FALL_DOC = 'fall_doc_aabbccdd11223344aabbccdd11223344aabbccdd11223344aabbccdd11223344';
const CMD = 'cmd_im_ok_1';
const LINK_ID = 'rel_fall_resp_1';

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

async function seedPossibleFall(patientId, fallId) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'patients', patientId, 'fallEvents', fallId), {
      schemaVersion: 1,
      patientId,
      sourceNamespace: 'install_fall_resp:epoch_test_1',
      sourceRecordKey: 'PFE_0001',
      runtimeEventId: 'PFE_0001',
      startedAt: '2026-03-02T10:00:00.995000',
      status: 'POSSIBLE_FALL',
      peakFallProbability: 0.91,
      positiveWindowCount: 2,
    });
  });
}

function validCommand(overrides = {}) {
  return {
    schemaVersion: 1,
    commandId: CMD,
    patientId: PATIENT,
    fallDocumentId: FALL_DOC,
    action: 'IM_OK',
    ...overrides,
  };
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

test('owner active Patient can create IM_OK and CALL_FOR_HELP for own POSSIBLE_FALL', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  await seedPossibleFall(PATIENT, FALL_DOC);
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'fall.resp@example.com',
  }).firestore();

  await assertSucceeds(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      ...validCommand({ action: 'IM_OK' }),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertSucceeds(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', 'cmd_help_1'), {
      ...validCommand({ commandId: 'cmd_help_1', action: 'CALL_FOR_HELP' }),
      submittedAt: serverTimestamp(),
    }),
  );
});

test('NO_RESPONSE and invalid fields are denied; clinical writes stay denied', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  await seedPossibleFall(PATIENT, FALL_DOC);
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'fall.resp@example.com',
  }).firestore();

  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', 'cmd_no'), {
      ...validCommand({ commandId: 'cmd_no', action: 'NO_RESPONSE' }),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', 'cmd_bad'), {
      ...validCommand({ commandId: 'cmd_mismatch' }),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallEvents', 'forged'), {
      schemaVersion: 1,
      patientId: PATIENT,
      status: 'DISMISSED',
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(db, 'patients', PATIENT, 'fallEvents', FALL_DOC), {
      status: 'DISMISSED',
    }),
  );
});

test('other patient, caretaker, and unauthenticated cannot submit or read commands', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  await seedUser(OTHER, 'patient', 'other@example.com', 'Other');
  await seedUser(CARETAKER, 'caretaker', 'care@example.com', 'Care');
  await seedPossibleFall(PATIENT, FALL_DOC);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_fall_resp_1',
      status: 'active',
      patientDisplayName: 'Fall Resp',
      caretakerDisplayName: 'Care',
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
    await setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      ...validCommand(),
      submittedAt: new Date(),
    });
  });

  const otherDb = testEnv.authenticatedContext(OTHER, {
    email: 'other@example.com',
  }).firestore();
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'care@example.com',
  }).firestore();
  const anonDb = testEnv.unauthenticatedContext().firestore();

  await assertAuthDenied(
    setDoc(doc(otherDb, 'patients', PATIENT, 'fallResponseCommands', 'cmd_other'), {
      ...validCommand({ commandId: 'cmd_other', patientId: PATIENT }),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    setDoc(doc(careDb, 'patients', PATIENT, 'fallResponseCommands', 'cmd_care'), {
      ...validCommand({ commandId: 'cmd_care' }),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    setDoc(doc(anonDb, 'patients', PATIENT, 'fallResponseCommands', 'cmd_anon'), {
      ...validCommand({ commandId: 'cmd_anon' }),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    getDoc(doc(otherDb, 'patients', PATIENT, 'fallResponseCommands', CMD)),
  );
  await assertAuthDenied(
    getDoc(doc(careDb, 'patients', PATIENT, 'fallResponseCommands', CMD)),
  );
  await assertAuthDenied(
    getDoc(doc(anonDb, 'patients', PATIENT, 'fallResponseCommands', CMD)),
  );
});

test('commands are immutable and require an existing POSSIBLE_FALL', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'fall.resp@example.com',
  }).firestore();

  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      ...validCommand(),
      submittedAt: serverTimestamp(),
    }),
  );

  await seedPossibleFall(PATIENT, FALL_DOC);
  await assertSucceeds(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      ...validCommand(),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      action: 'CALL_FOR_HELP',
    }),
  );
  await assertAuthDenied(
    deleteDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD)),
  );

  await assertSucceeds(
    getDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD)),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(db, 'patients', PATIENT, 'fallResponseCommands'),
        limit(20),
      ),
    ),
  );
});

test('command create denied after admission decision closes', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  await seedPossibleFall(PATIENT, FALL_DOC);
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), 'patients', PATIENT, 'fallResponseDecisions', FALL_DOC),
      {
        schemaVersion: 1,
        patientId: PATIENT,
        fallDocumentId: FALL_DOC,
        phase: 'admission_closed',
        closedAt: new Date().toISOString(),
      },
    );
  });
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'fall.resp@example.com',
  }).firestore();
  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      ...validCommand(),
      submittedAt: serverTimestamp(),
    }),
  );
  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseDecisions', FALL_DOC), {
      schemaVersion: 1,
      patientId: PATIENT,
      fallDocumentId: FALL_DOC,
      phase: 'admission_closed',
    }),
  );
});

test('resolved fall cannot receive a new patient command', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'patients', PATIENT, 'fallEvents', FALL_DOC), {
      schemaVersion: 1,
      patientId: PATIENT,
      sourceNamespace: 'install_fall_resp:epoch_test_1',
      sourceRecordKey: 'PFE_0001',
      runtimeEventId: 'PFE_0001',
      startedAt: '2026-03-02T10:00:00.995000',
      status: 'DISMISSED',
      confirmationResult: 'IM_OK',
      resolvedAt: '2026-03-02T10:00:30',
      peakFallProbability: 0.91,
      positiveWindowCount: 2,
    });
  });
  const db = testEnv.authenticatedContext(PATIENT, {
    email: 'fall.resp@example.com',
  }).firestore();
  await assertAuthDenied(
    setDoc(doc(db, 'patients', PATIENT, 'fallResponseCommands', CMD), {
      ...validCommand(),
      submittedAt: serverTimestamp(),
    }),
  );
});

test('owner can read workflow/receipt projections; others and client writes denied', async () => {
  await seedUser(PATIENT, 'patient', 'fall.resp@example.com', 'Fall Resp');
  await seedUser(OTHER, 'patient', 'other@example.com', 'Other');
  await seedUser(CARETAKER, 'caretaker', 'care@example.com', 'Care');
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'relationships', LINK_ID), {
      linkId: LINK_ID,
      patientId: PATIENT,
      caretakerId: CARETAKER,
      sourceLinkRequestId: 'lr_fall_resp_1',
      status: 'active',
      patientDisplayName: 'Fall Resp',
      caretakerDisplayName: 'Care',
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
    await setDoc(
      doc(db, 'patients', PATIENT, 'fallResponseWorkflows', FALL_DOC),
      {
        schemaVersion: 1,
        patientId: PATIENT,
        fallDocumentId: FALL_DOC,
        status: 'armed',
        responseAvailable: true,
        deadlineAt: '2026-10-12T00:00:30.000Z',
        armedAt: '2026-10-12T00:00:00.000Z',
        outcome: null,
        action: null,
        winningCommandId: null,
        riskDocumentId: null,
        clinicalResolvedAt: null,
        updatedAt: '2026-10-12T00:00:00.000Z',
      },
    );
    await setDoc(doc(db, 'patients', PATIENT, 'fallResponseReceipts', CMD), {
      schemaVersion: 1,
      patientId: PATIENT,
      fallDocumentId: FALL_DOC,
      commandId: CMD,
      receiptId: CMD,
      action: 'IM_OK',
      outcome: 'applied',
      clinicalResolvedAt: '2026-03-02T10:00:02.995000',
      riskDocumentId: 'risk_1',
      winningCommandId: CMD,
      detail: null,
      updatedAt: '2026-10-12T00:00:05.000Z',
    });
  });

  const ownerDb = testEnv.authenticatedContext(PATIENT, {
    email: 'fall.resp@example.com',
  }).firestore();
  const otherDb = testEnv.authenticatedContext(OTHER, {
    email: 'other@example.com',
  }).firestore();
  const careDb = testEnv.authenticatedContext(CARETAKER, {
    email: 'care@example.com',
  }).firestore();

  await assertSucceeds(
    getDoc(doc(ownerDb, 'patients', PATIENT, 'fallResponseWorkflows', FALL_DOC)),
  );
  await assertSucceeds(
    getDoc(doc(ownerDb, 'patients', PATIENT, 'fallResponseReceipts', CMD)),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(ownerDb, 'patients', PATIENT, 'fallResponseWorkflows'),
        limit(20),
      ),
    ),
  );

  await assertAuthDenied(
    getDoc(doc(otherDb, 'patients', PATIENT, 'fallResponseWorkflows', FALL_DOC)),
  );
  await assertAuthDenied(
    getDoc(doc(careDb, 'patients', PATIENT, 'fallResponseWorkflows', FALL_DOC)),
  );
  await assertAuthDenied(
    getDoc(doc(careDb, 'patients', PATIENT, 'fallResponseReceipts', CMD)),
  );
  await assertAuthDenied(
    setDoc(doc(ownerDb, 'patients', PATIENT, 'fallResponseWorkflows', 'forged'), {
      schemaVersion: 1,
      patientId: PATIENT,
      fallDocumentId: 'forged',
      status: 'completed',
    }),
  );
  await assertAuthDenied(
    setDoc(doc(ownerDb, 'patients', PATIENT, 'fallResponseReceipts', 'forged'), {
      schemaVersion: 1,
      patientId: PATIENT,
      outcome: 'applied',
    }),
  );
  await assertAuthDenied(
    updateDoc(doc(ownerDb, 'patients', PATIENT, 'fallResponseWorkflows', FALL_DOC), {
      status: 'completed',
    }),
  );
});
