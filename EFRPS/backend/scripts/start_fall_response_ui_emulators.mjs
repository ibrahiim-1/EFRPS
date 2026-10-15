/**
 * Start isolated fall-response UI Auth 9230 + Firestore 8230; leave running.
 *
 * Persistence:
 * - Imports `ui_demo/emulator_data` when `firebase-export-metadata.json` exists.
 * - Exports on graceful shutdown (`--export-on-exit`).
 * - Crash / forced kill does NOT guarantee an export — use
 *   `npm run export:fall-response-ui` after meaningful manual changes.
 *
 * Never stops unrelated services. Refuses reserved manual-test ports.
 * If demo_manifest.json exists without a matching export, fails clearly.
 */
import { spawn } from 'node:child_process';
import net from 'node:net';
import { mkdirSync, existsSync } from 'node:fs';

import {
  AUTH_PORT,
  FIRESTORE_PORT,
  assertManifestExportConsistency,
  backendRoot,
  emulatorDataDir,
  exportMetadataPath,
} from './fall_response_ui_paths.mjs';

const RESERVED = new Set([8080, 9099, 8200, 9200, 8210, 9210, 8220]);

function probe(port) {
  return new Promise((resolve) => {
    const socket = net.connect({ host: '127.0.0.1', port });
    socket.setTimeout(400);
    socket.on('connect', () => {
      socket.destroy();
      resolve(false);
    });
    socket.on('timeout', () => {
      socket.destroy();
      resolve(true);
    });
    socket.on('error', () => resolve(true));
  });
}

for (const port of [FIRESTORE_PORT, AUTH_PORT]) {
  if (RESERVED.has(port)) {
    console.error(`Refusing reserved port ${port}.`);
    process.exit(2);
  }
}

assertManifestExportConsistency();

const firestoreFree = await probe(FIRESTORE_PORT);
const authFree = await probe(AUTH_PORT);
if (!firestoreFree || !authFree) {
  console.error(
    `Preferred ports occupied (Firestore ${FIRESTORE_PORT} free=${firestoreFree}, Auth ${AUTH_PORT} free=${authFree}). Existing stacks left running.`,
  );
  process.exit(2);
}

mkdirSync(emulatorDataDir, { recursive: true });
const args = [
  'emulators:start',
  '--config',
  'firebase.fall-response-ui.json',
  '--only',
  'auth,firestore',
  '--project',
  'demo-efrps-accounts',
  `--export-on-exit=${emulatorDataDir}`,
];
if (existsSync(exportMetadataPath)) {
  args.push(`--import=${emulatorDataDir}`);
  console.log(`Importing saved emulator export from ${emulatorDataDir}`);
} else {
  console.log(
    'No saved emulator export found — starting empty Auth/Firestore.\n' +
      'After setup, run export:fall-response-ui (setup does this automatically).\n' +
      'Note: --export-on-exit only runs on graceful shutdown; crashes are not covered.',
  );
}

console.log(
  'Starting fall-response UI Auth 9230 + Firestore 8230 (leave running).',
);
const child = spawn(
  process.platform === 'win32' ? 'npx.cmd' : 'npx',
  ['firebase', ...args],
  {
    cwd: backendRoot,
    env: process.env,
    stdio: 'inherit',
    // Windows Node often fails spawning .cmd with shell:false (EINVAL).
    shell: process.platform === 'win32',
  },
);
child.on('exit', (code) => process.exit(code ?? 1));
child.on('error', (err) => {
  console.error(err);
  process.exit(1);
});
