import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/emergency_alerts/emergency_alert_feature.dart';
import '../../../core/links/authenticated_link_models.dart';
import '../../../core/patient_records/records_access_controller.dart';
import '../../../core/patient_records/records_access_models.dart'
    as records_access;
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../../patient/presentation/authenticated_activity_history_screen.dart';
import '../../patient/presentation/authenticated_incident_log_screen.dart';
import '../../patient/presentation/authenticated_risk_assessment_screen.dart';
import 'authenticated_emergency_alerts_screen.dart';
import 'caretaker_record_access.dart';

/// Authenticated caretaker summary for one selected linked patient.
class AuthenticatedLinkedPatientRecordsScreen extends StatefulWidget {
  const AuthenticatedLinkedPatientRecordsScreen({
    super.key,
    required this.relationship,
  });

  final AuthenticatedRelationship relationship;

  @override
  State<AuthenticatedLinkedPatientRecordsScreen> createState() =>
      _AuthenticatedLinkedPatientRecordsScreenState();
}

class _AuthenticatedLinkedPatientRecordsScreenState
    extends State<AuthenticatedLinkedPatientRecordsScreen> {
  bool _released = false;
  bool _didSelect = false;
  RecordsAccessController? _access;

  String get _displayName {
    final name = widget.relationship.patientDisplayName.trim();
    return name.isEmpty ? widget.relationship.patientId : name;
  }

  void _ensureSelected() {
    final access = _access ?? AppSessionScope.of(context).recordsAccess;
    _access = access;
    if (_released) {
      return;
    }
    if (access.selectedPatientId != widget.relationship.patientId) {
      access.selectLinkedPatient(
        patientId: widget.relationship.patientId,
        patientDisplayName: _displayName,
      );
    }
    _didSelect = true;
  }

  void _releaseSelection({bool deferNotify = false}) {
    if (_released) {
      return;
    }
    _released = true;
    final access = _access;
    final patientId = widget.relationship.patientId;
    if (access == null || access.selectedPatientId != patientId) {
      return;
    }
    if (deferNotify) {
      // Avoid notifying record-route listeners while this route disposes.
      scheduleMicrotask(() {
        if (access.selectedPatientId == patientId) {
          access.clearSelection();
        }
      });
      return;
    }
    access.clearSelection();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _access = AppSessionScope.of(context).recordsAccess;
    // Select once when entering; never re-select after release.
    if (!_released && !_didSelect) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _released) {
          return;
        }
        _ensureSelected();
      });
    }
  }

  @override
  void dispose() {
    _releaseSelection(deferNotify: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final access = AppSessionScope.of(context).recordsAccess;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _releaseSelection();
        }
      },
      child: ListenableBuilder(
        listenable: access,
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
              state.grant.patientId != widget.relationship.patientId) {
            return const CaretakerAccessUnavailableView(
              message:
                  'Access to this patient is not confirmed. Records stay hidden.',
            );
          }

          final grant = state.grant;
          return Scaffold(
            backgroundColor: AppColors.white,
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 24,
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () {
                        _releaseSelection();
                        Navigator.of(context).pop();
                      },
                      child: const Text('‹  Caretaker dashboard'),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    grant.patientDisplayName,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Linked patient records (read-only)',
                    style: TextStyle(color: AppColors.muted, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    grant.relationship?.status == RelationshipStatus.active
                        ? 'Link status: Active'
                        : 'Link status: Unavailable',
                    style: const TextStyle(
                      color: AppColors.teal,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 24),
                  _ActionButton(
                    label: 'Activity history',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              const AuthenticatedActivityHistoryScreen(
                                backLabel: '‹  Linked patient',
                              ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  _ActionButton(
                    label: 'Risk assessment',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              const AuthenticatedRiskAssessmentScreen(
                                backLabel: '‹  Linked patient',
                              ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  _ActionButton(
                    label: 'Emergency Incident Log',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AuthenticatedIncidentLogScreen(
                            backLabel: '‹  Linked patient',
                          ),
                        ),
                      );
                    },
                  ),
                  if (isEmergencyAlertInboxEnabled &&
                      AppSessionScope.of(context).emergencyAlertService !=
                          null) ...[
                    const SizedBox(height: 12),
                    _ActionButton(
                      label: 'Emergency alerts',
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const AuthenticatedEmergencyAlertsScreen(
                                  backLabel: '‹  Linked patient',
                                ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(onPressed: onPressed, child: Text(label)),
    );
  }
}
