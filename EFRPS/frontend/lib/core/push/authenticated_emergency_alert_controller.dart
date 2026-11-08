import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import 'authenticated_emergency_incident_reader.dart';
import 'push_messaging_adapter.dart';
import 'push_notification_payload.dart';

enum AuthenticatedEmergencyPhase {
  idle,
  waitingForAccount,
  checking,
  visible,
  unavailable,
}

enum RecentEmergencyPhase { idle, loading, ready, unavailable }

/// Authorized notification/recent-incident navigation. Enrollment owns cleanup.
/// Never trusts message title/body as incident content or changes registration.
class AuthenticatedEmergencyAlertController extends ChangeNotifier {
  AuthenticatedEmergencyAlertController({
    required this.accountSession,
    required PushMessagingAdapter messaging,
    required this.reader,
    this.pollInterval = const Duration(seconds: 5),
  }) {
    if (pollInterval <= Duration.zero) {
      throw ArgumentError('Positive poll interval required.');
    }
    _knownUid = _identityUid;
    accountSession.addListener(_accountChanged);
    _foregroundSub = messaging.onForegroundMessage.listen(
      _foregroundMessage,
      onError: (Object _, StackTrace _) => _messageError(),
    );
    _openedSub = messaging.onMessageOpenedApp.listen(
      _openedMessage,
      onError: (Object _, StackTrace _) => _messageError(),
    );
    final initialEpoch = _epoch;
    unawaited(() async {
      try {
        final initial = await messaging.getInitialMessage().timeout(
          const Duration(seconds: 10),
        );
        if (!_disposed && initialEpoch == _epoch && initial != null) {
          _openedMessage(initial);
        }
      } catch (_) {
        if (!_disposed && initialEpoch == _epoch) _messageError();
      }
    }());
  }

  final AccountSessionController accountSession;
  final EmergencyIncidentReader reader;
  final Duration pollInterval;
  late final StreamSubscription<PushRemoteMessage> _foregroundSub, _openedSub;
  Timer? _poll;
  int _operation = 0, _epoch = 0;
  bool _disposed = false, _foreground = true;
  String? _knownUid;
  final _handled = <String>{};
  EmergencyAlertPushPayload? _banner, _pending;
  AuthorizedEmergencyIncident? _incident;
  AuthenticatedEmergencyPhase _phase = AuthenticatedEmergencyPhase.idle;
  int _recentOperation = 0;
  List<RecentEmergencyItem> _recentItems = const [];
  RecentEmergencyPhase _recentPhase = RecentEmergencyPhase.idle;

  List<RecentEmergencyItem> get recentItems => _recentItems;
  RecentEmergencyPhase get recentPhase => _recentPhase;
  bool get canLoadRecent =>
      !_disposed &&
      _foreground &&
      _readyUid != null &&
      reader is RecentEmergencyReader;

  void _clearRecent() {
    _recentOperation++;
    _recentItems = const [];
    _recentPhase = RecentEmergencyPhase.idle;
  }

  Future<void> loadRecent() async {
    if (!canLoadRecent) return;
    final uid = _readyUid!;
    final operation = ++_recentOperation;
    _recentItems = const [];
    _recentPhase = RecentEmergencyPhase.loading;
    notifyListeners();
    bool current() =>
        canLoadRecent && _readyUid == uid && operation == _recentOperation;
    try {
      final items = await (reader as RecentEmergencyReader).recent(uid: uid);
      if (!current()) return;
      _recentItems = List.unmodifiable(items);
      _recentPhase = RecentEmergencyPhase.ready;
    } catch (_) {
      if (!current()) return;
      _recentPhase = RecentEmergencyPhase.unavailable;
    }
    if (current()) notifyListeners();
  }

  void openRecent(RecentEmergencyItem item) {
    if (!canLoadRecent ||
        _recentPhase != RecentEmergencyPhase.ready ||
        !_recentItems.contains(item)) {
      return;
    }
    _pending = item.payload;
    _banner = null;
    _remember(item.payload);
    // Always authorize afresh; list rows never contain a cached view.
    unawaited(_load());
  }

  EmergencyAlertPushPayload? get banner => _banner;
  AuthorizedEmergencyIncident? get incident => _incident;
  AuthenticatedEmergencyPhase get phase => _phase;
  String? get openedAlertKey => _pending?.dedupeKey;

  String? get _identityUid => switch (accountSession.state) {
    AccountSessionReady(:final identity) ||
    AccountSessionProfileUnverified(:final identity) ||
    AccountSessionMissingProfile(:final identity) ||
    AccountSessionBlocked(:final identity) => identity.uid,
    AccountSessionFailure(:final identity) => identity?.uid,
    _ => null,
  };
  String? get _readyUid {
    final state = accountSession.state;
    return state is AccountSessionReady &&
            state.profile.role == AccountRole.caretaker &&
            state.profile.status == AccountStatus.active
        ? state.identity.uid
        : null;
  }

  EmergencyAlertPushPayload? _parse(PushRemoteMessage message) {
    const keys = {'pushDispatchId', 'linkId', 'fallDocumentId'};
    if (message.data.length != keys.length ||
        message.data.keys.any((key) => !keys.contains(key))) {
      return null;
    }
    return parseEmergencyAlertPushPayload(message.data);
  }

  void _foregroundMessage(PushRemoteMessage message) {
    if (_disposed || !_foreground || _readyUid == null) return;
    final payload = _parse(message);
    if (payload == null ||
        _handled.contains(payload.dedupeKey) ||
        _banner?.dedupeKey == payload.dedupeKey) {
      return;
    }
    _banner = payload;
    notifyListeners();
  }

  void _openedMessage(PushRemoteMessage message) {
    if (_disposed) return;
    final payload = _parse(message);
    if (payload == null || _handled.contains(payload.dedupeKey)) return;
    _remember(payload);
    _pending = payload;
    _banner = null;
    if (_readyUid != null && _foreground) {
      unawaited(_load());
    } else {
      _phase = AuthenticatedEmergencyPhase.waitingForAccount;
      notifyListeners();
    }
  }

  void _remember(EmergencyAlertPushPayload payload) {
    _handled.add(payload.dedupeKey);
    if (_handled.length > 32) _handled.remove(_handled.first);
  }

  void openBanner() {
    final payload = _banner;
    if (_disposed || payload == null) return;
    _pending = payload;
    _banner = null;
    _remember(payload);
    unawaited(_load());
  }

  void dismissBanner() {
    _banner = null;
    if (!_disposed) notifyListeners();
  }

  void closeIncident() {
    _operation++;
    _poll?.cancel();
    _pending = null;
    _incident = null;
    _phase = AuthenticatedEmergencyPhase.idle;
    if (!_disposed) notifyListeners();
  }

  void retry() {
    if (!_disposed && _pending != null) unawaited(_load());
  }

  void setForeground(bool value) {
    if (_disposed || value == _foreground) return;
    _foreground = value;
    _clearRecent();
    _operation++;
    _poll?.cancel();
    _incident = null;
    if (_pending != null) {
      _phase = AuthenticatedEmergencyPhase.checking;
      if (value) unawaited(_load());
    }
    notifyListeners();
  }

  void _accountChanged() {
    if (_disposed) return;
    _clearRecent();
    final uid = _identityUid;
    if (_knownUid != null && uid != _knownUid) {
      _epoch++;
      _banner = null;
      _pending = null;
      _handled.clear();
    }
    _knownUid = uid;
    _operation++;
    _poll?.cancel();
    _incident = null;
    if (_readyUid == null) {
      _banner = null;
      _phase = _pending == null
          ? AuthenticatedEmergencyPhase.idle
          : AuthenticatedEmergencyPhase.waitingForAccount;
    } else if (_pending != null && _foreground) {
      unawaited(_load());
    } else {
      _phase = AuthenticatedEmergencyPhase.idle;
    }
    notifyListeners();
  }

  Future<void> _load({bool refresh = false}) async {
    final uid = _readyUid, payload = _pending;
    if (_disposed || !_foreground || uid == null || payload == null) return;
    final operation = ++_operation;
    _poll?.cancel();
    // Keep the last authorized view while its scheduled access check is pending.
    if (!refresh) _incident = null;
    _phase = _incident == null
        ? AuthenticatedEmergencyPhase.checking
        : AuthenticatedEmergencyPhase.visible;
    notifyListeners();
    bool current() =>
        !_disposed &&
        _foreground &&
        _operation == operation &&
        _readyUid == uid &&
        _pending?.dedupeKey == payload.dedupeKey;
    try {
      final result = await reader.read(uid: uid, payload: payload);
      if (!current()) return;
      if (result.alert.caretakerId != uid ||
          result.alert.linkId != payload.linkId ||
          result.alert.fallDocumentId != payload.fallDocumentId) {
        throw const EmergencyIncidentReadFailure();
      }
      _incident = result;
      _phase = AuthenticatedEmergencyPhase.visible;
      _poll = Timer(pollInterval, () => unawaited(_load(refresh: true)));
    } catch (_) {
      if (!current()) return;
      _incident = null;
      _phase = AuthenticatedEmergencyPhase.unavailable;
      _clearRecent();
    }
    if (current()) notifyListeners();
  }

  void _messageError() {
    if (_disposed) return;
    _operation++;
    _poll?.cancel();
    _incident = null;
    _phase = AuthenticatedEmergencyPhase.unavailable;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _clearRecent();
    _operation++;
    _poll?.cancel();
    accountSession.removeListener(_accountChanged);
    unawaited(_foregroundSub.cancel());
    unawaited(_openedSub.cancel());
    _incident = null;
    _banner = null;
    _pending = null;
    super.dispose();
  }
}
