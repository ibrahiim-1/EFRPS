/**
 * Fresh / idempotent fall-response UI demo setup against Auth 9230 + Firestore 8230.
 *
 * Refuses to run when demo_manifest.json exists without a matching emulator
 * export (would mint new Auth UIDs vs a saved identity binding).
 *
 * After a successful Python setup, immediately checkpoints Auth+Firestore via
 * `export_fall_response_ui_emulators.mjs` — do not rely only on export-on-exit.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { assertManifestExportConsistency, efrpsRoot } from './fall_response_ui_paths.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const python =
  process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

assertManifestExportConsistency();

const env = {
  ...process.env,
  FIRESTORE_EMULATOR_HOST:
    process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8230',
  FIREBASE_AUTH_EMULATOR_HOST:
    process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:9230',
};

const setup = spawnSync(
  python,
  ['-m', 'ai.verification.fall_response_ui_demo'],
  { cwd: efrpsRoot, env, stdio: 'inherit', shell: false },
);
if ((setup.status ?? 1) !== 0) {
  process.exit(setup.status ?? 1);
}

console.log(
  'Setup succeeded — writing immediate Auth+Firestore emulator checkpoint…',
);
const exportScript = join(__dirname, 'export_fall_response_ui_emulators.mjs');
const exported = spawnSync(
  process.execPath,
  [exportScript],
  { cwd: join(__dirname, '..'), env, stdio: 'inherit', shell: false },
);
process.exit(exported.status ?? 1);
