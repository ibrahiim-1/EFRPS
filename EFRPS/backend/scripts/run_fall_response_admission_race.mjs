/**
 * Coordinated race: pause timeout before Firestore admission close, submit
 * authenticated SDK command with serverTimestamp(), resume timeout.
 *
 * Proves an accepted timely response cannot be silently overridden.
 */
import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, watchFile, unwatchFile } from 'node:fs';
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

function runPythonSync(args) {
  return new Promise((resolve, reject) => {
    const child = spawn(python, args, {
      cwd: efrpsRoot,
      env: process.env,
      stdio: 'inherit',
      shell: false,
    });
    child.on('error', reject);
    child.on('exit', (code) => {
      if (code === 0) resolve();
      else reject(new Error(`python exited ${code}`));
    });
  });
}

function waitForFile(path, timeoutMs = 60000) {
  return new Promise((resolve, reject) => {
    const started = Date.now();
    const check = () => {
      try {
        readFileSync(path);
        unwatchFile(path);
        resolve();
        return;
      } catch {
        if (Date.now() - started > timeoutMs) {
          unwatchFile(path);
          reject(new Error(`Timed out waiting for ${path}`));
        }
      }
    };
    watchFile(path, { interval: 50 }, check);
    check();
  });
}

const work = mkdtempSync(join(tmpdir(), 'efrps-adm-race-'));
const manifestPath = join(work, 'manifest.json');
const stateDir = join(work, 'state');
const syncDir = join(work, 'sync');

await runPythonSync([
  '-m',
  'ai.verification.fall_response_admission_race',
  'prepare',
  '--manifest',
  manifestPath,
  '--state-dir',
  stateDir,
  '--sync-dir',
  syncDir,
]);

const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
const pausedPath = join(syncDir, 'paused.json');
const resumePath = join(syncDir, 'resume.json');

const timeoutProc = spawn(
  python,
  [
    '-m',
    'ai.verification.fall_response_admission_race',
    'run-timeout',
    '--manifest',
    manifestPath,
  ],
  {
    cwd: efrpsRoot,
    env: process.env,
    stdio: 'inherit',
    shell: false,
  },
);

const timeoutDone = new Promise((resolve, reject) => {
  timeoutProc.on('error', reject);
  timeoutProc.on('exit', (code) => {
    if (code === 0) resolve();
    else reject(new Error(`run-timeout exited ${code}`));
  });
});

await waitForFile(pausedPath);

const { host, port } = parseHostPort();
const testEnv = await initializeTestEnvironment({
  projectId: 'demo-efrps-accounts',
  firestore: {
    rules: readFileSync(rulesPath, 'utf8'),
    host,
    port,
  },
});

try {
  const db = testEnv
    .authenticatedContext(manifest.patient_id, {
      email: 'adm.race@efrps.local',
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
  writeFileSync(resumePath, JSON.stringify({ resume: true }, null, 2));
  await timeoutDone;
} finally {
  await testEnv.cleanup();
}
