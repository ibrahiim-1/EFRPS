import 'package:flutter/material.dart';

import '../../../core/links/development_link_demo.dart';
import '../../../core/records/records_models.dart';
import '../../../core/records/records_service.dart';
import 'caretaker_record_access.dart';

/// Loads one stored record after rechecking caretaker access.
class CaretakerRecordQueryScreen<T> extends StatelessWidget {
  const CaretakerRecordQueryScreen({
    super.key,
    required this.scope,
    required this.title,
    required this.load,
    required this.builder,
  });

  final CaretakerRecordAccessScope scope;
  final String title;
  final RecordsQueryResult<T> Function(RecordsService recordsService) load;
  final Widget Function(T? record) builder;

  @override
  Widget build(BuildContext context) {
    final denied = caretakerRecordsUnavailableMessage(
      context: context,
      scope: scope,
    );
    if (denied != null) {
      return CaretakerAccessUnavailableView(message: denied);
    }

    final records = DevelopmentCaretakerRecords.of(context);
    final result = load(records.recordsService);
    if (!result.isAuthorized) {
      return CaretakerAccessUnavailableView(
        message: recordsAccessDenialMessage(result.denial!),
      );
    }
    return builder(result.value);
  }
}
