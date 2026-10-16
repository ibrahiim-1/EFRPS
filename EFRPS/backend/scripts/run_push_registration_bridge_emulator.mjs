/**
 * Isolated Auth :9260 + Firestore :8260 HTTP registration bridge checks.
 * Does not import saved emulator state and must not use 8080/9099.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const auth = process.env.FIREBASE_AUTH_EMULATOR_HOST || '';
const firestore = process.env.FIRESTORE_EMULATOR_HOST || '';
if (auth !== '127.0.0.1:9260' || firestore !== '127.0.0.1:8260') {
  console.error(
    `Refusing push registration bridge emulator run. Auth=${auth || '(unset)'} `
    + `Firestore=${firestore || '(unset)'}. Expected 127.0.0.1:9260 and 127.0.0.1:8260.`,
  );
  process.exit(2);
}

const result = spawnSync(
  python,
  ['-m', 'ai.verification.run_push_registration_bridge_emulator'],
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
