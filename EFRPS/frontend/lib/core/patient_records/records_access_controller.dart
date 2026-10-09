import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../links/authenticated_link_models.dart';
import '../links/authenticated_link_observation.dart';
import '../links/caretaker_link_service.dart';
import '../session/link_workflow_controller.dart';
import 'patient_record_errors.dart';
import 'records_access_models.dart';

/// Session/access gate for authenticated clinical record screens.
///
/// Patient self-access requires [AccountSessionReady] with patient role.
/// Caretaker access requires Ready caretaker, one selected linked patient,
/// server-confirmed relationships, and a matching server-confirmed
/// [PatientLinkState] (linked or pending_unlink). Cached observations never
/// authorize record display.
class RecordsAccessController extends ChangeNotifier {
  RecordsAccessController({
    required AccountSessionController accountSession,
    required LinkWorkflowController linkWorkflow,
    required CaretakerLinkService linkService,
  }) : _accountSession = accountSession,
       _linkWorkflow = linkWorkflow,
       _linkService = linkService {
    _accountSession.addListener(_onDependenciesChanged);
    _linkWorkflow.addListener(_onDependenciesChanged);
    _onDependenciesChanged();
  }

  final AccountSessionController _accountSession;
  final LinkWorkflowController _linkWorkflow;
  final CaretakerLinkService _linkService;

  StreamSubscription<PatientLinkStateObservation>? _selectedStateSub;
  PatientLinkStateObservation? _selectedStateObservation;
  Object? _selectedStateError;

  /// Propagated permission denial from a record read under the active grant.
  Object? _recordPermissionError;

  String? _selectedPatientId;
  String? _selectedPatientDisplayName;

  int _generation = 0;
  bool _disposed = false;

  RecordsAccessState _state = const RecordsAccessLoading();

  RecordsAccessState get state => _state;

  /// Bumped on sign-out, account/role switch, selection change, grant loss,
  /// or grant context change. Screens must ignore callbacks from older gens.
  int get generation => _generation;

  String? get selectedPatientId => _selectedPatientId;

  RecordsAccessGrant? get authorizedGrant {
    final current = _state;
    return current is RecordsAccessAuthorized ? current.grant : null;
  }

  bool get isAuthorized => _state is RecordsAccessAuthorized;

  void _onDependenciesChanged() {
    if (_disposed) {
      return;
    }
    _recompute();
  }

  /// Selects one linked patient for caretaker record viewing.
  void selectLinkedPatient({
    required String patientId,
    required String patientDisplayName,
  }) {
    final trimmed = patientId.trim();
    if (trimmed.isEmpty) {
      return;
    }
    if (_selectedPatientId == trimmed) {
      _selectedPatientDisplayName = patientDisplayName.trim().isEmpty
          ? trimmed
          : patientDisplayName.trim();
      _recompute();
      return;
    }
    _invalidate(clearSelection: false, clearRecordPermission: true);
    _selectedPatientId = trimmed;
    _selectedPatientDisplayName = patientDisplayName.trim().isEmpty
        ? trimmed
        : patientDisplayName.trim();
    _bindSelectedPatientState();
    _recompute();
  }

  void clearSelection() {
    if (_selectedPatientId == null && _selectedStateSub == null) {
      return;
    }
    _invalidate(clearSelection: true, clearRecordPermission: true);
    _recompute();
  }

  void clearAfterSignOutOrSwitch() {
    _invalidate(clearSelection: true, clearRecordPermission: true);
    _recompute();
  }

  void retrySelectedPatientAccess() {
    _recordPermissionError = null;
    if (_selectedPatientId == null) {
      _recompute();
      return;
    }
    _bindSelectedPatientState();
    _recompute();
  }

  /// Propagates a record-read permission denial into the active records
  /// context so other open views cannot keep using the prior grant.
  ///
  /// Malformed-record errors must not call this — they stay local to the view.
  void reportRecordPermissionDenied(Object error) {
    if (_disposed) {
      return;
    }
    if (error is PatientRecordException &&
        error.code != PatientRecordFailureCode.permissionDenied) {
      return;
    }
    if (_recordPermissionError != null &&
        _state is RecordsAccessDenied &&
        (_state as RecordsAccessDenied).reason ==
            RecordsAccessDenialReason.permissionDenied) {
      return;
    }
    _recordPermissionError = error;
    _generation += 1;
    final sub = _selectedStateSub;
    _selectedStateSub = null;
    unawaited(sub?.cancel());
    _recompute();
  }

  void _invalidate({
    required bool clearSelection,
    required bool clearRecordPermission,
  }) {
    _generation += 1;
    final sub = _selectedStateSub;
    _selectedStateSub = null;
    _selectedStateObservation = null;
    _selectedStateError = null;
    if (clearRecordPermission) {
      _recordPermissionError = null;
    }
    if (clearSelection) {
      _selectedPatientId = null;
      _selectedPatientDisplayName = null;
    }
    unawaited(sub?.cancel());
  }

  void _bindSelectedPatientState() {
    final patientId = _selectedPatientId;
    final account = _accountSession.state;
    if (patientId == null || account is! AccountSessionReady) {
      return;
    }
    if (account.profile.role != AccountRole.caretaker) {
      return;
    }

    final gen = _generation;
    final identity = account.identity;
    final previous = _selectedStateSub;
    _selectedStateSub = null;
    _selectedStateObservation = null;
    _selectedStateError = null;
    unawaited(previous?.cancel());

    _selectedStateSub = _linkService
        .watchSelectedPatientLinkState(identity: identity, patientId: patientId)
        .listen(
          (observation) {
            if (_disposed || gen != _generation) {
              return;
            }
            _selectedStateError = null;
            _selectedStateObservation = observation;
            _recompute();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (_disposed || gen != _generation) {
              return;
            }
            _selectedStateObservation = null;
            _selectedStateError = error;
            _recompute();
          },
          cancelOnError: false,
        );
  }

  void _recompute() {
    final previous = _state;
    var next = _evaluate();
    final lostGrant =
        previous is RecordsAccessAuthorized && next is! RecordsAccessAuthorized;
    final grantContextChanged =
        previous is RecordsAccessAuthorized &&
        next is RecordsAccessAuthorized &&
        !_sameGrant(previous.grant, next.grant);

    if (lostGrant || grantContextChanged) {
      // Advance generation so late callbacks from the prior grant are ignored
      // even when the same UID/Patient is later restored.
      _generation += 1;
      if (_selectedPatientId != null) {
        // Drop retained selected-state confirmation and cancel the obsolete
        // watch. Rebind only when the account is Ready again.
        _selectedStateObservation = null;
        _selectedStateError = null;
        final obsolete = _selectedStateSub;
        _selectedStateSub = null;
        unawaited(obsolete?.cancel());
        _bindSelectedPatientState();
        // Do not keep an authorized next that depended on the prior
        // generation's retained selected-state observation.
        if (next is RecordsAccessAuthorized) {
          next = _evaluate();
        }
      }
    }

    // After same-UID unverified → Ready, the selection may still be set while
    // no live watch exists (bind returned early while unverified).
    final account = _accountSession.state;
    if (account is AccountSessionReady &&
        account.profile.role == AccountRole.caretaker &&
        _selectedPatientId != null &&
        _selectedStateSub == null) {
      _generation += 1;
      _bindSelectedPatientState();
      next = _evaluate();
    }

    if (_sameState(previous, next) && !lostGrant && !grantContextChanged) {
      return;
    }
    _state = next;
    notifyListeners();
  }

  bool _sameGrant(RecordsAccessGrant a, RecordsAccessGrant b) {
    return a.patientId == b.patientId &&
        a.viewerRole == b.viewerRole &&
        a.identity.uid == b.identity.uid &&
        a.relationship?.linkId == b.relationship?.linkId;
  }

  RecordsAccessState _evaluate() {
    final account = _accountSession.state;

    if (account is AccountSessionProfileUnverified) {
      return const RecordsAccessDenied(
        RecordsAccessDenialReason.sessionUnverified,
      );
    }

    if (account is! AccountSessionReady) {
      return const RecordsAccessDenied(
        RecordsAccessDenialReason.sessionUnverified,
      );
    }

    if (_recordPermissionError != null) {
      return RecordsAccessDenied(
        RecordsAccessDenialReason.permissionDenied,
        message: _recordPermissionError is PatientRecordException
            ? recordsAccessDenialMessage(
                RecordsAccessDenialReason.permissionDenied,
              )
            : _recordPermissionError.toString(),
      );
    }

    final identity = account.identity;
    final role = account.profile.role;

    if (role == AccountRole.patient) {
      final name = account.profile.displayName.trim().isEmpty
          ? identity.uid
          : account.profile.displayName.trim();
      return RecordsAccessAuthorized(
        RecordsAccessGrant(
          identity: identity,
          viewerRole: AccountRole.patient,
          patientId: identity.uid,
          patientDisplayName: name,
        ),
      );
    }

    if (role != AccountRole.caretaker) {
      return const RecordsAccessDenied(RecordsAccessDenialReason.wrongRole);
    }

    final selectedId = _selectedPatientId;
    if (selectedId == null) {
      return const RecordsAccessDenied(RecordsAccessDenialReason.noSelection);
    }

    final relationshipsError = _linkWorkflow.relationshipsObservationError;
    if (relationshipsError != null) {
      return RecordsAccessDenied(
        RecordsAccessDenialReason.permissionDenied,
        message: relationshipsError.toString(),
      );
    }

    final relationships = _linkWorkflow.relationshipsObservation;
    if (relationships == null) {
      return const RecordsAccessLoading();
    }
    if (relationships.parseError != null) {
      return const RecordsAccessDenied(
        RecordsAccessDenialReason.accessMalformed,
      );
    }
    if (!relationships.isServerConfirmed) {
      return const RecordsAccessDenied(
        RecordsAccessDenialReason.accessUnverified,
      );
    }

    AuthenticatedRelationship? match;
    for (final rel in relationships.items) {
      if (rel.patientId == selectedId &&
          rel.isActive &&
          rel.caretakerId == identity.uid) {
        match = rel;
        break;
      }
    }
    if (match == null) {
      return const RecordsAccessDenied(RecordsAccessDenialReason.accessRevoked);
    }

    if (_selectedStateError != null) {
      return RecordsAccessDenied(
        RecordsAccessDenialReason.permissionDenied,
        message: _selectedStateError.toString(),
      );
    }

    final stateObs = _selectedStateObservation;
    if (stateObs == null) {
      return const RecordsAccessLoading();
    }
    if (stateObs.parseError != null) {
      return const RecordsAccessDenied(
        RecordsAccessDenialReason.accessMalformed,
      );
    }
    if (!stateObs.isServerConfirmed) {
      return const RecordsAccessDenied(
        RecordsAccessDenialReason.accessUnverified,
      );
    }

    final linkState = stateObs.value;
    if (linkState == null ||
        !relationshipMatchesSelectedPatientAccess(
          relationship: match,
          state: linkState,
          caretakerUid: identity.uid,
        )) {
      return const RecordsAccessDenied(RecordsAccessDenialReason.accessRevoked);
    }

    final displayName =
        (_selectedPatientDisplayName != null &&
            _selectedPatientDisplayName!.trim().isNotEmpty)
        ? _selectedPatientDisplayName!.trim()
        : (match.patientDisplayName.trim().isNotEmpty
              ? match.patientDisplayName.trim()
              : selectedId);

    return RecordsAccessAuthorized(
      RecordsAccessGrant(
        identity: identity,
        viewerRole: AccountRole.caretaker,
        patientId: selectedId,
        patientDisplayName: displayName,
        relationship: match,
      ),
    );
  }

  bool _sameState(RecordsAccessState a, RecordsAccessState b) {
    if (a.runtimeType != b.runtimeType) {
      return false;
    }
    if (a is RecordsAccessAuthorized && b is RecordsAccessAuthorized) {
      return _sameGrant(a.grant, b.grant) &&
          a.grant.patientDisplayName == b.grant.patientDisplayName;
    }
    if (a is RecordsAccessDenied && b is RecordsAccessDenied) {
      return a.reason == b.reason && a.message == b.message;
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _accountSession.removeListener(_onDependenciesChanged);
    _linkWorkflow.removeListener(_onDependenciesChanged);
    _invalidate(clearSelection: true, clearRecordPermission: true);
    super.dispose();
  }
}
