import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'patient_record_errors.dart';
import 'records_access_models.dart';

/// Shared status body for authenticated record routes.
class RecordsStatusView extends StatelessWidget {
  const RecordsStatusView({
    super.key,
    required this.title,
    required this.message,
    this.backLabel = '‹  Dashboard',
    this.viewedPatientName,
    this.onRetry,
    this.retryLabel = 'Retry',
  });

  final String title;
  final String message;
  final String backLabel;
  final String? viewedPatientName;
  final VoidCallback? onRetry;
  final String retryLabel;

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
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(backLabel),
                    ),
                  ),
                  if (viewedPatientName != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Viewing records for $viewedPatientName',
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    message,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 16,
                      height: 1.4,
                    ),
                  ),
                  if (onRetry != null) ...[
                    const SizedBox(height: 20),
                    OutlinedButton(onPressed: onRetry, child: Text(retryLabel)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget recordsAccessDeniedScreen({
  required RecordsAccessDenied denied,
  required String screenTitle,
  String backLabel = '‹  Dashboard',
  String? viewedPatientName,
  VoidCallback? onRetry,
}) {
  return RecordsStatusView(
    title: screenTitle,
    message: denied.message ?? recordsAccessDenialMessage(denied.reason),
    backLabel: backLabel,
    viewedPatientName: viewedPatientName,
    onRetry: onRetry,
    retryLabel: 'Retry access check',
  );
}

String describePatientRecordError(Object error) {
  if (error is PatientRecordException) {
    switch (error.code) {
      case PatientRecordFailureCode.permissionDenied:
        return 'You do not have permission to read these records.';
      case PatientRecordFailureCode.unavailable:
        return 'Patient records are temporarily unavailable. Retry when '
            'your connection is ready.';
      case PatientRecordFailureCode.malformedRecord:
        return 'A record could not be read safely. It is not shown as empty.';
      case PatientRecordFailureCode.incompleteWindow:
        return 'This activity window is incomplete. Coverage totals are hidden.';
      case PatientRecordFailureCode.invalidCursor:
        return 'Pagination could not continue from that position.';
      case PatientRecordFailureCode.unexpected:
        return 'Patient records failed unexpectedly. Retry when ready.';
    }
  }
  return 'Patient records are unavailable. Retry when ready.';
}
