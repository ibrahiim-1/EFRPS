import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import '../patient_records/records_access_models.dart';
import 'emergency_alert_errors.dart';
import 'emergency_alert_feature.dart';
import 'emergency_alert_models.dart';
import 'emergency_alert_observation.dart';
import 'emergency_alert_schema.dart';
import 'emergency_alert_service.dart';

/// Lifecycle-managed latest-20 emergency alert inbox for one linked patient.
///
/// Requires Ready Caretaker + server-confirmed access to the exact relationship.
/// Patient self-access never authorizes this controller. Cache/pending
/// snapshots never display alerts or open-detail actions as confirmed.
///
/// Subscriptions are gated by a controller-owned monotonically increasing
/// token (independent of [RecordsAccessController] generation). Invalidation
/// happens before cancel/clear/deny/replace/dispose so late callbacks cannot
/// restore content after access loss or terminal errors.
class EmergencyAlertController extends ChangeNotifier {
  EmergencyAlertController({required EmergencyAlertService service})
    : _service = service;

  final EmergencyAlertService _service;

  StreamSubscription<EmergencyAlertListObservation>? _sub;

  /// Monotonic subscription token; bumped before every cancel/invalidate.
  int _subscriptionToken = 0;

  int _bindGeneration = -1;
  String? _boundUid;
  String? _boundPatientId;
  String? _boundLinkId;
  bool _disposed = false;

  EmergencyAlertViewPhase _phase = EmergencyAlertViewPhase.loading;
  List<EmergencyAlert> _confirmedAlerts = const [];
  Object? _error;
  EmergencyAlertListObservation? _lastObservation;

  EmergencyAlertViewPhase get phase => _phase;

  /// Server-confirmed alerts only; empty while loading/cached/denied.
  List<EmergencyAlert> get confirmedAlerts => _confirmedAlerts;

  Object? get error => _error;

  EmergencyAlertListObservation? get lastObservation => _lastObservation;

  String? get boundUid => _boundUid;

  String? get boundLinkId => _boundLinkId;

  String? get boundPatientId => _boundPatientId;

  /// True only while a live listen is attached (false after error/done/cancel).
  bool get hasActiveSubscription => _sub != null;

  @visibleForTesting
  int get debugSubscriptionToken => _subscriptionToken;

  bool get canOpenAlertDetail =>
      _phase == EmergencyAlertViewPhase.populated &&
      _confirmedAlerts.isNotEmpty;

  /// Whether [alert] is still in the current confirmed result for the bound
  /// caretaker/patient/link scope.
  bool containsConfirmedAlert(EmergencyAlert alert) {
    if (!canOpenAlertDetail) {
      return false;
    }
    for (final item in _confirmedAlerts) {
      if (item.fallDocumentId == alert.fallDocumentId &&
          item.alertId == alert.alertId &&
          item.patientId == alert.patientId &&
          item.caretakerId == alert.caretakerId &&
          item.linkId == alert.linkId &&
          item.patientId == _boundPatientId &&
          item.caretakerId == _boundUid &&
          item.linkId == _boundLinkId) {
        return true;
      }
    }
    return false;
  }

  /// Bind or rebind to the current records-access grant.
  ///
  /// No-ops (and clears) when the feature flag is off, grant is not caretaker,
  /// or relationship is absent/mismatched. After a terminated subscription,
  /// same-scope recovery always creates a fresh watch.
  void bind({
    required int accessGeneration,
    required RecordsAccessState accessState,
  }) {
    if (_disposed) {
      return;
    }
    if (!isEmergencyAlertInboxEnabled) {
      clear(reason: 'feature_off');
      return;
    }
    if (accessState is! RecordsAccessAuthorized) {
      if (accessState is RecordsAccessLoading) {
        _setLoading();
        return;
      }
      if (accessState is RecordsAccessDenied) {
        _setDenied(accessState.message ?? 'Emergency alert access denied.');
        return;
      }
      clear(reason: 'unverified');
      return;
    }

    final grant = accessState.grant;
    if (!grant.isCaretakerView || grant.relationship == null) {
      // Patient self-access must never authorize the inbox.
      _setDenied('Emergency alerts are available to linked caretakers only.');
      return;
    }
    final relationship = grant.relationship!;
    if (!relationship.isActive ||
        relationship.patientId != grant.patientId ||
        relationship.caretakerId != grant.identity.uid) {
      _setDenied('Link access for emergency alerts is not confirmed.');
      return;
    }

    final sameScope =
        _bindGeneration == accessGeneration &&
        _boundUid == grant.identity.uid &&
        _boundPatientId == grant.patientId &&
        _boundLinkId == relationship.linkId &&
        hasActiveSubscription;
    if (sameScope) {
      return;
    }

    _startWatch(
      accessGeneration: accessGeneration,
      identity: grant.identity,
      patientId: grant.patientId,
      caretakerId: grant.identity.uid,
      linkId: relationship.linkId,
    );
  }

  /// Intentional retry after a non-permission terminal failure.
  ///
  /// Requires the bound UID/patient/link scope to still be present. Does not
  /// auto-loop. Permission denial must recover via revalidated [bind] only.
  void retry() {
    if (_disposed) {
      return;
    }
    if (_phase != EmergencyAlertViewPhase.unavailable &&
        _phase != EmergencyAlertViewPhase.failed) {
      return;
    }
    final uid = _boundUid;
    final patientId = _boundPatientId;
    final linkId = _boundLinkId;
    if (uid == null || patientId == null || linkId == null) {
      return;
    }
    if (_bindGeneration < 0) {
      return;
    }
    _startWatch(
      accessGeneration: _bindGeneration,
      identity: AuthenticatedIdentity(uid: uid),
      patientId: patientId,
      caretakerId: uid,
      linkId: linkId,
    );
  }

  void clear({String reason = 'cleared'}) {
    if (_disposed) {
      return;
    }
    _invalidateActiveSubscription();
    _bindGeneration = -1;
    _boundUid = null;
    _boundPatientId = null;
    _boundLinkId = null;
    _lastObservation = null;
    _confirmedAlerts = const [];
    _error = null;
    _phase = EmergencyAlertViewPhase.loading;
    notifyListeners();
  }

  /// Test-only: deliver an observation as if from subscription [token].
  ///
  /// Distinguishes token-guard behavior from real Firestore stream delivery.
  @visibleForTesting
  void debugDeliverObservation(
    int token,
    EmergencyAlertListObservation observation,
  ) {
    if (!_accepts(
      token,
      _boundUid ?? '',
      _boundPatientId ?? '',
      _boundLinkId ?? '',
    )) {
      return;
    }
    _applyObservation(observation);
  }

  /// Test-only: deliver an error as if from subscription [token].
  @visibleForTesting
  void debugDeliverError(int token, Object error) {
    if (!_accepts(
      token,
      _boundUid ?? '',
      _boundPatientId ?? '',
      _boundLinkId ?? '',
    )) {
      return;
    }
    _applyStreamFailure(error);
  }

  /// Test-only: simulate stream completion for subscription [token].
  @visibleForTesting
  void debugDeliverDone(int token) {
    if (!_accepts(
      token,
      _boundUid ?? '',
      _boundPatientId ?? '',
      _boundLinkId ?? '',
    )) {
      return;
    }
    _applyStreamDone();
  }

  void _setLoading() {
    _invalidateActiveSubscription();
    _confirmedAlerts = const [];
    _error = null;
    _lastObservation = null;
    _phase = EmergencyAlertViewPhase.loading;
    notifyListeners();
  }

  void _setDenied(String message) {
    _invalidateActiveSubscription();
    _confirmedAlerts = const [];
    _lastObservation = null;
    _error = EmergencyAlertException(
      EmergencyAlertFailureCode.permissionDenied,
      message,
    );
    _phase = EmergencyAlertViewPhase.denied;
    notifyListeners();
  }

  void _invalidateActiveSubscription() {
    _subscriptionToken += 1;
    final sub = _sub;
    _sub = null;
    unawaited(sub?.cancel());
  }

  void _startWatch({
    required int accessGeneration,
    required AuthenticatedIdentity identity,
    required String patientId,
    required String caretakerId,
    required String linkId,
  }) {
    _invalidateActiveSubscription();

    _bindGeneration = accessGeneration;
    _boundUid = identity.uid;
    _boundPatientId = patientId;
    _boundLinkId = linkId;
    _confirmedAlerts = const [];
    _error = null;
    _lastObservation = null;
    _phase = EmergencyAlertViewPhase.loading;
    notifyListeners();

    final token = _subscriptionToken;
    final uid = identity.uid;
    final scopedPatient = patientId;
    final scopedLink = linkId;

    _sub = _service
        .watchLatestAlerts(
          identity: identity,
          patientId: patientId,
          caretakerId: caretakerId,
          linkId: linkId,
          limit: EmergencyAlertFields.listLimit,
        )
        .listen(
          (observation) {
            if (!_accepts(token, uid, scopedPatient, scopedLink)) {
              return;
            }
            _applyObservation(observation);
          },
          onError: (Object error, StackTrace _) {
            if (!_accepts(token, uid, scopedPatient, scopedLink)) {
              return;
            }
            _applyStreamFailure(error);
          },
          onDone: () {
            if (!_accepts(token, uid, scopedPatient, scopedLink)) {
              return;
            }
            _applyStreamDone();
          },
          cancelOnError: false,
        );
  }

  bool _accepts(int token, String uid, String patientId, String linkId) {
    return !_disposed &&
        token == _subscriptionToken &&
        uid == _boundUid &&
        patientId == _boundPatientId &&
        linkId == _boundLinkId;
  }

  void _applyStreamFailure(Object error) {
    // Invalidate before mutating UI so a late data callback from the rejected
    // subscription cannot clear a permission denial or restore content.
    _invalidateActiveSubscription();
    final mapped = mapFirestoreEmergencyAlertError(error);
    _confirmedAlerts = const [];
    _lastObservation = null;
    _error = mapped;
    switch (mapped.code) {
      case EmergencyAlertFailureCode.permissionDenied:
        _phase = EmergencyAlertViewPhase.denied;
      case EmergencyAlertFailureCode.unavailable:
        _phase = EmergencyAlertViewPhase.unavailable;
      case EmergencyAlertFailureCode.malformedAlert:
        _phase = EmergencyAlertViewPhase.malformed;
      case EmergencyAlertFailureCode.unexpected:
        _phase = EmergencyAlertViewPhase.failed;
    }
    notifyListeners();
  }

  void _applyStreamDone() {
    _invalidateActiveSubscription();
    // Unexpected close while still showing confirmable content / loading.
    if (_phase == EmergencyAlertViewPhase.denied ||
        _phase == EmergencyAlertViewPhase.malformed) {
      notifyListeners();
      return;
    }
    _confirmedAlerts = const [];
    _lastObservation = null;
    _error = const EmergencyAlertException(
      EmergencyAlertFailureCode.unexpected,
      'Emergency alert subscription ended unexpectedly.',
    );
    _phase = EmergencyAlertViewPhase.failed;
    notifyListeners();
  }

  void _applyObservation(EmergencyAlertListObservation observation) {
    _lastObservation = observation;
    if (!observation.isServerConfirmed) {
      // Do not treat cache as confirmed; hide navigation until confirmed.
      _confirmedAlerts = const [];
      _error = null;
      _phase = EmergencyAlertViewPhase.loading;
      notifyListeners();
      return;
    }
    if (observation.isMalformed) {
      _confirmedAlerts = const [];
      _error = observation.parseError;
      _phase = EmergencyAlertViewPhase.malformed;
      notifyListeners();
      return;
    }
    if (observation.isConfirmedEmpty) {
      _confirmedAlerts = const [];
      _error = null;
      _phase = EmergencyAlertViewPhase.confirmedEmpty;
      notifyListeners();
      return;
    }
    _confirmedAlerts = List.unmodifiable(observation.alerts);
    _error = null;
    _phase = EmergencyAlertViewPhase.populated;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidateActiveSubscription();
    super.dispose();
  }
}
