/**
 * Start isolated alert-inbox Auth 9250 + Firestore 8250; leave running.
 *
 * Leaves 8230/9230/5230 and Stage-1 :8240 untouched. Never stops unrelated
 * services. If demo_manifest.json exists without a matching export, fails clearly.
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
} from './caretaker_alert_inbox_paths.mjs';

const RESERVED = new Set([
  8080, 9099, 8200, 9200, 8210, 9210, 8220, 8230, 9230, 8240, 4430, 5230,
]);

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
  'firebase.caretaker-emergency-alert-inbox.json',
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
      'After setup, run export:caretaker-alert-inbox (setup does this automatically).\n' +
      'Note: --export-on-exit only runs on graceful shutdown; crashes are not covered.',
  );
}

console.log(
  'Starting caretaker alert-inbox Auth 9250 + Firestore 8250 (leave running).',
);
// Single shell command avoids Windows npx.cmd argv/shell quirks (path may contain `#`).
const quotedArgs = args.map((a) => JSON.stringify(a)).join(' ');
const command = `npx firebase ${quotedArgs}`;
const child = spawn(command, {
  cwd: backendRoot,
  env: process.env,
  stdio: 'inherit',
  shell: true,
});
child.on('exit', (code) => process.exit(code ?? 1));
child.on('error', (err) => {
  console.error(err);
  process.exit(1);
});
