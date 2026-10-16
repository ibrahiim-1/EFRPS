/**
 * Slice A caretaker emergency alert push checks (in-memory; fake transport).
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const result = spawnSync(
  python,
  ['-m', 'ai.verification.verify_caretaker_emergency_alert_push'],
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
