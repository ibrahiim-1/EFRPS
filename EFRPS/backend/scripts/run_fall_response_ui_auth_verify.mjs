/**
 * Auth SDK command (serverTimestamp) → worker/processor → confirmed projections.
 * Requires fall-response UI emulators + setup. Arms im_ok if needed.
 */
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { initializeApp } from 'firebase/app';
import { connectAuthEmulator, getAuth, signInWithEmailAndPassword } from 'firebase/auth';
import {
  connectFirestoreEmulator,
  doc,
  getDoc,
  getFirestore,
  serverTimestamp,
  setDoc,
} from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const manifestPath = join(
  efrpsRoot,
  'ai',
  'evaluation',
  'FallResponse',
  'ui_demo',
  'demo_manifest.json',
);
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
const COMMAND_ID = 'cmd_ui_auth_sdk_help';
const SCENARIO_KEY = 'call_for_help';
const ACTION = 'CALL_FOR_HELP';

function runPython(args) {
  const result = spawnSync(python, args, {
    cwd: efrpsRoot,
    env: process.env,
    stdio: 'inherit',
    shell: false,
  });
  if ((result.status ?? 1) !== 0) {
    process.exit(result.status ?? 1);
  }
}

const firestoreHost = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8230').trim();
const authHost = (process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:9230').trim();
process.env.FIRESTORE_EMULATOR_HOST = firestoreHost;
process.env.FIREBASE_AUTH_EMULATOR_HOST = authHost;

let manifest;
try {
  manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
} catch {
  console.error('Missing demo_manifest.json — run npm run setup:fall-response-ui');
  process.exit(2);
}

const scenario = manifest.scenarios[SCENARIO_KEY];
if (!scenario) {
  console.error(`Missing scenario ${SCENARIO_KEY} in demo_manifest.json`);
  process.exit(2);
}
if (!scenario.armed) {
  runPython([
    '-m',
    'ai.verification.fall_response_ui_arm',
    SCENARIO_KEY,
    '--response-window-seconds',
    '86400',
  ]);
  manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
}

const patientId = manifest.patient_uid;
const fallDocumentId = manifest.scenarios[SCENARIO_KEY].fall_document_id;
const email = manifest.accounts.patient.email;
const password = manifest.accounts.patient.password;

const [fsHost, fsPortText] = firestoreHost.replace(/^https?:\/\//, '').split(':');
const [aHost, aPortText] = authHost.replace(/^https?:\/\//, '').split(':');
const fsPort = Number(fsPortText);
const aPort = Number(aPortText);

const app = initializeApp({
  apiKey: 'demo-efrps-local-emulator-key',
  projectId: 'demo-efrps-accounts',
  appId: '1:000000000000:web:fallresponseui',
});
const auth = getAuth(app);
const db = getFirestore(app);
connectAuthEmulator(auth, `http://${aHost}:${aPort}`, { disableWarnings: true });
connectFirestoreEmulator(db, fsHost, fsPort);

await signInWithEmailAndPassword(auth, email, password);

await setDoc(
  doc(db, 'patients', patientId, 'fallResponseCommands', COMMAND_ID),
  {
    schemaVersion: 1,
    commandId: COMMAND_ID,
    patientId,
    fallDocumentId,
    action: ACTION,
    submittedAt: serverTimestamp(),
  },
);

runPython([
  '-m',
  'ai.runtime.records.fall_response_worker',
  '--emulator-host',
  firestoreHost,
  '--once',
]);

const fallSnap = await getDoc(doc(db, 'patients', patientId, 'fallEvents', fallDocumentId));
const wfSnap = await getDoc(
  doc(db, 'patients', patientId, 'fallResponseWorkflows', fallDocumentId),
);
const receiptSnap = await getDoc(
  doc(db, 'patients', patientId, 'fallResponseReceipts', COMMAND_ID),
);

const ok =
  fallSnap.exists() &&
  fallSnap.data()?.status === 'EMERGENCY_USER_REQUESTED' &&
  wfSnap.exists() &&
  wfSnap.data()?.status === 'completed' &&
  receiptSnap.exists() &&
  receiptSnap.data()?.outcome === 'applied';

console.log(
  JSON.stringify(
    {
      ok,
      scenario: SCENARIO_KEY,
      action: ACTION,
      fall_status: fallSnap.data()?.status ?? null,
      workflow_status: wfSnap.data()?.status ?? null,
      receipt_outcome: receiptSnap.data()?.outcome ?? null,
      risk_document_id: receiptSnap.data()?.riskDocumentId ?? null,
    },
    null,
    2,
  ),
);

if (!ok) {
  console.error('FAIL: Auth SDK command did not reach confirmed projections.');
  process.exit(1);
}
console.log('PASS: Auth SDK submission through worker to confirmed fall/risk/receipt.');
process.exit(0);
