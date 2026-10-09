/**
 * Launch the Python emulator adapter suite with cwd = EFRPS package root.
 *
 * firebase emulators:exec runs this from backend/; without fixing cwd,
 * `python -m ai.verification.verify_record_emulator` cannot resolve the
 * sibling `ai` package. Environment variables from the emulator (especially
 * FIRESTORE_EMULATOR_HOST) are preserved. PYTHONPATH is not required.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const result = spawnSync(
  python,
  ['-m', 'ai.verification.verify_record_emulator'],
  {
    cwd: efrpsRoot,
    env: process.env,
    stdio: 'inherit',
    shell: false,
  },
);

if (result.error) {
  console.error(result.error);
  process.exit(1);
}
process.exit(result.status ?? 1);
