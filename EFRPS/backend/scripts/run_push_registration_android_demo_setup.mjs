/**
 * Seed caretaker A/B + patient for the physical-Android registration demo,
 * then checkpoint Auth+Firestore export.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  assertManifestExportConsistency,
  efrpsRoot,
} from './push_registration_android_demo_paths.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const python =
  process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

assertManifestExportConsistency();

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8260',
  FIREBASE_AUTH_EMULATOR_HOST:
    process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:9260',
};

const setup = spawnSync(
  python,
  ['-m', 'ai.verification.push_registration_android_demo'],
  { cwd: efrpsRoot, env, stdio: 'inherit', shell: false },
);
if ((setup.status ?? 1) !== 0) {
  process.exit(setup.status ?? 1);
}

console.log(
  'Setup succeeded — writing immediate Auth+Firestore emulator checkpoint…',
);
const exportScript = join(
  __dirname,
  'export_push_registration_android_demo_emulators.mjs',
);
const exported = spawnSync(process.execPath, [exportScript], {
  cwd: join(__dirname, '..'),
  env,
  stdio: 'inherit',
  shell: false,
});
process.exit(exported.status ?? 1);
