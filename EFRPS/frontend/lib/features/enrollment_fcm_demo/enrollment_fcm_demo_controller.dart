import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/push/emergency_alert_push_feature.dart';
import '../../core/push/fcm_token_probe.dart';
import '../../core/push/proof_of_receipt_enrollment_controller.dart';
import '../../core/push/push_messaging_adapter.dart';

/// Shown when the compile-time flag or platform is not eligible.
const String kEnrollmentFcmDemoOffMessage =
    'Enrollment is off. No token was requested and no registration was started.';

const String kEnrollmentFcmDemoPermissionMessage =
    'Notification permission was not granted. Enrollment was not started.';

const String kEnrollmentFcmDemoTokenMessage =
    'FCM did not return a token. Enrollment was not started.';

const String kEnrollmentFcmDemoStartFailedMessage = 'Enrollment did not start.';

/// Registered only after confirm returns an active binding and cleanup is
/// not still uncertain. A timeout or an unmatched challenge stays not registered.
String enrollmentFcmDemoOutcomeLabel(ProofOfReceiptEnrollmentState state) {
  if (state.isRegistered &&
      !state.cleanupUncertain &&
      (state.lastError == null || state.lastError!.isEmpty)) {
    return 'Registered';
  }
  return 'Not registered';
}

/// Button-started enrollment. Foreground data is forwarded to the existing
/// controller, which confirms only a matching pending challenge.
class EnrollmentFcmDemoController extends ChangeNotifier {
  EnrollmentFcmDemoController({
    required this.enrollment,
    required this.tokens,
    required Stream<Map<String, String>> messages,
  }) {
    _subscription = messages.listen(deliverForegroundData);
  }

  final ProofOfReceiptEnrollmentController enrollment;
  final FcmTokenSource tokens;
  static const _tokenStepTimeout = Duration(seconds: 30);
  StreamSubscription<Map<String, String>>? _subscription;
  var _busy = false;
  var _disposed = false;
  String _statusMessage = 'Press Start enrollment. Nothing is sent until then.';

  bool get busy => _busy;

  String get statusMessage => _statusMessage;

  /// Forwards one foreground data map. Does not create a pending enrollment
  /// and does not confirm a message the controller rejects.
  void deliverForegroundData(Map<String, String> data) {
    if (_disposed) {
      return;
    }
    enrollment.receiveChallenge(data);
  }

  Future<void> startEnrollment() async {
    if (_disposed || _busy) {
      return;
    }
    _busy = true;
    notifyListeners();
    try {
      if (!isEmergencyAlertPushRuntimeEligible) {
        _statusMessage = kEnrollmentFcmDemoOffMessage;
        return;
      }
      await tokens.setAutoInitEnabled(false).timeout(_tokenStepTimeout);
      if (_disposed) {
        return;
      }
      final permission = await tokens.requestPermission().timeout(
        _tokenStepTimeout,
      );
      if (_disposed) {
        return;
      }
      if (permission != PushPermissionStatus.granted) {
        _statusMessage = kEnrollmentFcmDemoPermissionMessage;
        return;
      }
      final token = await tokens.getToken().timeout(_tokenStepTimeout);
      if (_disposed) {
        return;
      }
      if (token == null || token.isEmpty) {
        _statusMessage = kEnrollmentFcmDemoTokenMessage;
        return;
      }
      await enrollment.enroll(registrationToken: token);
      _statusMessage =
          'Enrollment was requested. A second press starts a new request. '
          'It does not retry the previous challenge.';
    } catch (_) {
      // Plugin failures may contain token material. Keep them off the screen
      // and out of the unhandled-error log. A late timed-out token cannot begin.
      _statusMessage = kEnrollmentFcmDemoStartFailedMessage;
    } finally {
      _busy = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  String toString() => 'EnrollmentFcmDemoController(busy: $_busy)';
}
