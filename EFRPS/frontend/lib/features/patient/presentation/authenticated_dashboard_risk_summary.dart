import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/patient_records/patient_record_errors.dart';
import '../../../core/patient_records/patient_record_models.dart';
import '../../../core/patient_records/patient_record_observation.dart';
import '../../../core/patient_records/patient_record_service.dart';
import '../../../core/patient_records/records_access_controller.dart';
import '../../../core/patient_records/records_access_models.dart';
import '../../../core/patient_records/records_status_view.dart';
import '../../../core/session/app_session_scope.dart';
import 'patient_dashboard_screen.dart';

/// Latest server-confirmed risk summary for the authenticated patient dashboard.
///
/// Uses [RecordsAccessController] + [PatientRecordService.watchLatestRiskSnapshot]
/// only. Does not recalculate scores or fall back to sample/preview data.
class AuthenticatedDashboardRiskSummary extends StatefulWidget {
  const AuthenticatedDashboardRiskSummary({super.key});

  @override
  State<AuthenticatedDashboardRiskSummary> createState() =>
      _AuthenticatedDashboardRiskSummaryState();
}

class _AuthenticatedDashboardRiskSummaryState
    extends State<AuthenticatedDashboardRiskSummary> {
  RecordsAccessController? _access;
  PatientRecordService? _records;
  StreamSubscription<
    PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>
  >?
  _sub;

  int _boundGeneration = -1;
  String? _boundPatientId;
  PatientRecordDocumentObservation<AuthenticatedRiskSnapshot>? _observation;
  Object? _error;
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppSessionScope.of(context);
    _records = scope.patientRecordService;
    final access = scope.recordsAccess;
    if (!identical(_access, access)) {
      _access?.removeListener(_onAccessChanged);
      _access = access;
      _access!.addListener(_onAccessChanged);
    }
    _onAccessChanged();
  }

  @override
  void dispose() {
    _access?.removeListener(_onAccessChanged);
    _cancel();
    super.dispose();
  }

  void _cancel() {
    final sub = _sub;
    _sub = null;
    _boundGeneration = -1;
    _boundPatientId = null;
    unawaited(sub?.cancel());
  }

  void _clearLocal() {
    _observation = null;
    _error = null;
    _loading = false;
  }

  void _onAccessChanged() {
    if (!mounted) {
      return;
    }
    final access = _access;
    final records = _records;
    if (access == null || records == null) {
      return;
    }
    final grant = access.authorizedGrant;
    if (grant == null) {
      _cancel();
      setState(_clearLocal);
      return;
    }
    if (_boundGeneration == access.generation &&
        _boundPatientId == grant.patientId &&
        _sub != null) {
      setState(() {});
      return;
    }
    _start(grant, access.generation, records);
  }

  void _start(
    RecordsAccessGrant grant,
    int generation,
    PatientRecordService records,
  ) {
    _cancel();
    _boundGeneration = generation;
    _boundPatientId = grant.patientId;
    setState(() {
      _observation = null;
      _error = null;
      _loading = true;
    });
    final gen = generation;
    final patientId = grant.patientId;
    _sub = records
        .watchLatestRiskSnapshot(identity: grant.identity, patientId: patientId)
        .listen(
          (observation) {
            if (!mounted ||
                gen != _boundGeneration ||
                patientId != _boundPatientId) {
              return;
            }
            setState(() {
              _loading = false;
              _error = null;
              _observation = observation;
            });
          },
          onError: (Object error, StackTrace _) {
            if (!mounted ||
                gen != _boundGeneration ||
                patientId != _boundPatientId) {
              return;
            }
            if (error is PatientRecordException &&
                error.code == PatientRecordFailureCode.permissionDenied) {
              _access?.reportRecordPermissionDenied(error);
            }
            setState(() {
              _loading = false;
              _observation = null;
              _error = error;
            });
          },
          cancelOnError: false,
        );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return ListenableBuilder(
      listenable: scope.recordsAccess,
      builder: (context, _) {
        final accessState = scope.recordsAccess.state;
        if (accessState is RecordsAccessLoading) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Confirming access…',
            detail: 'Checking whether risk records can be shown for this session.',
          );
        }
        if (accessState is RecordsAccessDenied) {
          return DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Unavailable',
            detail: recordsAccessDenialMessage(accessState.reason),
          );
        }
        if (accessState is! RecordsAccessAuthorized) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Unavailable',
            detail: 'Records are unavailable for this session.',
          );
        }

        if (_error != null) {
          return DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Could not load',
            detail: describePatientRecordError(_error!),
          );
        }
        if (_loading && _observation == null) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Loading…',
            detail: 'Loading latest risk assessment…',
          );
        }
        final obs = _observation;
        if (obs == null) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Unavailable',
            detail: 'Risk assessment is unavailable.',
          );
        }
        if (!obs.isServerConfirmed) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Confirming…',
            detail:
                'Risk assessment is still confirming from the server. '
                'Cached snapshots are not shown as current results.',
          );
        }
        if (obs.isMalformed) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Could not read',
            detail:
                'The latest risk snapshot could not be read safely. An older '
                'snapshot is not substituted.',
          );
        }
        if (obs.isConfirmedMissing) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'No assessment available',
            detail: 'No risk assessment snapshot is recorded yet.',
          );
        }
        if (!obs.isConfirmedPresent || obs.value == null) {
          return const DashboardInfoCard(
            label: 'Latest risk assessment',
            value: 'Unavailable',
            detail: 'Risk assessment is unavailable.',
          );
        }

        final snapshot = obs.value!.snapshot;
        return DashboardInfoCard(
          label: 'Latest risk assessment',
          value: snapshot.scoreLabel,
          detail:
              '${snapshot.assessedLabel}. '
              'The risk score is not a percentage chance of falling.',
        );
      },
    );
  }
}
