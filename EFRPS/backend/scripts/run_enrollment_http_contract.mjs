/**
 * Isolated Dart/Python enrollment HTTP contract.
 * Firestore stays on 127.0.0.1:8270. The Dart test starts the loopback
 * harness on 127.0.0.1:18270. This does not start the registration bridge.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const frontend = join(__dirname, '..', '..', 'frontend');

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
  '127.0.0.1:18260',
];
if (firestore !== '127.0.0.1:8270' || reserved.includes(firestore)) {
  console.error(
    `Refusing enrollment HTTP contract. Firestore=${firestore || '(unset)'}. `
    + 'Expected 127.0.0.1:8270 and no manual stack.',
  );
  process.exit(2);
}

const result = spawnSync(
  'flutter',
  [
    'test',
    'test/enrollment_http_contract_test.dart',
    '--dart-define=EFRPS_ENROLLMENT_HTTP_CONTRACT=true',
  ],
  {
    cwd: frontend,
    env: process.env,
    stdio: 'inherit',
    shell: true,
  },
);
if (result.error) {
  console.error(result.error);
  process.exit(1);
}
process.exit(result.status ?? 1);
