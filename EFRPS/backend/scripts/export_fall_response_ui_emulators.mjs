/**
 * Checkpoint: export the running fall-response UI Auth+Firestore emulators
 * into ui_demo/emulator_data (overwrites prior export in that folder only).
 *
 * Use after setup and after meaningful manual-test changes. Does not stop
 * emulators. --export-on-exit is separate and only runs on graceful shutdown.
 */
import { spawnSync } from 'node:child_process';
import { mkdirSync, existsSync, readFileSync } from 'node:fs';

import {
  assertManifestExportConsistency,
  backendRoot,
  emulatorDataDir,
  exportMetadataPath,
  manifestPath,
} from './fall_response_ui_paths.mjs';

mkdirSync(emulatorDataDir, { recursive: true });

console.log(`Exporting running emulators to ${emulatorDataDir}`);
console.log(
  'Note: this is an explicit checkpoint. Crash/forced kill does not export.',
);

// Single shell command: Windows paths may contain `#` / spaces; avoid npx.cmd
// spawn EINVAL quirks from argv arrays with shell:false.
const quotedDir = JSON.stringify(emulatorDataDir);
const command = `npx firebase emulators:export ${quotedDir} --project demo-efrps-accounts --force`;
const result = spawnSync(command, {
  cwd: backendRoot,
  env: process.env,
  stdio: 'inherit',
  shell: true,
});

if ((result.status ?? 1) !== 0) {
  process.exit(result.status ?? 1);
}

if (!existsSync(exportMetadataPath)) {
  console.error(
    `ERROR: export finished but ${exportMetadataPath} is missing.`,
  );
  process.exit(2);
}

const meta = JSON.parse(readFileSync(exportMetadataPath, 'utf8'));
const version = meta.version ?? meta.emulatorVersion ?? '(unknown)';
console.log(`PASS: emulator export written (metadata version=${version}).`);
if (existsSync(manifestPath)) {
  assertManifestExportConsistency();
  console.log('PASS: demo_manifest.json and emulator export are both present.');
}
