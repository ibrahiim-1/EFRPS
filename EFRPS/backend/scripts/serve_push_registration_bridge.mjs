/**
 * Start the dedicated loopback registration bridge.
 *
 * Does not start emulators. Defaults, only when unset:
 *   GCLOUD_PROJECT=demo-efrps-accounts
 *   FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9260
 *   FIRESTORE_EMULATOR_HOST=127.0.0.1:8260
 *   bind 127.0.0.1:18260
 *
 * Python validates those exact destinations before it constructs an Auth or
 * Firestore client or binds the listener. A different demo port, including
 * Auth 9250, or a live host is rejected.
 */
import { spawn } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const env = { ...process.env };
if (!(env.GCLOUD_PROJECT || env.GOOGLE_CLOUD_PROJECT || '').trim()) {
  env.GCLOUD_PROJECT = 'demo-efrps-accounts';
}
if (!(env.FIREBASE_AUTH_EMULATOR_HOST || '').trim()) {
  env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9260';
}
if (!(env.FIRESTORE_EMULATOR_HOST || '').trim()) {
  env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8260';
}

const child = spawn(
  python,
  ['-m', 'ai.runtime.records.push_registration_bridge'],
  {
    cwd: efrpsRoot,
    env,
    stdio: 'inherit',
    shell: false,
  },
);
child.on('error', (error) => {
  console.error(error);
  process.exit(1);
});
child.on('exit', (code) => {
  process.exit(code ?? 1);
});
