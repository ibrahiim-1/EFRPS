/**
 * Authenticated SDK command (serverTimestamp) → Python processor bridge.
 *
 * Does not admin-seed the command. Runs against the isolated :8220 stack from
 * firebase.fall-response.json / FIRESTORE_EMULATOR_HOST.
 */
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { doc, serverTimestamp, setDoc } from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const rulesPath = join(__dirname, '..', 'firestore.rules');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

function parseHostPort() {
  const raw = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8220').trim();
  const cleaned = raw.replace(/^https?:\/\//, '');
  const [host, portText] = cleaned.split(':');
  const port = Number(portText);
  if (!host || !Number.isFinite(port)) {
    throw new Error(`Invalid FIRESTORE_EMULATOR_HOST: ${raw}`);
  }
  return { host, port };
}

function runPython(args) {
  const result = spawnSync(python, args, {
    cwd: efrpsRoot,
    env: process.env,
    stdio: 'inherit',
    shell: false,
  });
  if (result.error) {
    throw result.error;
  }
  if ((result.status ?? 1) !== 0) {
    process.exit(result.status ?? 1);
  }
}

const work = mkdtempSync(join(tmpdir(), 'efrps-fall-resp-auth-'));
const manifestPath = join(work, 'manifest.json');
const stateDir = join(work, 'state');

runPython([
  '-m',
  'ai.verification.fall_response_auth_bridge',
  'seed-arm',
  '--manifest',
  manifestPath,
  '--state-dir',
  stateDir,
]);

const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
const { host, port } = parseHostPort();
const projectId = 'demo-efrps-accounts';
const rules = readFileSync(rulesPath, 'utf8');

const testEnv = await initializeTestEnvironment({
  projectId,
  firestore: { rules, host, port },
});

try {
  const db = testEnv
    .authenticatedContext(manifest.patient_id, {
      email: 'auth.bridge@efrps.local',
    })
    .firestore();

  await setDoc(
    doc(
      db,
      'patients',
      manifest.patient_id,
      'fallResponseCommands',
      manifest.command_id,
    ),
    {
      schemaVersion: 1,
      commandId: manifest.command_id,
      patientId: manifest.patient_id,
      fallDocumentId: manifest.fall_document_id,
      action: 'IM_OK',
      submittedAt: serverTimestamp(),
    },
  );
  writeFileSync(
    join(work, 'auth_submit.json'),
    JSON.stringify({ submitted: true, command_id: manifest.command_id }, null, 2),
  );

  // Process while emulator data still exists (cleanup wipes the database).
  runPython([
    '-m',
    'ai.verification.fall_response_auth_bridge',
    'process-verify',
    '--manifest',
    manifestPath,
  ]);
} finally {
  await testEnv.cleanup();
}
