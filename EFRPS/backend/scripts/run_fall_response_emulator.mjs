/**
 * Isolated Firestore :8220 fall-response processor E2E.
 * Does not start Auth and must not use 8210/9210 manual stacks.
 *
 * 1) Privileged seed cases (IM_OK / CALL_FOR_HELP / timeout)
 * 2) Authenticated SDK command (serverTimestamp) → Python process bridge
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
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8220',
};

function run(command, args, cwd = efrpsRoot) {
  const result = spawnSync(command, args, {
    cwd,
    env,
    stdio: 'inherit',
    shell: false,
  });
  if (result.error) {
    console.error(result.error);
    process.exit(1);
  }
  if ((result.status ?? 1) !== 0) {
    process.exit(result.status ?? 1);
  }
}

run(python, ['-m', 'ai.verification.run_fall_response_emulator']);
run(process.execPath, [join(__dirname, 'run_fall_response_auth_bridge.mjs')], __dirname);
run(process.execPath, [join(__dirname, 'run_fall_response_admission_race.mjs')], __dirname);
