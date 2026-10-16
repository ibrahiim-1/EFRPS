import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../auth/auth_models.dart';
import 'emergency_alert_push_feature.dart';
import 'emergency_alert_push_state.dart';
import 'push_installation_store.dart';
import 'push_messaging_adapter.dart';
import 'push_notification_payload.dart';
import 'push_registration_backend.dart';

/// Session-aware Android push registration + notification intake (Slice B1).
///
/// Explicit caretaker enable only — no startup permission spam. Fails closed
/// when the trusted registration backend is missing. Generation guards ensure
/// stale callbacks cannot register for a new account or deactivate a newer
/// binding.
///
/// Residual limits (documented): deactivation is best-effort. A missing or
/// expired cleanup credential is not replaced with the next account's token,
/// and the server registration can stay active. Notifications already accepted
/// by FCM cannot be recalled after sign-out. Sign-out does not wait forever.
class EmergencyAlertPushController extends ChangeNotifier {
  EmergencyAlertPushController({
    required AccountSessionController accountSession,
    required PushMessagingAdapter messaging,
    required PushRegistrationBackend registrationBackend,
    PushInstallationStore? installationStore,
    Duration deactivateTimeout = const Duration(seconds: 3),
  }) : _accountSession = accountSession,
       _messaging = messaging,
       _backend = registrationBackend,
       _installationStore = installationStore ?? MemoryPushInstallationStore(),
       _deactivateTimeout = deactivateTimeout {
    _accountSession.addListener(_onAccountChanged);
    _onAccountChanged();
  }

  final AccountSessionController _accountSession;
  final PushMessagingAdapter _messaging;
  final PushRegistrationBackend _backend;
  final PushInstallationStore _installationStore;
  final Duration _deactivateTimeout;

  EmergencyAlertPushState _state = const EmergencyAlertPushState.inactive();
  int _generation = 0;
  bool _disposed = false;
  bool _listenersBound = false;
  String? _lastHandledDedupeKey;
  String? _boundUid;
  String? _boundInstallationId;
  int? _boundBindingGeneration;

  StreamSubscription<String>? _tokenSub;
  StreamSubscription<PushRemoteMessage>? _foregroundSub;
  StreamSubscription<PushRemoteMessage>? _openedSub;

  /// Serializes auto-init so an older enable cannot override a later disable.
  bool _autoInitEngaged = false;
  bool _desiredAutoInit = false;
  int _desiredAutoInitGeneration = 0;
  Future<void> _autoInitQueue = Future<void>.value();

  EmergencyAlertPushState get state => _state;
  int get generation => _generation;

  /// Explicit caretaker action — never called automatically on startup.
  Future<void> enableNotifications() async {
    if (_disposed) {
      return;
    }
    if (!isEmergencyAlertPushRuntimeEligible) {
      _setState(const EmergencyAlertPushState.inactive());
      return;
    }
    final ready = _readyCaretaker();
    if (ready == null) {
      _setState(
        _state.copyWith(
          phase: EmergencyAlertPushPhase.failed,
          lastError: 'Ready active Caretaker required to enable notifications.',
        ),
      );
      return;
    }
    if (!_backend.isConfigured) {
      _setState(
        _state.copyWith(
          phase: EmergencyAlertPushPhase.backendUnavailable,
          lastError:
              'Push registration backend is unavailable. '
              'Notifications cannot be enabled yet.',
          clearRegistration: true,
        ),
      );
      return;
    }

    final gen = _generation;
    final uid = ready.uid;
    _setState(
      _state.copyWith(
        phase: EmergencyAlertPushPhase.enabling,
        clearLastError: true,
      ),
    );

    final permission = await _messaging.requestPermission();
    if (_stale(gen, uid)) {
      return;
    }
    if (permission != PushPermissionStatus.granted &&
        permission != PushPermissionStatus.provisional) {
      _setState(
        _state.copyWith(
          phase: EmergencyAlertPushPhase.permissionDenied,
          clearRegistration: true,
          lastError: 'Notification permission denied.',
        ),
      );
      return;
    }

    await _requestAutoInit(true, gen);
    if (_stale(gen, uid)) {
      await _requestAutoInit(false, gen);
      return;
    }

    final installationId = await _installationStore.getOrCreateInstallationId();
    if (_stale(gen, uid)) {
      await _requestAutoInit(false, gen);
      return;
    }
    final token = await _messaging.getToken();
    if (_stale(gen, uid)) {
      await _requestAutoInit(false, gen);
      return;
    }
    if (token == null || token.isEmpty) {
      await _requestAutoInit(false, gen);
      _setState(
        _state.copyWith(
          phase: EmergencyAlertPushPhase.failed,
          lastError: 'No FCM registration token available.',
          clearRegistration: true,
        ),
      );
      return;
    }

    try {
      final record = await _backend.upsertAndroidRegistration(
        projectId: emergencyAlertPushEnvironment,
        ownerUid: uid,
        installationId: installationId,
        registrationToken: token,
        androidAppId: kEmergencyAlertPushAndroidAppId,
      );
      if (_stale(gen, uid)) {
        await _abandonStaleRegistration(
          uid: uid,
          installationId: installationId,
          record: record,
        );
        await _requestAutoInit(false, gen);
        return;
      }
      _boundUid = uid;
      _boundInstallationId = installationId;
      _boundBindingGeneration = record.bindingGeneration;
      await _ensureMessageListeners();
      _setState(
        EmergencyAlertPushState(
          phase: EmergencyAlertPushPhase.registered,
          registration: record,
          installationId: installationId,
          foregroundBanner: _state.foregroundBanner,
          pendingNavigation: _state.pendingNavigation,
        ),
      );
    } catch (error) {
      if (_stale(gen, uid)) {
        return;
      }
      await _requestAutoInit(false, gen);
      _setState(
        _state.copyWith(
          phase: EmergencyAlertPushPhase.failed,
          lastError: 'Registration failed: $error',
          clearRegistration: true,
        ),
      );
    }
  }

  void dismissForegroundBanner() {
    if (_state.foregroundBanner == null) {
      return;
    }
    _setState(_state.copyWith(clearForegroundBanner: true));
  }

  void clearPendingNavigation() {
    if (_state.pendingNavigation == null) {
      return;
    }
    _setState(_state.copyWith(clearPendingNavigation: true));
  }

  /// Marks a payload as consumed for tap dedupe (successful or denied open).
  void markNavigationHandled(EmergencyAlertPushPayload payload) {
    _lastHandledDedupeKey = payload.dedupeKey;
    if (_state.pendingNavigation?.dedupeKey == payload.dedupeKey) {
      _setState(_state.copyWith(clearPendingNavigation: true));
    }
  }

  Future<void> consumeInitialMessageIfAny() async {
    if (!isEmergencyAlertPushRuntimeEligible || _disposed) {
      return;
    }
    final initial = await _messaging.getInitialMessage();
    if (initial == null || _disposed) {
      return;
    }
    _handleOpenMessage(initial);
  }

  AuthenticatedIdentity? _readyCaretaker() {
    final session = _accountSession.state;
    if (session is! AccountSessionReady) {
      return null;
    }
    if (session.profile.role != AccountRole.caretaker) {
      return null;
    }
    if (session.profile.status != AccountStatus.active) {
      return null;
    }
    return session.identity;
  }

  void _onAccountChanged() {
    if (_disposed) {
      return;
    }
    if (!isEmergencyAlertPushRuntimeEligible) {
      unawaited(_tearDownLocal(clearPending: true));
      _setState(const EmergencyAlertPushState.inactive());
      return;
    }

    final ready = _readyCaretaker();
    if (ready == null) {
      unawaited(_handleSignOutOrSwitch());
      return;
    }

    if (_boundUid != null && _boundUid != ready.uid) {
      unawaited(_handleSignOutOrSwitch(nextUid: ready.uid));
      return;
    }

    if (_state.phase == EmergencyAlertPushPhase.inactive ||
        _state.phase == EmergencyAlertPushPhase.registered &&
            _boundUid == ready.uid) {
      if (_state.phase == EmergencyAlertPushPhase.inactive) {
        _setState(
          const EmergencyAlertPushState(phase: EmergencyAlertPushPhase.idle),
        );
      }
      return;
    }

    if (_state.phase == EmergencyAlertPushPhase.inactive) {
      _setState(
        const EmergencyAlertPushState(phase: EmergencyAlertPushPhase.idle),
      );
    }
  }

  Future<void> _handleSignOutOrSwitch({String? nextUid}) async {
    final gen = ++_generation;
    final priorUid = _boundUid;
    final priorInstall = _boundInstallationId;
    final priorGen = _boundBindingGeneration;

    // Clear local state immediately so UI cannot stay "registered".
    _boundUid = null;
    _boundInstallationId = null;
    _boundBindingGeneration = null;
    _lastHandledDedupeKey = null;
    await _tearDownLocal(clearPending: true);
    if (_disposed || gen != _generation) {
      return;
    }
    _setState(
      EmergencyAlertPushState(
        phase: nextUid == null
            ? (isEmergencyAlertPushRuntimeEligible
                  ? EmergencyAlertPushPhase.idle
                  : EmergencyAlertPushPhase.inactive)
            : EmergencyAlertPushPhase.idle,
      ),
    );

    // Bounded best-effort backend deactivation — must not trap sign-out.
    if (priorUid != null &&
        priorInstall != null &&
        priorGen != null &&
        _backend.isConfigured) {
      try {
        await _backend
            .deactivateAndroidRegistration(
              projectId: emergencyAlertPushEnvironment,
              ownerUid: priorUid,
              installationId: priorInstall,
              bindingGeneration: priorGen,
            )
            .timeout(_deactivateTimeout);
      } catch (_) {
        // Residual: offline / timeout may leave an active server registration.
      }
    }
  }

  Future<void> _tearDownLocal({required bool clearPending}) async {
    await _tokenSub?.cancel();
    await _foregroundSub?.cancel();
    await _openedSub?.cancel();
    _tokenSub = null;
    _foregroundSub = null;
    _openedSub = null;
    _listenersBound = false;
    await _requestAutoInit(false, _generation);
    if (clearPending) {
      _state = _state.copyWith(
        clearForegroundBanner: true,
        clearPendingNavigation: true,
        clearRegistration: true,
        clearLastError: true,
      );
    }
  }

  Future<void> _ensureMessageListeners() async {
    if (_listenersBound) {
      return;
    }
    _listenersBound = true;
    _tokenSub = _messaging.onTokenRefresh.listen(_onTokenRefresh);
    _foregroundSub = _messaging.onForegroundMessage.listen(
      _handleForegroundMessage,
    );
    _openedSub = _messaging.onMessageOpenedApp.listen(_handleOpenMessage);
  }

  Future<void> _onTokenRefresh(String token) async {
    final gen = _generation;
    final uid = _boundUid;
    final install = _boundInstallationId;
    final priorBinding = _boundBindingGeneration;
    if (uid == null || install == null || !_backend.isConfigured) {
      return;
    }
    if (_readyCaretaker()?.uid != uid) {
      return;
    }
    try {
      final record = await _backend.upsertAndroidRegistration(
        projectId: emergencyAlertPushEnvironment,
        ownerUid: uid,
        installationId: install,
        registrationToken: token,
        androidAppId: kEmergencyAlertPushAndroidAppId,
      );
      if (_stale(gen, uid)) {
        await _abandonStaleRegistration(
          uid: uid,
          installationId: install,
          record: record,
        );
        return;
      }
      // Exact-generation: only adopt if we still own this install session.
      if (_boundBindingGeneration != priorBinding &&
          priorBinding != null &&
          record.bindingGeneration < (_boundBindingGeneration ?? 0)) {
        return;
      }
      _boundBindingGeneration = record.bindingGeneration;
      _setState(
        _state.copyWith(
          phase: EmergencyAlertPushPhase.registered,
          registration: record,
          installationId: install,
          clearLastError: true,
        ),
      );
    } catch (_) {
      // Leave prior registration visible; explicit retry via enable.
    }
  }

  void _handleForegroundMessage(PushRemoteMessage message) {
    final payload = parseEmergencyAlertPushPayload(message.data);
    if (payload == null) {
      return;
    }
    if (_readyCaretaker() == null) {
      return;
    }
    _setState(_state.copyWith(foregroundBanner: payload));
  }

  void _handleOpenMessage(PushRemoteMessage message) {
    final payload = parseEmergencyAlertPushPayload(message.data);
    if (payload == null) {
      return;
    }
    if (_lastHandledDedupeKey == payload.dedupeKey) {
      return;
    }
    if (_state.pendingNavigation?.dedupeKey == payload.dedupeKey) {
      return;
    }
    _setState(_state.copyWith(pendingNavigation: payload));
  }

  bool _stale(int gen, String expectedUid) {
    if (_disposed || gen != _generation) {
      return true;
    }
    final ready = _readyCaretaker();
    return ready == null || ready.uid != expectedUid;
  }

  /// Applies auto-init in order. A disable from an older generation does not
  /// override a newer generation that has already requested enable. Never
  /// touches messaging until this controller has requested enable.
  Future<void> _requestAutoInit(bool enabled, int generation) {
    if (!enabled && !_autoInitEngaged) {
      return Future<void>.value();
    }
    if (enabled) {
      if (_disposed || generation != _generation) {
        return Future<void>.value();
      }
      _autoInitEngaged = true;
      _desiredAutoInit = true;
      _desiredAutoInitGeneration = generation;
    } else {
      if (_desiredAutoInit &&
          _desiredAutoInitGeneration != generation &&
          _desiredAutoInitGeneration == _generation) {
        return Future<void>.value();
      }
      if (!_autoInitEngaged) {
        return Future<void>.value();
      }
      _desiredAutoInit = false;
    }
    final scheduled = _autoInitQueue.then((_) async {
      try {
        await _messaging.setAutoInitEnabled(_desiredAutoInit);
      } catch (_) {}
    });
    _autoInitQueue = scheduled;
    return scheduled;
  }

  /// Rolls back an upsert that completed after sign-out, switch, or dispose
  /// unless this session already adopted that exact binding.
  Future<void> _abandonStaleRegistration({
    required String uid,
    required String installationId,
    required PushRegistrationRecord record,
  }) async {
    if (_boundUid == uid &&
        _boundInstallationId == installationId &&
        _boundBindingGeneration == record.bindingGeneration) {
      return;
    }
    if (!_backend.isConfigured) {
      return;
    }
    try {
      await _backend
          .deactivateAndroidRegistration(
            projectId: emergencyAlertPushEnvironment,
            ownerUid: uid,
            installationId: installationId,
            bindingGeneration: record.bindingGeneration,
          )
          .timeout(_deactivateTimeout);
    } catch (_) {}
  }

  void _setState(EmergencyAlertPushState next) {
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation += 1;
    _accountSession.removeListener(_onAccountChanged);
    unawaited(_tearDownLocal(clearPending: true));
    super.dispose();
  }
}
