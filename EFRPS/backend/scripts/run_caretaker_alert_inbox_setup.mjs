/**
 * Alert-inbox demo setup against Auth 9250 + Firestore 8250.
 * Populates alerts through the real processor, then checkpoints export.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  assertManifestExportConsistency,
  efrpsRoot,
} from './caretaker_alert_inbox_paths.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const python =
  process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

assertManifestExportConsistency();

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8250',
  FIREBASE_AUTH_EMULATOR_HOST:
    process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:9250',
};

const setup = spawnSync(
  python,
  ['-m', 'ai.verification.caretaker_emergency_alert_inbox_demo'],
  { cwd: efrpsRoot, env, stdio: 'inherit', shell: false },
);
if ((setup.status ?? 1) !== 0) {
  process.exit(setup.status ?? 1);
}

console.log(
  'Setup succeeded — writing immediate Auth+Firestore emulator checkpoint…',
);
const exportScript = join(__dirname, 'export_caretaker_alert_inbox_emulators.mjs');
const exported = spawnSync(process.execPath, [exportScript], {
  cwd: join(__dirname, '..'),
  env,
  stdio: 'inherit',
  shell: false,
});
process.exit(exported.status ?? 1);
