/**
 * Isolated Firestore :8270 durability check for enrollment confirmation.
 * Does not import saved emulator state and must not use the manual stacks.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

const firestore = process.env.FIRESTORE_EMULATOR_HOST || '';
const reserved = [
  '127.0.0.1:8080',
  '127.0.0.1:8088',
  '127.0.0.1:8200',
  '127.0.0.1:8210',
  '127.0.0.1:8220',
  '127.0.0.1:8230',
  '127.0.0.1:8240',
  '127.0.0.1:8250',
  '127.0.0.1:8260',
  '127.0.0.1:9099',
  '127.0.0.1:9200',
  '127.0.0.1:9210',
  '127.0.0.1:9230',
  '127.0.0.1:9250',
  '127.0.0.1:9260',
];
if (firestore !== '127.0.0.1:8270' || reserved.includes(firestore)) {
  console.error(
    `Refusing enrollment confirmation emulator run. Firestore=${firestore || '(unset)'}. `
    + 'Expected 127.0.0.1:8270 and no manual stack.',
  );
  process.exit(2);
}

const result = spawnSync(
  python,
  ['-m', 'ai.verification.run_push_enrollment_confirmation_emulator'],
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
