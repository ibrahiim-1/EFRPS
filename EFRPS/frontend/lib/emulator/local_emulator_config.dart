/// Fail-closed local Auth + Firestore emulator configuration.
///
/// Used only by [main_emulator.dart]. The normal [main.dart] entry point and
/// live [DefaultFirebaseOptions] are unchanged.
library;

/// Demo project shared by Auth, Firestore, and the Python publisher.
const String kLocalEmulatorDemoProjectId = 'demo-efrps-accounts';

/// Allowed loopback hostnames for emulator endpoints.
const Set<String> kLocalEmulatorLoopbackHosts = {
  'localhost',
  '127.0.0.1',
  '::1',
};

/// Parsed and validated local emulator endpoints.
class LocalEmulatorConfig {
  const LocalEmulatorConfig({
    required this.projectId,
    required this.firestoreHost,
    required this.firestorePort,
    required this.authHost,
    required this.authPort,
  });

  final String projectId;
  final String firestoreHost;
  final int firestorePort;
  final String authHost;
  final int authPort;

  String get firestoreEndpoint => _formatEndpoint(firestoreHost, firestorePort);

  String get authEndpoint => _formatEndpoint(authHost, authPort);

  /// Default local ports matching `backend/firebase.json` emulators block.
  factory LocalEmulatorConfig.defaults() {
    return LocalEmulatorConfig.parse(
      projectId: kLocalEmulatorDemoProjectId,
      firestoreHostPort: '127.0.0.1:8080',
      authHostPort: '127.0.0.1:9099',
    );
  }

  /// Validate project id and host:port pairs. Never accepts the live
  /// development project or non-loopback hosts.
  factory LocalEmulatorConfig.parse({
    required String projectId,
    required String firestoreHostPort,
    required String authHostPort,
  }) {
    final trimmedProject = projectId.trim();
    if (trimmedProject != kLocalEmulatorDemoProjectId) {
      throw LocalEmulatorConfigException(
        'Project "$trimmedProject" is not allowed for the local emulator '
        'entry point. Expected "$kLocalEmulatorDemoProjectId". '
        'Refusing to fall back to a live Firebase project.',
      );
    }
    if (trimmedProject == 'efrps-development-35b58') {
      throw LocalEmulatorConfigException(
        'Live development project is not allowed for local emulator startup.',
      );
    }

    final firestore = _parseHostPort(firestoreHostPort, label: 'Firestore');
    final auth = _parseHostPort(authHostPort, label: 'Auth');
    return LocalEmulatorConfig(
      projectId: trimmedProject,
      firestoreHost: firestore.$1,
      firestorePort: firestore.$2,
      authHost: auth.$1,
      authPort: auth.$2,
    );
  }
}

class LocalEmulatorConfigException implements Exception {
  LocalEmulatorConfigException(this.message);

  final String message;

  @override
  String toString() => 'LocalEmulatorConfigException: $message';
}

(String, int) _parseHostPort(String raw, {required String label}) {
  final value = raw.trim();
  if (value.isEmpty) {
    throw LocalEmulatorConfigException(
      '$label emulator host:port is required.',
    );
  }
  if (value.contains('://')) {
    throw LocalEmulatorConfigException(
      '$label emulator endpoint must be host:port without a URL scheme.',
    );
  }
  if (value.contains('/') || value.contains('?') || value.contains('#')) {
    throw LocalEmulatorConfigException(
      '$label emulator endpoint must not include path, query, or fragment.',
    );
  }
  if (value.contains('@')) {
    throw LocalEmulatorConfigException(
      '$label emulator endpoint must not include userinfo.',
    );
  }

  String host;
  String portText;
  if (value.startsWith('[')) {
    final close = value.indexOf(']');
    if (close <= 1 || close + 1 >= value.length || value[close + 1] != ':') {
      throw LocalEmulatorConfigException(
        '$label emulator endpoint IPv6 form must be [::1]:port.',
      );
    }
    host = value.substring(1, close);
    portText = value.substring(close + 2);
  } else {
    final colon = value.lastIndexOf(':');
    if (colon <= 0 || colon == value.length - 1) {
      throw LocalEmulatorConfigException(
        '$label emulator endpoint must be host:port (got "$value").',
      );
    }
    host = value.substring(0, colon);
    portText = value.substring(colon + 1);
  }

  final normalizedHost = host.trim().toLowerCase();
  if (!kLocalEmulatorLoopbackHosts.contains(normalizedHost)) {
    throw LocalEmulatorConfigException(
      '$label emulator host must be an exact loopback address '
      '(localhost / 127.0.0.1 / ::1), got "$host".',
    );
  }
  final port = int.tryParse(portText);
  if (port == null || port < 1 || port > 65535) {
    throw LocalEmulatorConfigException(
      '$label emulator port must be an integer 1..65535 (got "$portText").',
    );
  }
  return (normalizedHost == '::1' ? '::1' : normalizedHost, port);
}

String _formatEndpoint(String host, int port) {
  if (host == '::1') {
    return '[::1]:$port';
  }
  return '$host:$port';
}
