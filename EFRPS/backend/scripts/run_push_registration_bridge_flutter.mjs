/**
 * Dart HTTP adapter against isolated Auth :9260, Firestore :8260, and the
 * Python registration bridge on 127.0.0.1:18260.
 *
 * Does not run the Python-only bridge contract test. The Flutter test uses
 * Auth-emulator sign-up tokens through an injected provider; it does not
 * exercise the FirebaseAuth SDK.
 */
import { spawn } from 'node:child_process';
import { createConnection } from 'node:net';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const backendRoot = join(__dirname, '..');
const efrpsRoot = join(backendRoot, '..');
const frontendRoot = join(efrpsRoot, 'frontend');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
const flutter = process.env.FLUTTER || 'flutter';

const auth = process.env.FIREBASE_AUTH_EMULATOR_HOST || '';
const firestore = process.env.FIRESTORE_EMULATOR_HOST || '';
if (auth !== '127.0.0.1:9260' || firestore !== '127.0.0.1:8260') {
  console.error(
    `Refusing Flutter bridge integration. Auth=${auth || '(unset)'} `
    + `Firestore=${firestore || '(unset)'}. Expected 127.0.0.1:9260 and 127.0.0.1:8260.`,
  );
  process.exit(2);
}

function portOpen(port) {
  return new Promise((resolve) => {
    const socket = createConnection({ host: '127.0.0.1', port });
    const finish = (open) => {
      socket.removeAllListeners();
      socket.destroy();
      resolve(open);
    };
    socket.once('connect', () => finish(true));
    socket.once('error', () => finish(false));
  });
}

function waitForOutput(child, pattern, timeoutMs) {
  return new Promise((resolve, reject) => {
    let buffer = '';
    const timer = setTimeout(() => {
      reject(new Error(`Timed out waiting for ${pattern}`));
    }, timeoutMs);
    const onData = (chunk) => {
      buffer += chunk.toString();
      if (buffer.includes(pattern)) {
        clearTimeout(timer);
        resolve();
      }
    };
    child.stdout.on('data', onData);
    child.stderr.on('data', onData);
    child.once('exit', (code) => {
      clearTimeout(timer);
      reject(new Error(`Bridge exited before listening (${code}).`));
    });
  });
}

if (await portOpen(18260)) {
  console.error('Refusing to start the bridge because 127.0.0.1:18260 is already in use.');
  process.exit(2);
}

const bridgeEnv = {
  ...process.env,
  GCLOUD_PROJECT: 'demo-efrps-accounts',
  FIREBASE_AUTH_EMULATOR_HOST: '127.0.0.1:9260',
  FIRESTORE_EMULATOR_HOST: '127.0.0.1:8260',
  EFRPS_PUSH_REGISTRATION_BRIDGE_HOST: '127.0.0.1',
  EFRPS_PUSH_REGISTRATION_BRIDGE_PORT: '18260',
};
const bridge = spawn(
  python,
  ['-m', 'ai.runtime.records.push_registration_bridge'],
  { cwd: efrpsRoot, env: bridgeEnv, stdio: ['ignore', 'pipe', 'pipe'] },
);
bridge.stdout.pipe(process.stdout);
bridge.stderr.pipe(process.stderr);

let flutterCode = 1;
try {
  await waitForOutput(bridge, 'listening on', 20000);
  const test = spawn(
    flutter,
    [
      'test',
      'test/push_registration_http_bridge_emulator_test.dart',
      '--dart-define=EFRPS_PUSH_BRIDGE_INTEGRATION=true',
      '--dart-define=EFRPS_PUSH_BRIDGE_BASE=http://127.0.0.1:18260',
      '--dart-define=EFRPS_AUTH_EMULATOR_HOST=127.0.0.1:9260',
      '--dart-define=EFRPS_FIRESTORE_EMULATOR_HOST=127.0.0.1:8260',
    ],
    {
      cwd: frontendRoot,
      env: process.env,
      stdio: 'inherit',
      // Windows resolves `flutter` to flutter.bat, which Node cannot spawn directly.
      shell: process.platform === 'win32',
    },
  );
  flutterCode = await new Promise((resolve, reject) => {
    test.once('error', reject);
    test.once('exit', (code) => resolve(code ?? 1));
  });
} finally {
  if (process.platform === 'win32') {
    spawn('taskkill', ['/PID', String(bridge.pid), '/T', '/F'], { stdio: 'ignore' });
  } else {
    bridge.kill();
  }
}
process.exit(flutterCode);
