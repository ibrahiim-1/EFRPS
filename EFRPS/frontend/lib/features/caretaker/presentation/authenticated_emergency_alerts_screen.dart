import 'package:flutter/material.dart';

import '../../../core/emergency_alerts/emergency_alert_controller.dart';
import '../../../core/emergency_alerts/emergency_alert_errors.dart';
import '../../../core/emergency_alerts/emergency_alert_feature.dart';
import '../../../core/emergency_alerts/emergency_alert_models.dart';
import '../../../core/emergency_alerts/emergency_alert_schema.dart';
import '../../../core/emergency_alerts/emergency_alert_service.dart';
import '../../../core/patient_records/records_access_controller.dart';
import '../../../core/patient_records/records_access_models.dart'
    as records_access;
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../../patient/presentation/authenticated_incident_log_screen.dart';
import 'caretaker_record_access.dart';

/// Read-only latest-20 emergency alert inbox for one selected linked patient.
///
/// Emulator Stage 2 only. Does not imply complete history, unread counts,
/// delivery, or acknowledgment.
class AuthenticatedEmergencyAlertsScreen extends StatefulWidget {
  const AuthenticatedEmergencyAlertsScreen({
    super.key,
    this.backLabel = '‹  Linked patient',
  });

  final String backLabel;

  @override
  State<AuthenticatedEmergencyAlertsScreen> createState() =>
      _AuthenticatedEmergencyAlertsScreenState();
}

class _AuthenticatedEmergencyAlertsScreenState
    extends State<AuthenticatedEmergencyAlertsScreen> {
  RecordsAccessController? _access;
  EmergencyAlertService? _service;
  EmergencyAlertController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppSessionScope.of(context);
    _service = scope.emergencyAlertService;
    final access = scope.recordsAccess;
    if (!identical(_access, access)) {
      _access?.removeListener(_onAccessChanged);
      _access = access;
      _access!.addListener(_onAccessChanged);
    }
    _ensureController();
    _onAccessChanged();
  }

  /// Service instance the current [_controller] was built with.
  EmergencyAlertService? _controllerService;

  void _ensureController() {
    if (!isEmergencyAlertInboxEnabled || _service == null) {
      _controller?.dispose();
      _controller = null;
      _controllerService = null;
      return;
    }
    // Recreate when the injected service instance changes so the previous
    // subscription is disposed and not reused against a different adapter.
    if (_controller != null && !identical(_controllerService, _service)) {
      _controller?.dispose();
      _controller = null;
      _controllerService = null;
    }
    _controller ??= EmergencyAlertController(service: _service!);
    _controllerService = _service;
  }

  void _onAccessChanged() {
    if (!mounted) {
      return;
    }
    final access = _access;
    final controller = _controller;
    if (access == null || controller == null) {
      setState(() {});
      return;
    }
    controller.bind(
      accessGeneration: access.generation,
      accessState: access.state,
    );
    setState(() {});
  }

  @override
  void dispose() {
    _access?.removeListener(_onAccessChanged);
    _controller?.dispose();
    _controller = null;
    _controllerService = null;
    super.dispose();
  }

  /// Validates grant + confirmed alert membership immediately before navigate.
  void _openDetail(EmergencyAlert alert) {
    final controller = _controller;
    final access = _access;
    if (controller == null || access == null) {
      return;
    }
    final accessState = access.state;
    if (accessState is! records_access.RecordsAccessAuthorized) {
      return;
    }
    final grant = accessState.grant;
    final relationship = grant.relationship;
    if (!grant.isCaretakerView || relationship == null) {
      return;
    }
    if (!relationship.isActive ||
        relationship.patientId != grant.patientId ||
        relationship.caretakerId != grant.identity.uid) {
      return;
    }
    if (!controller.canOpenAlertDetail) {
      return;
    }
    if (controller.boundUid != grant.identity.uid ||
        controller.boundPatientId != grant.patientId ||
        controller.boundLinkId != relationship.linkId) {
      return;
    }
    if (!controller.containsConfirmedAlert(alert)) {
      return;
    }
    if (alert.patientId != grant.patientId ||
        alert.caretakerId != grant.identity.uid ||
        alert.linkId != relationship.linkId) {
      return;
    }

    final pinnedViewerUid = grant.identity.uid;
    final pinnedPatientId = grant.patientId;
    final pinnedLinkId = relationship.linkId;
    final pinnedFallId = alert.fallDocumentId;

    // Re-check agreement one last time with the values we will pin.
    if (controller.boundUid != pinnedViewerUid ||
        controller.boundPatientId != pinnedPatientId ||
        controller.boundLinkId != pinnedLinkId ||
        !controller.containsConfirmedAlert(alert)) {
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AuthenticatedIncidentDetailScreen(
          documentId: pinnedFallId,
          backLabel: '‹  Emergency alerts',
          requiredLinkId: pinnedLinkId,
          requiredPatientId: pinnedPatientId,
        ),
      ),
    );
  }

  /// Captures the open-detail path for stale-callback widget regressions.
  @visibleForTesting
  void openDetailForTest(EmergencyAlert alert) => _openDetail(alert);

  @override
  Widget build(BuildContext context) {
    if (!isEmergencyAlertInboxEnabled) {
      return const CaretakerAccessUnavailableView(
        message: 'Emergency alert inbox is not enabled in this build.',
      );
    }
    if (_service == null || _controller == null) {
      return const CaretakerAccessUnavailableView(
        message:
            'Emergency alert dependencies were not injected. '
            'Alerts are unavailable (no sample data).',
      );
    }

    final access = AppSessionScope.of(context).recordsAccess;
    return ListenableBuilder(
      listenable: Listenable.merge([access, _controller!]),
      builder: (context, _) {
        final state = access.state;
        if (state is records_access.RecordsAccessLoading) {
          return const CaretakerAccessUnavailableView(
            message: 'Confirming link access…',
          );
        }
        if (state is records_access.RecordsAccessDenied) {
          return CaretakerAccessUnavailableView(
            message:
                state.message ??
                records_access.recordsAccessDenialMessage(state.reason),
          );
        }
        if (state is! records_access.RecordsAccessAuthorized ||
            !state.grant.isCaretakerView ||
            state.grant.relationship == null) {
          return const CaretakerAccessUnavailableView(
            message:
                'Emergency alerts require a Ready Caretaker with '
                'server-confirmed access to this relationship.',
          );
        }

        final controller = _controller!;
        return Scaffold(
          backgroundColor: AppColors.white,
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(widget.backLabel),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Emergency alerts',
                  style: TextStyle(
                    color: AppColors.navy,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Latest ${EmergencyAlertFields.listLimit} server-confirmed '
                  'alerts for this link (not a complete history). '
                  'Alert created does not mean delivered, viewed, or acknowledged.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 14),
                ),
                const SizedBox(height: 24),
                ..._body(controller),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _body(EmergencyAlertController controller) {
    switch (controller.phase) {
      case EmergencyAlertViewPhase.loading:
        return const [
          Text(
            'Confirming emergency alerts…',
            style: TextStyle(color: AppColors.muted, fontSize: 15),
          ),
        ];
      case EmergencyAlertViewPhase.confirmedEmpty:
        return const [
          Text(
            'No alerts in the latest 20 for this relationship.',
            style: TextStyle(color: AppColors.muted, fontSize: 15),
          ),
        ];
      case EmergencyAlertViewPhase.populated:
        return [
          for (final alert in controller.confirmedAlerts) ...[
            _AlertTile(
              alert: alert,
              onOpen: controller.canOpenAlertDetail
                  ? () => _openDetail(alert)
                  : null,
            ),
            const SizedBox(height: 12),
          ],
        ];
      case EmergencyAlertViewPhase.malformed:
        return [
          Text(
            'Emergency alert data is malformed and cannot be shown. '
            '${_errorText(controller.error)}',
            style: const TextStyle(color: AppColors.navy, fontSize: 15),
          ),
        ];
      case EmergencyAlertViewPhase.denied:
        return [
          Text(
            _errorText(controller.error) ??
                'Emergency alert access was denied.',
            style: const TextStyle(color: AppColors.navy, fontSize: 15),
          ),
        ];
      case EmergencyAlertViewPhase.unavailable:
        return [
          Text(
            _errorText(controller.error) ??
                'Emergency alerts are temporarily unavailable.',
            style: const TextStyle(color: AppColors.muted, fontSize: 15),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: controller.retry,
              child: const Text('Retry'),
            ),
          ),
        ];
      case EmergencyAlertViewPhase.failed:
        return [
          Text(
            _errorText(controller.error) ??
                'Emergency alerts failed unexpectedly.',
            style: const TextStyle(color: AppColors.navy, fontSize: 15),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: controller.retry,
              child: const Text('Retry'),
            ),
          ),
        ];
    }
  }

  String? _errorText(Object? error) {
    if (error is EmergencyAlertException) {
      return error.message;
    }
    return error?.toString();
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({required this.alert, this.onOpen});

  final EmergencyAlert alert;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.white,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.muted.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                alert.outcomeLabel,
                style: const TextStyle(
                  color: AppColors.navy,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Clinical resolved: ${alert.clinicalResolvedAtText}',
                style: const TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                'Alert recorded: ${alert.createdAtText}',
                style: const TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              if (onOpen != null) ...[
                const SizedBox(height: 10),
                const Text(
                  'Open incident details ›',
                  style: TextStyle(
                    color: AppColors.teal,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
