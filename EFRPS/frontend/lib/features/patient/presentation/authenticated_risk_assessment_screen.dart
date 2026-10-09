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
import 'risk_assessment_screen.dart';

/// Authenticated latest risk snapshot (never falls back to an older document).
class AuthenticatedRiskAssessmentScreen extends StatefulWidget {
  const AuthenticatedRiskAssessmentScreen({
    super.key,
    this.backLabel = '‹  Dashboard',
  });

  final String backLabel;

  @override
  State<AuthenticatedRiskAssessmentScreen> createState() =>
      _AuthenticatedRiskAssessmentScreenState();
}

class _AuthenticatedRiskAssessmentScreenState
    extends State<AuthenticatedRiskAssessmentScreen> {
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
      setState(() {
        _observation = null;
        _error = null;
        _loading = false;
      });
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
        final authorized = accessState is RecordsAccessAuthorized
            ? accessState
            : null;
        final caretaker = authorized?.grant.isCaretakerView ?? false;
        final backLabel = caretaker ? '‹  Linked patient' : widget.backLabel;
        final viewedName = caretaker
            ? authorized?.grant.patientDisplayName
            : null;

        if (accessState is RecordsAccessLoading) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: 'Confirming access…',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (accessState is RecordsAccessDenied) {
          return recordsAccessDeniedScreen(
            denied: accessState,
            screenTitle: 'Risk assessment',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => scope.recordsAccess.retrySelectedPatientAccess(),
          );
        }
        if (accessState is! RecordsAccessAuthorized) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: 'Records are unavailable.',
            backLabel: backLabel,
          );
        }

        if (_error != null) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: describePatientRecordError(_error!),
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => _start(
              accessState.grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (_loading && _observation == null) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: 'Loading latest risk assessment…',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        final obs = _observation;
        if (obs == null) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: 'Risk assessment is unavailable.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => _start(
              accessState.grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (!obs.isServerConfirmed) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message:
                'Risk assessment is still confirming from the server. '
                'Cached snapshots are not shown as current results.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (obs.isMalformed) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message:
                'The latest risk snapshot could not be read safely. An older '
                'snapshot is not substituted.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => _start(
              accessState.grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (obs.isConfirmedMissing) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: 'No risk assessment snapshot is recorded yet.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (!obs.isConfirmedPresent || obs.value == null) {
          return RecordsStatusView(
            title: 'Risk assessment',
            message: 'Risk assessment is unavailable.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }

        return RiskAssessmentScreen(
          snapshot: obs.value!.snapshot,
          viewedPatientName: viewedName,
          backLabel: backLabel,
        );
      },
    );
  }
}
