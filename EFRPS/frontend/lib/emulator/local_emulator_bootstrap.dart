import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import 'local_emulator_auth_web_prepare.dart';
import 'local_emulator_config.dart';

/// Demo-only [FirebaseOptions] for the local Auth + Firestore emulators.
///
/// Deliberately distinct from live [DefaultFirebaseOptions]
/// (`efrps-development-35b58`). ApiKey/appId are placeholders accepted by the
/// Auth emulator — they are not cloud credentials.
FirebaseOptions localEmulatorFirebaseOptions(LocalEmulatorConfig config) {
  return FirebaseOptions(
    apiKey: 'demo-efrps-local-emulator-key',
    appId: '1:000000000000:web:localemulatordemo',
    messagingSenderId: '000000000000',
    projectId: config.projectId,
    authDomain: '${config.projectId}.firebaseapp.com',
    storageBucket: '${config.projectId}.appspot.com',
  );
}

/// Result of connecting to validated local emulators.
class LocalEmulatorBootstrap {
  const LocalEmulatorBootstrap({
    required this.config,
    required this.app,
    required this.auth,
    required this.firestore,
  });

  final LocalEmulatorConfig config;
  final FirebaseApp app;
  final FirebaseAuth auth;
  final FirebaseFirestore firestore;
}

/// Initialize Firebase against the demo project and connect Auth + Firestore
/// emulators. Disables Firestore persistent disk cache before any reads.
///
/// Auth persistence is set explicitly to [Persistence.LOCAL] via the Auth SDK
/// (separate from Firestore `persistenceEnabled: false`). Failures from
/// [FirebaseAuth.setPersistence] abort bootstrap — they are not ignored.
///
/// **Auth emulator refresh restore (web):** FlutterFire Auth web 6.3.0 only
/// auto-applies the sessionStorage emulator marker during plugin init when
/// `hostname == 'localhost' && kDebugMode`. Serve the emulator preview at
/// `http://localhost:<port>` (debug). Seeding that marker outside that path
/// would make `useAuthEmulator` early-return without binding before Auth init.
///
/// Throws [LocalEmulatorConfigException] (or wraps Firebase errors) rather than
/// falling back to the live development project.
/// How long a single bootstrap await may block before failing closed.
///
/// Local emulator binds should be near-instant; a hang usually means the
/// browser cannot reach Auth/Firestore or an SDK call never completed.
const Duration kLocalEmulatorBootstrapStageTimeout = Duration(seconds: 20);

Future<LocalEmulatorBootstrap> bootstrapLocalEmulators({
  LocalEmulatorConfig? config,
  FirebaseApp Function()? existingApp,
  void Function(String stage)? onStage,
  Duration stageTimeout = kLocalEmulatorBootstrapStageTimeout,
}) async {
  final resolved = config ?? LocalEmulatorConfig.defaults();
  if (resolved.projectId != kLocalEmulatorDemoProjectId) {
    throw LocalEmulatorConfigException(
      'Refusing bootstrap for project "${resolved.projectId}".',
    );
  }

  final authHost = resolved.authHost == '::1' ? '127.0.0.1' : resolved.authHost;
  final firestoreHost = resolved.firestoreHost == '::1'
      ? '127.0.0.1'
      : resolved.firestoreHost;
  final authEmulatorOrigin = 'http://$authHost:${resolved.authPort}';

  Future<T> runStage<T>(String stage, Future<T> Function() work) async {
    onStage?.call(stage);
    if (kDebugMode) {
      debugPrint('Local emulator bootstrap stage: $stage');
    }
    try {
      return await work().timeout(stageTimeout);
    } on TimeoutException {
      throw LocalEmulatorConfigException(
        'Timed out during "$stage" after ${stageTimeout.inSeconds}s. '
        'Confirm Auth ${resolved.authEndpoint} and Firestore '
        '${resolved.firestoreEndpoint} are running and reachable from '
        'http://localhost (this preview).',
      );
    }
  }

  // Prepare the FlutterFire Auth emulator marker only when auto-apply will
  // actually run (localhost + debug). See AuthEmulatorWebPrepareResult docs.
  onStage?.call('Preparing Auth emulator session marker');
  final webPrepare = prepareWebAuthEmulatorBeforeFirebaseInit(
    appName: defaultFirebaseAppName,
    emulatorOrigin: authEmulatorOrigin,
  );

  final FirebaseApp app;
  try {
    final existing = existingApp?.call();
    if (existing != null) {
      if (existing.options.projectId != resolved.projectId) {
        throw LocalEmulatorConfigException(
          'Existing Firebase app project "${existing.options.projectId}" '
          'does not match local emulator project "${resolved.projectId}".',
        );
      }
      app = existing;
    } else if (Firebase.apps.isNotEmpty) {
      final current = Firebase.app();
      if (current.options.projectId != resolved.projectId) {
        throw LocalEmulatorConfigException(
          'Firebase is already initialized for project '
          '"${current.options.projectId}". The local emulator entry point '
          'requires "$kLocalEmulatorDemoProjectId" and will not fall back '
          'to a live project.',
        );
      }
      app = current;
    } else {
      app = await runStage(
        'Initializing Firebase for ${resolved.projectId}',
        () => Firebase.initializeApp(
          options: localEmulatorFirebaseOptions(resolved),
        ),
      );
    }
  } on LocalEmulatorConfigException {
    rethrow;
  } catch (error) {
    throw LocalEmulatorConfigException(
      'Failed to initialize Firebase for the local emulator project: $error',
    );
  }

  if (app.options.projectId != kLocalEmulatorDemoProjectId) {
    throw LocalEmulatorConfigException(
      'Initialized project "${app.options.projectId}" is not the allowed '
      'demo emulator project.',
    );
  }

  final auth = FirebaseAuth.instanceFor(app: app);
  final firestore = FirebaseFirestore.instanceFor(app: app);

  // Disable durable offline persistence before any reads begin.
  // This does not disable Auth SDK persistence.
  onStage?.call('Disabling Firestore disk persistence');
  firestore.settings = const Settings(persistenceEnabled: false);

  try {
    await runStage(
      'Binding Auth emulator at ${resolved.authEndpoint}',
      () => auth.useAuthEmulator(authHost, resolved.authPort),
    );
    onStage?.call(
      'Binding Firestore emulator at ${resolved.firestoreEndpoint}',
    );
    firestore.useFirestoreEmulator(firestoreHost, resolved.firestorePort);
  } catch (error) {
    if (error is LocalEmulatorConfigException) {
      rethrow;
    }
    throw LocalEmulatorConfigException(
      'Failed to connect Auth/Firestore emulators at '
      '${resolved.authEndpoint} / ${resolved.firestoreEndpoint}: $error',
    );
  }

  // Persist the debug-web refresh marker only after a successful bind, and only
  // in debug (matching FlutterFire's write + auto-apply gating).
  onStage?.call('Confirming Auth emulator session marker');
  confirmWebAuthEmulatorSessionMarker(
    appName: app.name,
    emulatorOrigin: authEmulatorOrigin,
  );

  // Explicit LOCAL Auth persistence for same-origin refresh restore. Private
  // windows remain isolated by the browser storage partition. Failures are
  // fatal — do not claim LOCAL if setPersistence did not succeed.
  try {
    await runStage(
      'Setting Auth persistence to LOCAL',
      () => auth.setPersistence(Persistence.LOCAL),
    );
  } catch (error) {
    if (error is LocalEmulatorConfigException) {
      rethrow;
    }
    throw LocalEmulatorConfigException(
      'Failed to set Auth SDK persistence to LOCAL '
      '(Firestore disk cache remains disabled separately): $error',
    );
  }

  onStage?.call('Emulator bootstrap complete');
  if (kDebugMode) {
    debugPrint(
      'Local emulator bootstrap: project=${resolved.projectId} '
      'auth=${resolved.authEndpoint} firestore=${resolved.firestoreEndpoint} '
      'firestorePersistence=disabled authPersistence=LOCAL '
      'webHostname=${webPrepare.hostname} debugMode=${webPrepare.debugMode} '
      'seededAuthMarker=${webPrepare.seededSessionMarker} '
      'clearedStaleAuthMarker=${webPrepare.clearedStaleSessionMarker} '
      'canAutoApplyAuthEmulator=${webPrepare.canAutoApplyEmulatorBeforeInit}',
    );
  }

  return LocalEmulatorBootstrap(
    config: resolved,
    app: app,
    auth: auth,
    firestore: firestore,
  );
}
