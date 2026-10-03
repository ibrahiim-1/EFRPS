import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts/account_profile_schema.dart';
import '../accounts/account_session_controller.dart';
import '../accounts/account_session_state.dart';
import '../auth/auth_models.dart';
import '../emergency_contacts/emergency_contact_models.dart';
import '../emergency_contacts/emergency_contact_observation.dart';
import '../emergency_contacts/emergency_contact_schema.dart';
import '../emergency_contacts/emergency_contact_service.dart';

/// Mutation phases for authenticated emergency-contact writes.
enum EmergencyContactMutationPhase {
  idle,
  saving,
  waitingForConfirmation,
  succeeded,
  failed,
}

/// Owns contact observation and mutations for the signed-in Patient.
///
/// Listens above disposable Profile routes. New mutations require
/// [AccountSessionReady] with [AccountRole.patient]. Same-UID
/// [AccountSessionProfileUnverified] retains the list subscription but disables
/// new mutations. Success requires a server-confirmed observation, not a
/// pending local snapshot.
class EmergencyContactWorkflowController extends ChangeNotifier {
  EmergencyContactWorkflowController({
    required AccountSessionController accountSession,
    required EmergencyContactService contactService,
  }) : _accountSession = accountSession,
       _contactService = contactService {
    _accountSession.addListener(_onAccountSessionChanged);
    _onAccountSessionChanged();
  }

  final AccountSessionController _accountSession;
  final EmergencyContactService _contactService;

  StreamSubscription<EmergencyContactListObservation>? _listSubscription;
  String? _watchedUid;
  int _sessionGeneration = 0;
  int _mutationId = 0;
  bool _disposed = false;

  EmergencyContactListObservation? _observation;
  Object? _listError;
  bool _listLoading = false;

  EmergencyContactMutationPhase _mutationPhase =
      EmergencyContactMutationPhase.idle;
  Object? _mutationError;
  String? _mutationUid;
  String? _pendingCreateContactId;
  String? _mutatingContactId;
  EmergencyContact? _confirmedContact;

  EmergencyContactListObservation? get observation => _observation;
  Object? get listError => _listError;
  bool get isListLoading => _listLoading && _observation == null;

  List<EmergencyContact> get contacts =>
      _observation?.contacts ?? const <EmergencyContact>[];

  bool get hasListParseError => _observation?.parseError != null;

  bool get isObservationServerConfirmed =>
      _observation?.isServerConfirmed ?? false;

  bool get isObservationPendingOrCached =>
      _observation != null && !_observation!.isServerConfirmed;

  bool get isConfirmedEmpty => _observation?.isConfirmedEmpty ?? false;

  EmergencyContactMutationPhase get mutationPhase => _mutationPhase;
  Object? get mutationError => _mutationError;
  String? get pendingCreateContactId => _pendingCreateContactId;
  String? get mutatingContactId => _mutatingContactId;
  EmergencyContact? get confirmedContact => _confirmedContact;

  bool get isMutationInFlight =>
      _mutationPhase == EmergencyContactMutationPhase.saving ||
      _mutationPhase == EmergencyContactMutationPhase.waitingForConfirmation;

  bool get hasMutationSuccess =>
      _mutationPhase == EmergencyContactMutationPhase.succeeded;

  /// True only for server-confirmed Ready Patient — not Unverified hold.
  bool get canMutate {
    final state = _accountSession.state;
    return state is AccountSessionReady &&
        state.profile.role == AccountRole.patient;
  }

  String? get _activePatientUid {
    final state = _accountSession.state;
    if (state is AccountSessionReady &&
        state.profile.role == AccountRole.patient) {
      return state.identity.uid;
    }
    if (state is AccountSessionProfileUnverified) {
      return state.identity.uid;
    }
    return null;
  }

  /// Allocates (or returns the retained) create ID for the current draft.
  String ensurePendingCreateContactId(AuthenticatedIdentity identity) {
    if (_pendingCreateContactId != null &&
        _pendingCreateContactId!.isNotEmpty &&
        _mutationUid == identity.uid) {
      return _pendingCreateContactId!;
    }
    final id = _contactService.allocateContactId(identity: identity);
    _pendingCreateContactId = id;
    _mutationUid = identity.uid;
    return id;
  }

  /// Clears a create ID when the add form is dismissed without a successful save.
  void discardPendingCreateContactId() {
    if (isMutationInFlight) {
      return;
    }
    _pendingCreateContactId = null;
  }

  Future<void> retryListObservation() async {
    final uid = _activePatientUid;
    if (uid == null || _disposed) {
      return;
    }
    final identity = _identityForUid(uid);
    if (identity == null) {
      return;
    }
    _startWatch(identity);
  }

  Future<void> createContact({
    required AuthenticatedIdentity identity,
    required String fullName,
    required String contactNumber,
  }) async {
    if (_disposed || isMutationInFlight || !canMutate) {
      if (!canMutate && !_disposed) {
        _mutationError = const EmergencyContactException(
          EmergencyContactFailureCode.permissionDenied,
          'Emergency contacts can be changed only while your patient account '
          'is fully confirmed.',
        );
        _setMutationPhase(EmergencyContactMutationPhase.failed);
      }
      return;
    }

    late final String preparedName;
    late final String preparedNumber;
    try {
      preparedName = requireEmergencyContactName(fullName);
      preparedNumber = requireEmergencyContactNumber(contactNumber);
    } on EmergencyContactValidationException catch (error) {
      _mutationError = EmergencyContactException(
        EmergencyContactFailureCode.validationFailed,
        error.message,
        cause: error,
      );
      _confirmedContact = null;
      _setMutationPhase(EmergencyContactMutationPhase.failed);
      return;
    }

    final contactId = ensurePendingCreateContactId(identity);
    final operationId = ++_mutationId;
    _mutationUid = identity.uid;
    _mutatingContactId = contactId;
    _confirmedContact = null;
    _mutationError = null;
    _setMutationPhase(EmergencyContactMutationPhase.saving);

    try {
      await _contactService.createContact(
        identity: identity,
        fullName: preparedName,
        contactNumber: preparedNumber,
        contactId: contactId,
      );
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _setMutationPhase(EmergencyContactMutationPhase.waitingForConfirmation);
      final confirmed = await _waitForConfirmedObservation(
        operationId: operationId,
        uid: identity.uid,
        predicate: (obs) => obs.contacts.any(
          (c) =>
              c.contactId == contactId &&
              c.fullName == preparedName &&
              c.contactNumber == preparedNumber,
        ),
      );
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _confirmedContact = confirmed.contacts.firstWhere(
        (c) => c.contactId == contactId,
      );
      _pendingCreateContactId = null;
      _setMutationPhase(EmergencyContactMutationPhase.succeeded);
    } catch (error) {
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _mutationError = error;
      _confirmedContact = null;
      _setMutationPhase(EmergencyContactMutationPhase.failed);
    }
  }

  Future<void> updateContact({
    required AuthenticatedIdentity identity,
    required String contactId,
    required String fullName,
    required String contactNumber,
  }) async {
    if (_disposed || isMutationInFlight || !canMutate) {
      if (!canMutate && !_disposed) {
        _mutationError = const EmergencyContactException(
          EmergencyContactFailureCode.permissionDenied,
          'Emergency contacts can be changed only while your patient account '
          'is fully confirmed.',
        );
        _setMutationPhase(EmergencyContactMutationPhase.failed);
      }
      return;
    }

    late final String preparedName;
    late final String preparedNumber;
    try {
      preparedName = requireEmergencyContactName(fullName);
      preparedNumber = requireEmergencyContactNumber(contactNumber);
    } on EmergencyContactValidationException catch (error) {
      _mutationError = EmergencyContactException(
        EmergencyContactFailureCode.validationFailed,
        error.message,
        cause: error,
      );
      _confirmedContact = null;
      _setMutationPhase(EmergencyContactMutationPhase.failed);
      return;
    }

    final id = contactId.trim();
    final operationId = ++_mutationId;
    _mutationUid = identity.uid;
    _mutatingContactId = id;
    _confirmedContact = null;
    _mutationError = null;
    _setMutationPhase(EmergencyContactMutationPhase.saving);

    try {
      await _contactService.updateContact(
        identity: identity,
        contactId: id,
        fullName: preparedName,
        contactNumber: preparedNumber,
      );
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _setMutationPhase(EmergencyContactMutationPhase.waitingForConfirmation);
      final confirmed = await _waitForConfirmedObservation(
        operationId: operationId,
        uid: identity.uid,
        predicate: (obs) => obs.contacts.any(
          (c) =>
              c.contactId == id &&
              c.fullName == preparedName &&
              c.contactNumber == preparedNumber,
        ),
      );
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _confirmedContact = confirmed.contacts.firstWhere(
        (c) => c.contactId == id,
      );
      _setMutationPhase(EmergencyContactMutationPhase.succeeded);
    } catch (error) {
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _mutationError = error;
      _confirmedContact = null;
      _setMutationPhase(EmergencyContactMutationPhase.failed);
    }
  }

  Future<void> removeContact({
    required AuthenticatedIdentity identity,
    required String contactId,
  }) async {
    if (_disposed || isMutationInFlight || !canMutate) {
      if (!canMutate && !_disposed) {
        _mutationError = const EmergencyContactException(
          EmergencyContactFailureCode.permissionDenied,
          'Emergency contacts can be changed only while your patient account '
          'is fully confirmed.',
        );
        _setMutationPhase(EmergencyContactMutationPhase.failed);
      }
      return;
    }

    final id = contactId.trim();
    final operationId = ++_mutationId;
    _mutationUid = identity.uid;
    _mutatingContactId = id;
    _confirmedContact = null;
    _mutationError = null;
    _setMutationPhase(EmergencyContactMutationPhase.saving);

    try {
      await _contactService.removeContact(identity: identity, contactId: id);
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _setMutationPhase(EmergencyContactMutationPhase.waitingForConfirmation);
      await _waitForConfirmedObservation(
        operationId: operationId,
        uid: identity.uid,
        predicate: (obs) => !obs.contacts.any((c) => c.contactId == id),
      );
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _setMutationPhase(EmergencyContactMutationPhase.succeeded);
    } catch (error) {
      if (!_isMutationCurrent(operationId: operationId, uid: identity.uid)) {
        return;
      }
      _mutationError = error;
      _setMutationPhase(EmergencyContactMutationPhase.failed);
    }
  }

  void acknowledgeMutationResult() {
    if (_disposed || isMutationInFlight) {
      return;
    }
    _mutationError = null;
    _confirmedContact = null;
    _mutatingContactId = null;
    _setMutationPhase(EmergencyContactMutationPhase.idle);
  }

  /// Invalidates list/mutation state when the signed-in account leaves or changes.
  ///
  /// Does not claim that an already-submitted Firestore write was rolled back.
  void clearAfterSignOutOrSwitch() {
    _sessionGeneration += 1;
    _mutationId += 1;
    _cancelListSubscription();
    _watchedUid = null;
    _observation = null;
    _listError = null;
    _listLoading = false;
    _mutationUid = null;
    _pendingCreateContactId = null;
    _mutatingContactId = null;
    _confirmedContact = null;
    _mutationError = null;
    _mutationPhase = EmergencyContactMutationPhase.idle;
    notifyListeners();
  }

  void _onAccountSessionChanged() {
    if (_disposed) {
      return;
    }
    final uid = _activePatientUid;
    if (uid == null) {
      clearAfterSignOutOrSwitch();
      return;
    }

    if (_watchedUid != null && _watchedUid != uid) {
      clearAfterSignOutOrSwitch();
    }

    final identity = _identityForUid(uid);
    if (identity == null) {
      return;
    }

    if (_watchedUid != uid) {
      _startWatch(identity);
    } else {
      notifyListeners();
    }
  }

  AuthenticatedIdentity? _identityForUid(String uid) {
    final state = _accountSession.state;
    if (state is AccountSessionReady && state.identity.uid == uid) {
      return state.identity;
    }
    if (state is AccountSessionProfileUnverified && state.identity.uid == uid) {
      return state.identity;
    }
    return null;
  }

  void _startWatch(AuthenticatedIdentity identity) {
    _cancelListSubscription();
    final generation = _sessionGeneration;
    _watchedUid = identity.uid;
    _observation = null;
    _listError = null;
    _listLoading = true;
    notifyListeners();

    _listSubscription = _contactService
        .watchOwnContacts(identity: identity)
        .listen(
          (observation) {
            if (_disposed ||
                generation != _sessionGeneration ||
                _watchedUid != identity.uid) {
              return;
            }
            _observation = observation;
            _listError = null;
            _listLoading = false;
            notifyListeners();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (_disposed ||
                generation != _sessionGeneration ||
                _watchedUid != identity.uid) {
              return;
            }
            _listError = error;
            _listLoading = false;
            notifyListeners();
          },
          cancelOnError: false,
        );
  }

  void _cancelListSubscription() {
    _listSubscription?.cancel();
    _listSubscription = null;
  }

  Future<EmergencyContactListObservation> _waitForConfirmedObservation({
    required int operationId,
    required String uid,
    required bool Function(EmergencyContactListObservation observation)
    predicate,
  }) async {
    final current = _observation;
    if (current != null &&
        current.isServerConfirmed &&
        current.parseError == null &&
        predicate(current)) {
      return current;
    }

    final completer = Completer<EmergencyContactListObservation>();
    void listener() {
      if (!_isMutationCurrent(operationId: operationId, uid: uid)) {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Emergency contact mutation was cancelled.'),
          );
        }
        return;
      }

      final state = _accountSession.state;
      if (state is AccountSessionSignedOut ||
          (state is AccountSessionReady && state.identity.uid != uid) ||
          (state is AccountSessionProfileUnverified &&
              state.identity.uid != uid) ||
          (state is AccountSessionMissingProfile &&
              state.identity.uid != uid) ||
          (state is AccountSessionBlocked && state.identity.uid != uid) ||
          (state is AccountSessionFailure && state.identity?.uid != uid)) {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Signed out or switched accounts during contact save.'),
          );
        }
        return;
      }

      final obs = _observation;
      if (obs != null &&
          obs.isServerConfirmed &&
          obs.parseError == null &&
          predicate(obs)) {
        if (!completer.isCompleted) {
          completer.complete(obs);
        }
      }
    }

    addListener(listener);
    listener();
    try {
      return await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      removeListener(listener);
    }
  }

  bool _isMutationCurrent({required int operationId, required String uid}) {
    return !_disposed && operationId == _mutationId && _mutationUid == uid;
  }

  void _setMutationPhase(EmergencyContactMutationPhase next) {
    if (_disposed) {
      return;
    }
    _mutationPhase = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionGeneration += 1;
    _mutationId += 1;
    _accountSession.removeListener(_onAccountSessionChanged);
    _cancelListSubscription();
    super.dispose();
  }
}
