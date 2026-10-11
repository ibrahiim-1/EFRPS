/**
 * Provision disposable Auth-emulator accounts and publish synthetic records.
 *
 * Requires Auth (9099) + Firestore (8080) emulators for demo-efrps-accounts.
 * Sets cwd to the EFRPS package root so `python -m ai...` resolves without
 * PYTHONPATH. Does not start or stop emulators.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080',
  FIREBASE_AUTH_EMULATOR_HOST:
    process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:9099',
};

const result = spawnSync(
  python,
  ['-m', 'ai.verification.populate_emulator_records'],
  {
    cwd: efrpsRoot,
    env,
    stdio: 'inherit',
    shell: false,
  },
);

if (result.error) {
  console.error(result.error);
  process.exit(1);
}
process.exit(result.status ?? 1);
