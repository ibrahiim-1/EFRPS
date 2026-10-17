/**
 * Sanitized registration inspection against Auth/Firestore 9260/8260.
 */
import { spawnSync } from 'node:child_process';
import { efrpsRoot } from './push_registration_android_demo_paths.mjs';

const python =
  process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8260',
  FIREBASE_AUTH_EMULATOR_HOST:
    process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:9260',
};

const result = spawnSync(
  python,
  ['-m', 'ai.verification.inspect_push_registration_android_demo'],
  { cwd: efrpsRoot, env, stdio: 'inherit', shell: false },
);
process.exit(result.status ?? 1);
