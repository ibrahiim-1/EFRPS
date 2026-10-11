/**
 * Start the isolated recorded-fall Auth + Firestore stack and leave it running.
 * Does not kill processes on reserved manual-test ports 8080/9099/8200/9200.
 */
import { spawn } from 'node:child_process';
import net from 'node:net';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mkdirSync, existsSync } from 'node:fs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const backendRoot = join(__dirname, '..');
const efrpsRoot = join(backendRoot, '..');
const dataDir = join(
  efrpsRoot,
  'ai',
  'evaluation',
  'SensorReplay',
  'auth_fall_demo',
  'emulator_data',
);

const FIRESTORE = 8210;
const AUTH = 9210;
const RESERVED = new Set([8080, 9099, 8200, 9200]);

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

for (const port of RESERVED) {
  if (port === FIRESTORE || port === AUTH) {
    console.error(`Refusing to start on reserved manual-test port ${port}.`);
    process.exit(2);
  }
}

const firestoreFree = await probe(FIRESTORE);
const authFree = await probe(AUTH);
if (!firestoreFree || !authFree) {
  console.error(
    `Preferred isolated ports are occupied (Firestore ${FIRESTORE} free=${firestoreFree}, Auth ${AUTH} free=${authFree}). Existing stacks were left running.`,
  );
  process.exit(2);
}

mkdirSync(dataDir, { recursive: true });
const args = [
  'emulators:start',
  '--config',
  'firebase.recorded-fall-auth.json',
  '--only',
  'auth,firestore',
  '--project',
  'demo-efrps-accounts',
  `--export-on-exit=${dataDir}`,
];
if (existsSync(join(dataDir, 'firebase-export-metadata.json'))) {
  args.push(`--import=${dataDir}`);
}

console.log('Starting isolated recorded-fall Auth 9210 + Firestore 8210 (leave running).');
const child = spawn('npx', ['firebase', ...args], {
  cwd: backendRoot,
  env: process.env,
  stdio: 'inherit',
  shell: process.platform === 'win32',
});
child.on('exit', (code) => process.exit(code ?? 1));
