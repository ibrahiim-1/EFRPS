import 'package:efrps_mobile/core/accounts/account_profile_models.dart';
import 'package:efrps_mobile/core/links/caretaker_directory_schema.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('displayName trim and nameKey lower match Rules normalization', () {
    expect(prepareDisplayName('  Casey Caretaker  '), 'Casey Caretaker');
    expect(caretakerNameKey('  Casey Caretaker  '), 'casey caretaker');
    expect(
      caretakerNameKey(prepareDisplayName('  Casey Caretaker  ')),
      'casey caretaker',
    );
  });

  test(
    'buildCaretakerDirectoryData keeps nameKey consistent with displayName',
    () {
      final data = buildCaretakerDirectoryData(
        caretakerId: 'uid-caretaker',
        displayName: '  Casey Caretaker  ',
        createdAt: 'ts-created',
        updatedAt: 'ts-updated',
      );

      expect(data[CaretakerDirectoryFields.displayName], 'Casey Caretaker');
      expect(data[CaretakerDirectoryFields.nameKey], 'casey caretaker');
      expect(data[CaretakerDirectoryFields.disambiguator], 'uid-ca');
      expect(
        data[CaretakerDirectoryFields.status],
        CaretakerDirectoryFields.activeStatus,
      );
    },
  );
}
