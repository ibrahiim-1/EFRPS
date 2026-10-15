/**
 * Isolated Firestore :8240 caretaker emergency alert publisher E2E.
 * Does not start Auth and must not touch 8230/9230/5230.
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
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8240',
};

const result = spawnSync(
  python,
  ['-m', 'ai.verification.run_caretaker_emergency_alerts_emulator'],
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
