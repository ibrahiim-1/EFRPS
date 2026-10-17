/**
 * Checkpoint: export the running push-registration Auth+Firestore emulators.
 */
import { spawnSync } from 'node:child_process';
import { mkdirSync, existsSync, readFileSync } from 'node:fs';

import {
  backendRoot,
  emulatorDataDir,
  exportMetadataPath,
  manifestPath,
} from './push_registration_android_demo_paths.mjs';

mkdirSync(emulatorDataDir, { recursive: true });

console.log(`Exporting running emulators to ${emulatorDataDir}`);
const quotedDir = JSON.stringify(emulatorDataDir);
const command = `npx firebase emulators:export ${quotedDir} --config firebase.push-registration-bridge.json --project demo-efrps-accounts --force`;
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

if (!existsSync(manifestPath)) {
  console.warn(
    `WARN: ${manifestPath} missing — export written but setup manifest not present.`,
  );
}

const meta = JSON.parse(readFileSync(exportMetadataPath, 'utf8'));
const version = meta.version ?? meta.emulatorVersion ?? '(unknown)';
console.log(`PASS: emulator export written (metadata version=${version}).`);
