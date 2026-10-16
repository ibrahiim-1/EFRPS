import 'package:efrps_mobile/core/push/push_notification_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts hashed dispatch id and safe path ids', () {
    final parsed = parseEmergencyAlertPushPayload({
      'pushDispatchId': 'ab' * 32,
      'linkId': 'rel_1',
      'fallDocumentId': 'fall_1',
    });
    expect(parsed, isNotNull);
    expect(parsed!.dedupeKey, contains('rel_1'));
  });

  test('rejects urls routes and unsafe ids', () {
    expect(
      parseEmergencyAlertPushPayload({
        'pushDispatchId': 'ab' * 32,
        'linkId': 'rel_1',
        'fallDocumentId': 'fall_1',
        'route': '/secret',
      }),
      isNull,
    );
    expect(
      parseEmergencyAlertPushPayload({
        'pushDispatchId': '../etc',
        'linkId': 'rel_1',
        'fallDocumentId': 'fall_1',
      }),
      isNull,
    );
  });
}
