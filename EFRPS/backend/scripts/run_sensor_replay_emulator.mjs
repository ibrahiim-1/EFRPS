/**
 * Launch two independent isolated recorded-sensor replay invocations.
 *
 * firebase emulators:exec runs this from backend/; cwd is reset to the EFRPS
 * package root. Each Python invocation uses a fresh temporary state directory.
 * FIRESTORE_EMULATOR_HOST from the emulator is preserved.
 */
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const efrpsRoot = join(__dirname, '..', '..');
const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');

for (const invocation of [1, 2]) {
  console.log(`Independent sensor-replay E2E invocation ${invocation}`);
  const result = spawnSync(
    python,
    ['-m', 'ai.verification.run_sensor_replay_emulator'],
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
  if ((result.status ?? 1) !== 0) {
    process.exit(result.status ?? 1);
  }
}
process.exit(0);
