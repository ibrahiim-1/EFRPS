import 'package:flutter/material.dart';

import '../../../core/links/development_link_demo.dart';
import '../../../core/records/records_models.dart';
import '../../../core/theme/app_theme.dart';

const String kCaretakerDashboardRouteName = 'caretaker-dashboard';

/// Shared caretaker access check for summary and record views.
///
/// Rechecks the active relationship before showing a delayed result.
/// Approved unlink replaces patient content immediately. These are
/// client-side demo rules, not production authentication.
class CaretakerRecordAccessScope {
  const CaretakerRecordAccessScope({
    required this.caretakerId,
    required this.patientId,
    required this.patientDisplayName,
  });

  final String caretakerId;
  final String patientId;
  final String patientDisplayName;
}

class CaretakerAccessUnavailableView extends StatelessWidget {
  const CaretakerAccessUnavailableView({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppTheme.dashboardMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => returnToCaretakerDashboard(context),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('‹  Caretaker dashboard'),
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Patient records unavailable',
                    style: TextStyle(
                      color: AppColors.navy,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 16,
                      fontWeight: FontWeight.w400,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String recordsAccessDenialMessage(RecordsAccessDenial denial) {
  switch (denial) {
    case RecordsAccessDenial.unknownPatient:
      return 'This patient account is not available in the demo.';
    case RecordsAccessDenial.unknownCaretaker:
      return 'This caretaker account is not available in the demo.';
    case RecordsAccessDenial.noActiveRelationship:
      return 'There is no active caretaker link for this patient. '
          'Access ended when the link ended.';
  }
}

String? caretakerRecordsUnavailableMessage({
  required BuildContext context,
  required CaretakerRecordAccessScope scope,
}) {
  final demo = DevelopmentLinkDemo.maybeOf(context);
  final records = DevelopmentCaretakerRecords.maybeOf(context);
  if (demo == null || records == null) {
    return 'Caretaker records are available in the development preview only.';
  }
  final result = records.recordsService.recordSet(
    requestingCaretakerId: scope.caretakerId,
    patientId: scope.patientId,
  );
  if (!result.isAuthorized) {
    return recordsAccessDenialMessage(result.denial!);
  }
  return null;
}

void returnToCaretakerDashboard(BuildContext context) {
  final navigator = Navigator.of(context);
  navigator.popUntil((route) {
    return route.isFirst || route.settings.name == kCaretakerDashboardRouteName;
  });
}
