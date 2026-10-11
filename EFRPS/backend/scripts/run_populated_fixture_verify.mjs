/**
 * Isolated fixture-revision check on disposable Firestore emulator port 8088.
 * Does not touch the long-running populated Auth/Firestore session on 8080/9099.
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
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8088',
};

const result = spawnSync(
  python,
  ['-m', 'ai.verification.verify_populated_fixture_revision', '--publish'],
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
