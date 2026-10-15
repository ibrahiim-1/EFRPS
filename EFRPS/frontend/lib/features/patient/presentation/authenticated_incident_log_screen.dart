import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/fall_response/fall_response_controller.dart';
import '../../../core/fall_response/fall_response_feature.dart';
import '../../../core/fall_response/fall_response_service.dart';
import '../../../core/patient_records/patient_record_errors.dart';
import '../../../core/patient_records/patient_record_models.dart';
import '../../../core/patient_records/patient_record_observation.dart';
import '../../../core/patient_records/patient_record_page_loader.dart';
import '../../../core/patient_records/patient_record_service.dart';
import '../../../core/patient_records/records_access_controller.dart';
import '../../../core/patient_records/records_access_models.dart';
import '../../../core/patient_records/records_status_view.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../emergency/fall_confirmation_statuses.dart';
import 'fall_response_action_panel.dart';
import 'patient_incident_details_screen.dart';

/// Authenticated incident log. Navigation uses Firestore document IDs.
class AuthenticatedIncidentLogScreen extends StatefulWidget {
  const AuthenticatedIncidentLogScreen({
    super.key,
    this.backLabel = '‹  Dashboard',
  });

  final String backLabel;

  @override
  State<AuthenticatedIncidentLogScreen> createState() =>
      _AuthenticatedIncidentLogScreenState();
}

class _AuthenticatedIncidentLogScreenState
    extends State<AuthenticatedIncidentLogScreen> {
  RecordsAccessController? _access;
  PatientRecordService? _records;
  StreamSubscription<PatientRecordListObservation<AuthenticatedFallEvent>>?
  _sub;
  final _pageLoader = PatientRecordPageLoader<AuthenticatedFallEvent>();

  int _boundGeneration = -1;
  String? _boundPatientId;
  PatientRecordListObservation<AuthenticatedFallEvent>? _firstPage;
  List<AuthenticatedFallEvent> _appendedItems = const [];
  Object? _error;
  Object? _loadMoreError;
  bool _loading = false;
  PatientRecordPageCursor? _nextCursor;
  bool _loadingMore = false;

  /// Set when a first-page refresh clears previously appended pages.
  bool _paginationResetNotice = false;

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
    _pageLoader.dispose();
    super.dispose();
  }

  void _cancel() {
    final sub = _sub;
    _sub = null;
    _boundGeneration = -1;
    _boundPatientId = null;
    _pageLoader.invalidate();
    unawaited(sub?.cancel());
  }

  void _clearLocal() {
    _firstPage = null;
    _appendedItems = const [];
    _error = null;
    _loadMoreError = null;
    _loading = false;
    _nextCursor = null;
    _loadingMore = false;
    _paginationResetNotice = false;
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
    _startFirstPage(grant, access.generation, records);
  }

  void _propagatePermissionIfNeeded(Object error) {
    if (error is PatientRecordException &&
        error.code == PatientRecordFailureCode.permissionDenied) {
      _access?.reportRecordPermissionDenied(error);
    }
  }

  void _startFirstPage(
    RecordsAccessGrant grant,
    int generation,
    PatientRecordService records,
  ) {
    _cancel();
    _boundGeneration = generation;
    _boundPatientId = grant.patientId;
    setState(() {
      _clearLocal();
      _loading = true;
    });

    final gen = generation;
    final patientId = grant.patientId;
    _sub = records
        .watchFallEvents(identity: grant.identity, patientId: patientId)
        .listen(
          (observation) {
            if (!mounted ||
                gen != _boundGeneration ||
                patientId != _boundPatientId) {
              return;
            }
            if (!observation.isServerConfirmed) {
              // Hide all record content while unconfirmed — do not retain a
              // prior confirmed page as if it were current.
              _pageLoader.invalidate();
              setState(() {
                _loading = false;
                _error = null;
                _loadMoreError = null;
                _loadingMore = false;
                _firstPage = observation;
                _appendedItems = const [];
                _nextCursor = null;
                _paginationResetNotice = false;
              });
              return;
            }
            // Refresh policy: first-page updates reset the loaded range so
            // appended pages cannot form a disconnected fragment.
            final hadAppended = _appendedItems.isNotEmpty;
            _pageLoader.invalidate();
            setState(() {
              _loading = false;
              _loadingMore = false;
              _error = null;
              if (observation.parseError != null) {
                _loadMoreError = observation.parseError;
              } else {
                _loadMoreError = null;
              }
              _firstPage = observation;
              _nextCursor = observation.nextCursor;
              _appendedItems = const [];
              _paginationResetNotice = hadAppended;
            });
          },
          onError: (Object error, StackTrace _) {
            if (!mounted ||
                gen != _boundGeneration ||
                patientId != _boundPatientId) {
              return;
            }
            _propagatePermissionIfNeeded(error);
            setState(() {
              _loading = false;
              _firstPage = null;
              _appendedItems = const [];
              _nextCursor = null;
              _error = error;
            });
          },
          cancelOnError: false,
        );
  }

  Future<void> _loadMore({
    required RecordsAccessGrant grant,
    required PatientRecordService records,
  }) async {
    final cursor = _nextCursor;
    if (cursor == null || _loadingMore) {
      return;
    }
    final gen = _boundGeneration;
    final patientId = grant.patientId;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });

    int? requestToken;
    try {
      final observation = await _pageLoader.waitForServerConfirmed(
        records.watchFallEvents(
          identity: grant.identity,
          patientId: patientId,
          cursor: cursor,
        ),
        isCurrent: (token) {
          requestToken = token;
          return mounted &&
              token == _pageLoader.token &&
              gen == _boundGeneration &&
              patientId == _boundPatientId &&
              _access?.authorizedGrant != null;
        },
      );
      if (!mounted ||
          gen != _boundGeneration ||
          patientId != _boundPatientId ||
          requestToken == null ||
          requestToken != _pageLoader.token ||
          _access?.authorizedGrant == null) {
        return;
      }
      setState(() {
        _loadingMore = false;
        _paginationResetNotice = false;
        final existingIds = {
          for (final e in [...?_firstPage?.items, ..._appendedItems])
            e.identity.documentId,
        };
        _appendedItems = [
          ..._appendedItems,
          for (final item in observation.items)
            if (existingIds.add(item.identity.documentId)) item,
        ];
        _nextCursor = observation.nextCursor;
        if (observation.parseError != null) {
          _loadMoreError = observation.parseError;
        }
      });
    } catch (error) {
      if (!mounted ||
          gen != _boundGeneration ||
          patientId != _boundPatientId ||
          requestToken == null ||
          requestToken != _pageLoader.token) {
        return;
      }
      _propagatePermissionIfNeeded(error);
      setState(() {
        _loadingMore = false;
        _loadMoreError = error;
      });
    }
  }

  List<AuthenticatedFallEvent> get _mergedItems {
    final first = _firstPage?.items ?? const <AuthenticatedFallEvent>[];
    return mergeRecordPages(
      firstPageItems: first,
      appendedItems: _appendedItems,
      documentIdOf: (e) => e.identity.documentId,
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
            title: 'Emergency Incident Log',
            message: 'Confirming access…',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (accessState is RecordsAccessDenied) {
          return recordsAccessDeniedScreen(
            denied: accessState,
            screenTitle: 'Emergency Incident Log',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => scope.recordsAccess.retrySelectedPatientAccess(),
          );
        }
        if (accessState is! RecordsAccessAuthorized) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message: 'Records are unavailable.',
            backLabel: backLabel,
          );
        }

        if (_error != null && _firstPage == null) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message: describePatientRecordError(_error!),
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => _startFirstPage(
              accessState.grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (_loading && _firstPage == null) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message: 'Loading incidents…',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        final page = _firstPage;
        if (page == null) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message: 'Incidents are unavailable.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (!page.isServerConfirmed) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message:
                'Incident list is still confirming from the server. Cached '
                'results are not shown as empty or complete logs.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (page.parseError != null && page.items.isEmpty) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message:
                'Incident records could not be read safely. They are not '
                'shown as an empty log.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => _startFirstPage(
              accessState.grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (page.isConfirmedEmpty && _appendedItems.isEmpty) {
          return RecordsStatusView(
            title: 'Emergency Incident Log',
            message: 'No incidents are recorded for this patient yet.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }

        final items = _mergedItems;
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
                    child: Text(backLabel),
                  ),
                ),
                if (viewedName != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Viewing records for $viewedName',
                    style: const TextStyle(color: AppColors.muted),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Emergency Incident Log',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: AppColors.navy,
                  ),
                ),
                if (page.parseError != null) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Some incidents on this page could not be read safely '
                    'and were skipped.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ],
                if (_paginationResetNotice) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Refreshing… Loaded pages were cleared after the first '
                    'page changed on the server.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ],
                const SizedBox(height: 16),
                for (final event in items) ...[
                  _IncidentTile(
                    event: event,
                    onOpen: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AuthenticatedIncidentDetailScreen(
                            documentId: event.identity.documentId,
                            backLabel: '‹  Incident log',
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (_loadMoreError != null) ...[
                  Text(
                    describePatientRecordError(_loadMoreError!),
                    style: const TextStyle(color: AppColors.muted),
                  ),
                  const SizedBox(height: 8),
                ],
                if (_nextCursor != null)
                  OutlinedButton(
                    onPressed: _loadingMore
                        ? null
                        : () => _loadMore(
                            grant: accessState.grant,
                            records: scope.patientRecordService,
                          ),
                    child: Text(_loadingMore ? 'Loading…' : 'Load more'),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'An emergency record does not confirm a fall or injury.',
                  style: TextStyle(color: AppColors.muted, height: 1.4),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _IncidentTile extends StatelessWidget {
  const _IncidentTile({required this.event, required this.onOpen});

  final AuthenticatedFallEvent event;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final record = event.record;
    final emergency = record.isEmergency;
    final resolved = record.resolvedAt;
    return Material(
      color: emergency ? AppColors.statusDisconnectedFill : AppColors.cardFill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                record.outcomeTitle,
                style: TextStyle(
                  color: emergency
                      ? AppColors.statusDisconnectedTitle
                      : AppColors.navy,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                record.startedAt,
                style: const TextStyle(color: AppColors.muted, fontSize: 14),
              ),
              if (resolved != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Resolved $resolved',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13),
                ),
              ],
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onOpen,
                  child: const Text('View details'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Watches one fall event by Firestore document id; clears on access loss.
class AuthenticatedIncidentDetailScreen extends StatefulWidget {
  const AuthenticatedIncidentDetailScreen({
    super.key,
    required this.documentId,
    this.backLabel = '‹  Incident log',
    this.requiredLinkId,
    this.requiredPatientId,
  });

  final String documentId;
  final String backLabel;

  /// When set (caretaker alert inbox), grant.relationship.linkId must match.
  /// Prevents an old route from silently adopting a new relationship grant.
  final String? requiredLinkId;

  /// When set, authorized grant.patientId must match this pinned patient.
  final String? requiredPatientId;

  @override
  State<AuthenticatedIncidentDetailScreen> createState() =>
      _AuthenticatedIncidentDetailScreenState();
}

class _AuthenticatedIncidentDetailScreenState
    extends State<AuthenticatedIncidentDetailScreen> {
  RecordsAccessController? _access;
  PatientRecordService? _records;
  FallResponseService? _fallResponseService;
  FallResponseController? _fallResponse;
  StreamSubscription<PatientRecordDocumentObservation<AuthenticatedFallEvent>>?
  _sub;

  int _boundGeneration = -1;
  String? _boundPatientId;
  PatientRecordDocumentObservation<AuthenticatedFallEvent>? _observation;
  Object? _error;
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppSessionScope.of(context);
    _records = scope.patientRecordService;
    _fallResponseService = scope.fallResponseService;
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
    _fallResponse?.dispose();
    _fallResponse = null;
    final sub = _sub;
    _sub = null;
    unawaited(sub?.cancel());
    super.dispose();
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
    if (grant == null || !_grantMatchesPinnedContext(grant)) {
      final sub = _sub;
      _sub = null;
      unawaited(sub?.cancel());
      _fallResponse?.dispose();
      _fallResponse = null;
      setState(() {
        _observation = null;
        _error = grant == null
            ? null
            : 'This incident route is pinned to a prior link context. '
                  'Access under a different relationship is not shown here.';
        _loading = false;
        _boundGeneration = -1;
        _boundPatientId = null;
      });
      return;
    }
    if (_boundGeneration == access.generation &&
        _boundPatientId == grant.patientId &&
        _sub != null) {
      setState(() {});
      _syncFallResponse(accessState: access.state);
      return;
    }
    _start(grant, access.generation, records);
    _syncFallResponse(accessState: access.state);
  }

  bool _grantMatchesPinnedContext(RecordsAccessGrant grant) {
    final requiredPatientId = widget.requiredPatientId;
    if (requiredPatientId != null && grant.patientId != requiredPatientId) {
      return false;
    }
    final requiredLinkId = widget.requiredLinkId;
    if (requiredLinkId == null) {
      return true;
    }
    final relationship = grant.relationship;
    if (relationship == null) {
      // Patient self-access must not satisfy a caretaker-pinned link route.
      return false;
    }
    return relationship.linkId == requiredLinkId &&
        relationship.patientId == grant.patientId;
  }

  void _syncFallResponse({RecordsAccessState? accessState}) {
    if (!mounted) {
      return;
    }
    final access = _access;
    final service = _fallResponseService;
    final obs = _observation;
    final state =
        accessState ??
        (access != null ? access.state : const RecordsAccessLoading());
    if (!kFallResponseUiEnabled ||
        service == null ||
        state is! RecordsAccessAuthorized ||
        obs == null ||
        !obs.isServerConfirmed ||
        obs.isMalformed ||
        obs.value == null) {
      _fallResponse?.dispose();
      _fallResponse = null;
      return;
    }
    final grant = state.grant;
    _fallResponse ??= FallResponseController(service: service);
    _fallResponse!.bind(
      accessGeneration: access?.generation ?? _boundGeneration,
      identity: grant.identity,
      patientId: grant.patientId,
      fallDocumentId: widget.documentId,
      patientSelf: grant.isPatientSelf,
      fallStatus: obs.value!.record.status,
      fallServerConfirmed: true,
    );
  }

  void _start(
    RecordsAccessGrant grant,
    int generation,
    PatientRecordService records,
  ) {
    final previous = _sub;
    _sub = null;
    unawaited(previous?.cancel());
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
        .watchFallEvent(
          identity: grant.identity,
          patientId: patientId,
          documentId: widget.documentId,
        )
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
            _syncFallResponse(accessState: null);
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
        if (accessState is! RecordsAccessAuthorized) {
          return RecordsStatusView(
            title: 'Incident details',
            message: accessState is RecordsAccessDenied
                ? (accessState.message ??
                      recordsAccessDenialMessage(accessState.reason))
                : 'Access to this incident ended.',
            backLabel: widget.backLabel,
            onRetry: accessState is RecordsAccessDenied
                ? () => scope.recordsAccess.retrySelectedPatientAccess()
                : null,
          );
        }
        if (!_grantMatchesPinnedContext(accessState.grant)) {
          return RecordsStatusView(
            title: 'Incident details',
            message:
                'This incident route is pinned to a prior link context. '
                'Access under a different relationship is not shown here.',
            backLabel: widget.backLabel,
          );
        }
        if (_error != null) {
          return RecordsStatusView(
            title: 'Incident details',
            message: _error is String
                ? _error! as String
                : describePatientRecordError(_error!),
            backLabel: widget.backLabel,
          );
        }
        if (_loading && _observation == null) {
          return RecordsStatusView(
            title: 'Incident details',
            message: 'Loading incident…',
            backLabel: widget.backLabel,
          );
        }
        final obs = _observation;
        if (obs == null || !obs.isServerConfirmed) {
          return RecordsStatusView(
            title: 'Incident details',
            message: 'Incident details are still confirming from the server.',
            backLabel: widget.backLabel,
          );
        }
        if (obs.isMalformed) {
          return RecordsStatusView(
            title: 'Incident details',
            message: 'This incident could not be read safely.',
            backLabel: widget.backLabel,
          );
        }
        if (obs.isConfirmedMissing || obs.value == null) {
          return RecordsStatusView(
            title: 'Incident details',
            message: 'This incident document is missing.',
            backLabel: widget.backLabel,
          );
        }

        _syncFallResponse(accessState: accessState);
        final fallPanel =
            kFallResponseUiEnabled &&
                _fallResponse != null &&
                accessState.grant.isPatientSelf &&
                obs.value!.record.status == FallConfirmationStatus.possibleFall
            ? FallResponseActionPanel(controller: _fallResponse!)
            : null;

        return PatientIncidentDetailsScreen(
          patientId: accessState.grant.patientId,
          event: obs.value!.record,
          fallResponsePanel: fallPanel,
        );
      },
    );
  }
}
