import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'push_messaging_adapter.dart';

/// Development Firebase project this probe is allowed to contact.
const String kFcmTokenProbeProjectId = 'efrps-development-35b58';

/// Android application id already bound in google-services.json.
const String kFcmTokenProbeApplicationId = 'com.example.efrps_mobile';

/// mobilesdk_app_id for [kFcmTokenProbeApplicationId] in that project.
const String kFcmTokenProbeAndroidAppId =
    '1:812629812233:android:90257395ca22fca6ef44d8';

const String kFcmTokenProbeBanner =
    'Real FCM token test — no emergency dispatch';

const String kFcmDeliveryTestTitle = 'FCM notification delivery test';

const String kFcmCopyTokenLabel = 'Copy token for Firebase Console';

const String kFcmOpenedFromTestNotification = 'Opened from test notification';

const String kFcmDeliveryCheckExplanation =
    'A foreground receipt and an Android notification are different checks. '
    'This screen records a message that arrives while the app is open. '
    'It does not create a local notification. '
    'Android displays the notification itself when the app is in the background. '
    'An on-screen banner is not required for the foreground check.';

/// How long permission + token acquisition may run before failing closed.
const Duration kFcmTokenProbeTimeout = Duration(seconds: 20);

enum FcmTokenProbePhase {
  idle,
  requestingPermission,
  acquiring,
  obtained,
  denied,
  failed,
}

/// Result of the bounded attempt to persist auto-init off.
///
/// [notAttempted] is the state before that call. A timeout or failure does
/// not prove the previously saved setting changed.
enum FcmAutoInitCleanup { notAttempted, disabled, timedOut, failed }

/// Narrow Firebase Messaging surface for a token probe.
///
/// Implementations must not subscribe to topics, send messages, or write
/// registration documents. [getToken] is explicit and must not require
/// enabling auto-init.
abstract class FcmTokenSource {
  Future<PushPermissionStatus> currentPermission();

  Future<PushPermissionStatus> requestPermission();

  /// Saved auto-init flag. Null when the SDK value cannot be read.
  ///
  /// Manifest `firebase_messaging_auto_init_enabled=false` does not override
  /// a value previously saved by [setAutoInitEnabled].
  bool? readPersistedAutoInit();

  Future<void> setAutoInitEnabled(bool enabled);

  Future<String?> getToken();

  /// Messages received while this process is in the foreground.
  Stream<FcmObservedMessage> get onForegroundMessage;

  /// Notification taps that resume a background process.
  Stream<FcmObservedMessage> get onMessageOpenedApp;

  /// Notification tap that launched a terminated process. Null when none.
  Future<FcmObservedMessage?> getInitialMessage();
}

/// Notification fields only. Data payload keys are not copied.
class FcmObservedMessage {
  const FcmObservedMessage({this.messageId, this.title, this.body});

  final String? messageId;
  final String? title;
  final String? body;
}

enum FcmDeliveryKind { foreground, openedFromBackground, openedFromColdStart }

class FcmDeliveryReceipt {
  const FcmDeliveryReceipt({
    required this.kind,
    required this.receivedAt,
    this.messageId,
    this.title,
    this.body,
  });

  final FcmDeliveryKind kind;
  final DateTime receivedAt;
  final String? messageId;
  final String? title;
  final String? body;

  String get messageIdLabel => _label(messageId);
  String get titleLabel => _label(title);
  String get bodyLabel => _label(body);

  static String _label(String? value) {
    if (value == null || value.isEmpty) {
      return '(none)';
    }
    return value;
  }
}

/// Copies the in-memory token. Implementations must not log [value].
abstract class FcmTokenClipboard {
  Future<void> copy(String value);
}

class SystemFcmTokenClipboard implements FcmTokenClipboard {
  @override
  Future<void> copy(String value) {
    return Clipboard.setData(ClipboardData(text: value));
  }
}

/// Real `firebase_messaging` 16.7.0 calls. No message listeners.
class FirebaseFcmTokenSource implements FcmTokenSource {
  FirebaseFcmTokenSource({FirebaseMessaging? messaging})
    : _messaging = messaging ?? FirebaseMessaging.instance;

  final FirebaseMessaging _messaging;

  @override
  Future<PushPermissionStatus> currentPermission() async {
    final settings = await _messaging.getNotificationSettings();
    return _map(settings.authorizationStatus);
  }

  @override
  Future<PushPermissionStatus> requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );
    return _map(settings.authorizationStatus);
  }

  @override
  bool? readPersistedAutoInit() {
    try {
      return _messaging.isAutoInitEnabled;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setAutoInitEnabled(bool enabled) {
    if (enabled) {
      return Future<void>.error(
        StateError('This probe does not enable FCM auto-init.'),
      );
    }
    return _messaging.setAutoInitEnabled(false);
  }

  @override
  Future<String?> getToken() => _messaging.getToken();

  @override
  Stream<FcmObservedMessage> get onForegroundMessage =>
      FirebaseMessaging.onMessage.map(_observe);

  @override
  Stream<FcmObservedMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp.map(_observe);

  @override
  Future<FcmObservedMessage?> getInitialMessage() async {
    final message = await _messaging.getInitialMessage();
    if (message == null) {
      return null;
    }
    return _observe(message);
  }

  FcmObservedMessage _observe(RemoteMessage message) {
    return FcmObservedMessage(
      messageId: message.messageId,
      title: message.notification?.title,
      body: message.notification?.body,
    );
  }

  PushPermissionStatus _map(AuthorizationStatus status) {
    switch (status) {
      case AuthorizationStatus.authorized:
        return PushPermissionStatus.granted;
      case AuthorizationStatus.provisional:
        return PushPermissionStatus.provisional;
      case AuthorizationStatus.denied:
      case AuthorizationStatus.deniedPermanently:
        return PushPermissionStatus.denied;
      case AuthorizationStatus.notDetermined:
        return PushPermissionStatus.notDetermined;
    }
  }
}

/// First 12 hex chars of SHA-256. Not reversible to the token in the UI.
String fcmTokenFingerprint(String token) {
  final digest = _sha256(utf8.encode(token));
  final hex = digest
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return hex.substring(0, 12);
}

/// SHA-256 for token fingerprints. Local so this probe adds no package.
Uint8List _sha256(List<int> message) {
  const k = <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];
  int rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;
  final length = message.length;
  final bitLength = length * 8;
  final withPad = message.length + 1;
  var zeroPad = (64 - ((withPad + 8) % 64)) % 64;
  final padded = Uint8List(withPad + zeroPad + 8);
  padded.setRange(0, length, message);
  padded[length] = 0x80;
  final hi = (bitLength ~/ 0x100000000) & 0xffffffff;
  final lo = bitLength & 0xffffffff;
  final end = padded.length;
  padded[end - 8] = (hi >>> 24) & 0xff;
  padded[end - 7] = (hi >>> 16) & 0xff;
  padded[end - 6] = (hi >>> 8) & 0xff;
  padded[end - 5] = hi & 0xff;
  padded[end - 4] = (lo >>> 24) & 0xff;
  padded[end - 3] = (lo >>> 16) & 0xff;
  padded[end - 2] = (lo >>> 8) & 0xff;
  padded[end - 1] = lo & 0xff;

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;
  final w = List<int>.filled(64, 0);

  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      final j = offset + (i * 4);
      w[i] =
          (padded[j] << 24) |
          (padded[j + 1] << 16) |
          (padded[j + 2] << 8) |
          padded[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e) & g);
      final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  final out = Uint8List(32);
  final words = [h0, h1, h2, h3, h4, h5, h6, h7];
  for (var i = 0; i < words.length; i++) {
    out[i * 4] = (words[i] >>> 24) & 0xff;
    out[i * 4 + 1] = (words[i] >>> 16) & 0xff;
    out[i * 4 + 2] = (words[i] >>> 8) & 0xff;
    out[i * 4 + 3] = words[i] & 0xff;
  }
  return out;
}

/// Explicit token probe and delivery observer.
///
/// Does not register a device, send a notification, or open clinical records.
/// The raw token is kept in memory for an explicit copy and is never logged.
class FcmTokenProbeController extends ChangeNotifier {
  FcmTokenProbeController({
    required FcmTokenSource source,
    FcmTokenClipboard? clipboard,
    DateTime Function()? clock,
    Duration timeout = kFcmTokenProbeTimeout,
  }) : _source = source,
       _clipboard = clipboard ?? SystemFcmTokenClipboard(),
       _clock = clock ?? DateTime.now,
       _timeout = timeout;

  final FcmTokenSource _source;
  final FcmTokenClipboard _clipboard;
  final DateTime Function() _clock;
  final Duration _timeout;

  FcmTokenProbePhase _phase = FcmTokenProbePhase.idle;
  PushPermissionStatus _permission = PushPermissionStatus.notDetermined;
  String? _fingerprint;
  String? _failure;
  bool? _persistedAutoInit;
  FcmAutoInitCleanup _autoInitCleanup = FcmAutoInitCleanup.notAttempted;
  String? _token;
  bool _tokenCopied = false;
  final List<FcmDeliveryReceipt> _foregroundReceipts = <FcmDeliveryReceipt>[];
  FcmDeliveryReceipt? _openedReceipt;
  String? _coldStartNote;
  StreamSubscription<FcmObservedMessage>? _foregroundSub;
  StreamSubscription<FcmObservedMessage>? _openedSub;
  int _generation = 0;
  int _observationGeneration = 0;
  bool _disposed = false;

  FcmTokenProbePhase get phase => _phase;
  PushPermissionStatus get permission => _permission;
  String? get fingerprint => _fingerprint;
  String? get failure => _failure;

  /// Auto-init value observed before this probe tries to persist it off.
  bool? get persistedAutoInit => _persistedAutoInit;
  FcmAutoInitCleanup get autoInitCleanup => _autoInitCleanup;
  bool get tokenObtained => _phase == FcmTokenProbePhase.obtained;
  bool get canCopyToken => _token != null && _token!.isNotEmpty;
  bool get tokenCopied => _tokenCopied;
  List<FcmDeliveryReceipt> get foregroundReceipts =>
      List<FcmDeliveryReceipt>.unmodifiable(_foregroundReceipts);
  FcmDeliveryReceipt? get openedReceipt => _openedReceipt;
  bool get openedFromTestNotification => _openedReceipt != null;
  String? get coldStartNote => _coldStartNote;

  /// Reads permission and the saved auto-init flag. Does not prompt or get a token.
  Future<void> loadPermission() async {
    final gen = _generation;
    try {
      final permission = await _source.currentPermission();
      final persisted = _source.readPersistedAutoInit();
      if (!_current(gen)) {
        return;
      }
      _permission = permission;
      _persistedAutoInit = persisted;
      _notify();
    } catch (_) {
      if (!_current(gen)) {
        return;
      }
      _failure = 'Could not read notification permission.';
      _notify();
    }
  }

  /// User action: permission, then one explicit [FcmTokenSource.getToken].
  ///
  /// Does not call `setAutoInitEnabled(true)`. A cached token is still a
  /// successful read. After the terminal UI update, a bounded
  /// `setAutoInitEnabled(false)` runs so this probe does not leave auto-init
  /// on. That call is not required for [getToken], and its timeout does not
  /// change an already terminal phase.
  Future<void> acquireToken() async {
    if (_disposed ||
        _phase == FcmTokenProbePhase.requestingPermission ||
        _phase == FcmTokenProbePhase.acquiring) {
      return;
    }
    final gen = ++_generation;
    _token = null;
    _tokenCopied = false;
    _fingerprint = null;
    _failure = null;
    _autoInitCleanup = FcmAutoInitCleanup.notAttempted;
    _persistedAutoInit = _source.readPersistedAutoInit();
    _phase = FcmTokenProbePhase.requestingPermission;
    _notify();

    try {
      final permission = await _source.requestPermission().timeout(_timeout);
      if (!_current(gen)) {
        return;
      }
      _permission = permission;
      if (permission != PushPermissionStatus.granted &&
          permission != PushPermissionStatus.provisional) {
        _enterTerminal(
          gen,
          phase: FcmTokenProbePhase.denied,
          failure: 'Notification permission was not granted.',
        );
        await _boundedDisableAutoInit(gen);
        return;
      }

      _phase = FcmTokenProbePhase.acquiring;
      _notify();
      final token = await _source.getToken().timeout(_timeout);
      if (!_current(gen)) {
        return;
      }
      if (token == null || token.isEmpty) {
        _enterTerminal(
          gen,
          phase: FcmTokenProbePhase.failed,
          failure: 'Firebase Messaging did not return a token.',
        );
      } else {
        _token = token;
        _fingerprint = fcmTokenFingerprint(token);
        _enterTerminal(gen, phase: FcmTokenProbePhase.obtained);
        if (kDebugMode && _current(gen)) {
          debugPrint(
            'FcmTokenProbe token available fingerprint=$_fingerprint '
            'project=$kFcmTokenProbeProjectId '
            '(may be cached; token not logged)',
          );
        }
      }
    } on TimeoutException {
      if (!_current(gen)) {
        return;
      }
      _enterTerminal(
        gen,
        phase: FcmTokenProbePhase.failed,
        failure: 'Timed out before a token was obtained.',
      );
    } catch (_) {
      if (!_current(gen)) {
        return;
      }
      _enterTerminal(
        gen,
        phase: FcmTokenProbePhase.failed,
        failure: 'Token request failed.',
      );
    }
    await _boundedDisableAutoInit(gen);
  }

  void _enterTerminal(
    int gen, {
    required FcmTokenProbePhase phase,
    String? failure,
  }) {
    if (!_current(gen)) {
      return;
    }
    _phase = phase;
    _failure = failure;
    _notify();
  }

  bool _current(int gen) => !_disposed && gen == _generation;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Persists auto-init off without blocking the terminal phase.
  ///
  /// The phase is already terminal when this is called. A hang is capped by
  /// [_timeout]. A completion for an older [gen] does not change a newer attempt.
  Future<void> _boundedDisableAutoInit(int gen) async {
    if (!_current(gen)) {
      return;
    }
    final pending = _source.setAutoInitEnabled(false);
    // Listen so a completion after this wait cannot become an unhandled error.
    // That later completion does not revise the result recorded below.
    unawaited(pending.then<void>((_) {}, onError: (_) {}));
    try {
      await pending.timeout(_timeout);
      if (!_current(gen)) {
        return;
      }
      _autoInitCleanup = FcmAutoInitCleanup.disabled;
    } on TimeoutException {
      if (!_current(gen)) {
        return;
      }
      _autoInitCleanup = FcmAutoInitCleanup.timedOut;
    } catch (_) {
      if (!_current(gen)) {
        return;
      }
      _autoInitCleanup = FcmAutoInitCleanup.failed;
    }
    _notify();
  }

  /// Copies the current in-memory token. Does nothing when this attempt has none.
  ///
  /// The token is not written to logs, files, or the registration bridge.
  Future<bool> copyToken() async {
    final gen = _generation;
    final token = _token;
    if (!_current(gen) || token == null || token.isEmpty) {
      return false;
    }
    try {
      await _clipboard.copy(token).timeout(_timeout);
    } catch (_) {
      return false;
    }
    if (!_current(gen) || _token != token) {
      return false;
    }
    _tokenCopied = true;
    _notify();
    return true;
  }

  /// Subscribes to foreground receipt and notification-open events.
  ///
  /// A null cold-start result does not count as an open. The previous
  /// subscriptions are cancelled before new ones are attached. Later events
  /// for an older subscription are ignored.
  Future<void> startDeliveryObservation() async {
    if (_disposed) {
      return;
    }
    final gen = ++_observationGeneration;
    final previousForeground = _foregroundSub;
    final previousOpened = _openedSub;
    _foregroundSub = null;
    _openedSub = null;
    await previousForeground?.cancel();
    await previousOpened?.cancel();
    if (!_observing(gen)) {
      return;
    }
    _foregroundSub = _source.onForegroundMessage.listen((message) {
      _recordDelivery(gen, message, FcmDeliveryKind.foreground);
    });
    _openedSub = _source.onMessageOpenedApp.listen((message) {
      _recordDelivery(gen, message, FcmDeliveryKind.openedFromBackground);
    });
    if (!_observing(gen)) {
      await _foregroundSub?.cancel();
      await _openedSub?.cancel();
      _foregroundSub = null;
      _openedSub = null;
      return;
    }
    try {
      final initial = await _source.getInitialMessage().timeout(_timeout);
      if (!_observing(gen)) {
        return;
      }
      if (initial != null) {
        _recordDelivery(gen, initial, FcmDeliveryKind.openedFromColdStart);
      }
    } on TimeoutException {
      if (!_observing(gen)) {
        return;
      }
      _coldStartNote =
          'Timed out before a cold-start notification could be read.';
      _notify();
    } catch (_) {
      if (!_observing(gen)) {
        return;
      }
      _coldStartNote = 'Could not read a cold-start notification.';
      _notify();
    }
  }

  void _recordDelivery(
    int gen,
    FcmObservedMessage message,
    FcmDeliveryKind kind,
  ) {
    if (!_observing(gen)) {
      return;
    }
    final receipt = FcmDeliveryReceipt(
      kind: kind,
      receivedAt: _clock(),
      messageId: message.messageId,
      title: message.title,
      body: message.body,
    );
    if (kind == FcmDeliveryKind.foreground) {
      _foregroundReceipts.insert(0, receipt);
      if (_foregroundReceipts.length > 5) {
        _foregroundReceipts.removeLast();
      }
    } else {
      _openedReceipt = receipt;
    }
    _notify();
  }

  bool _observing(int gen) => !_disposed && gen == _observationGeneration;

  @override
  void dispose() {
    _generation++;
    _observationGeneration++;
    _token = null;
    _disposed = true;
    final foreground = _foregroundSub;
    final opened = _openedSub;
    _foregroundSub = null;
    _openedSub = null;
    unawaited(foreground?.cancel());
    unawaited(opened?.cancel());
    super.dispose();
  }
}
