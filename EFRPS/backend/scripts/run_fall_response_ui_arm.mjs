import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const scenario = process.argv[2];
const windowSeconds = process.argv[3];
if (!scenario || !windowSeconds) {
  console.error(
    'Usage: npm run arm:fall-response-ui -- <im_ok|call_for_help|timeout> <seconds>',
  );
  process.exit(2);
}

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8230',
};

const result = spawnSync(
  python,
  [
    '-m',
    'ai.verification.fall_response_ui_arm',
    scenario,
    '--response-window-seconds',
    windowSeconds,
  ],
  { cwd: efrpsRoot, env, stdio: 'inherit', shell: false },
);
process.exit(result.status ?? 1);
