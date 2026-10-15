import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
const once = process.argv.includes('--once');

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8230',
};

const args = [
  '-m',
  'ai.runtime.records.fall_response_worker',
  '--emulator-host',
  env.FIRESTORE_EMULATOR_HOST,
];
if (once) {
  args.push('--once');
}

const result = spawnSync(python, args, {
  cwd: efrpsRoot,
  env,
  stdio: 'inherit',
  shell: false,
});
process.exit(result.status ?? 1);
