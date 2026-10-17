/**
 * Shared paths for the physical-Android push registration manual demo.
 * Auth 9260 + Firestore 8260 (same dedicated bridge stack).
 */
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { existsSync } from 'node:fs';

const __dirname = dirname(fileURLToPath(import.meta.url));
export const backendRoot = join(__dirname, '..');
export const efrpsRoot = join(backendRoot, '..');

export const demoDir = join(
  efrpsRoot,
  'ai',
  'evaluation',
  'FallResponse',
  'push_registration_android_demo',
);

export const emulatorDataDir = join(demoDir, 'emulator_data');
export const manifestPath = join(demoDir, 'demo_manifest.json');
export const exportMetadataPath = join(
  emulatorDataDir,
  'firebase-export-metadata.json',
);

export const FIRESTORE_PORT = 8260;
export const AUTH_PORT = 9260;
export const BRIDGE_PORT = 18260;

/**
 * Fail clearly when a saved demo manifest exists but the required Auth+Firestore
 * emulator export is missing — never silently reseed new identities.
 */
export function assertManifestExportConsistency() {
  const hasManifest = existsSync(manifestPath);
  const hasExport = existsSync(exportMetadataPath);
  if (hasManifest && !hasExport) {
    console.error(
      'ERROR: demo_manifest.json exists but the required emulator export is missing.\n' +
        `  manifest: ${manifestPath}\n` +
        `  expected: ${exportMetadataPath}\n` +
        'Refusing to start or reseed. Restore emulator_data from backup, or archive\n' +
        'push_registration_android_demo explicitly before creating a fresh demo (new Auth UIDs).',
    );
    process.exit(2);
  }
  return { hasManifest, hasExport };
}
