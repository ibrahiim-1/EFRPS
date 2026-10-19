import 'dart:convert';
import 'dart:io';

import 'package:efrps_mobile/core/push/proof_of_receipt_enrollment_backend.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Python FCM data fixture matches the enrollment challenge parser', () async {
    final file = File(
      '../ai/verification/fixtures/enrollment_challenge_fcm_data.json',
    );
    final decoded = jsonDecode(await file.readAsString());
    expect(decoded, isA<Map>());
    final data = (decoded as Map).map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final message = parseEnrollmentChallengeMessage(
      Map<String, dynamic>.from(data),
    );
    expect(message, isNotNull);
    expect(message!.projectId, 'efrps-development-35b58');
    expect(message.androidAppId, 'com.example.efrps_mobile');
    expect(message.ownerUid, 'caretakerA');
    expect(message.installationId, 'install-1');
    expect(message.enrollmentRequestId, 'enroll-1');
    expect(
      message.tokenFingerprint,
      '3c30e03b0214dd16939aa0c30a7dc4f090bc2de4cb2d8cf775d541061df8f4a1',
    );
    expect(message.proof, 'fixture-proof-value');
    expect('$message', isNot(contains('fixture-proof-value')));
    expect(data.containsKey('notification'), isFalse);
    expect(data.containsKey('version'), isFalse);
    expect(data['type'], kEnrollmentChallengeMessageType);
  });
}
