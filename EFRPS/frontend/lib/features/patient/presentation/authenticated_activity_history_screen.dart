import 'dart:async';

import 'package:flutter/material.dart';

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
import 'activity_history_screen.dart';

/// Authenticated activity windows list; opens access-aware detail routes.
class AuthenticatedActivityHistoryScreen extends StatefulWidget {
  const AuthenticatedActivityHistoryScreen({
    super.key,
    this.backLabel = '‹  Dashboard',
  });

  final String backLabel;

  @override
  State<AuthenticatedActivityHistoryScreen> createState() =>
      _AuthenticatedActivityHistoryScreenState();
}

class _AuthenticatedActivityHistoryScreenState
    extends State<AuthenticatedActivityHistoryScreen> {
  RecordsAccessController? _access;
  PatientRecordService? _records;
  StreamSubscription<PatientRecordListObservation<ActivityWindowSummary>>?
  _windowsSub;
  final _pageLoader = PatientRecordPageLoader<ActivityWindowSummary>();

  int _boundGeneration = -1;
  String? _boundPatientId;
  PatientRecordListObservation<ActivityWindowSummary>? _firstPage;
  List<ActivityWindowSummary> _appendedItems = const [];
  PatientRecordPageCursor? _nextCursor;
  Object? _windowsError;
  Object? _loadMoreError;
  bool _windowsLoading = false;
  bool _loadingMore = false;
  String? _openingWindowId;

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
    _cancelWatch();
    _pageLoader.dispose();
    super.dispose();
  }

  void _cancelWatch() {
    final sub = _windowsSub;
    _windowsSub = null;
    _boundGeneration = -1;
    _boundPatientId = null;
    _pageLoader.invalidate();
    unawaited(sub?.cancel());
  }

  void _clearLocalState() {
    _firstPage = null;
    _appendedItems = const [];
    _nextCursor = null;
    _windowsError = null;
    _loadMoreError = null;
    _windowsLoading = false;
    _loadingMore = false;
    _openingWindowId = null;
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
      _cancelWatch();
      setState(_clearLocalState);
      return;
    }
    if (_boundGeneration == access.generation &&
        _boundPatientId == grant.patientId &&
        _windowsSub != null) {
      setState(() {});
      return;
    }
    _startWatch(grant, access.generation, records);
  }

  void _propagatePermissionIfNeeded(Object error) {
    if (error is PatientRecordException &&
        error.code == PatientRecordFailureCode.permissionDenied) {
      _access?.reportRecordPermissionDenied(error);
    }
  }

  void _startWatch(
    RecordsAccessGrant grant,
    int generation,
    PatientRecordService records,
  ) {
    _cancelWatch();
    _boundGeneration = generation;
    _boundPatientId = grant.patientId;
    setState(() {
      _clearLocalState();
      _windowsLoading = true;
    });

    final gen = generation;
    final patientId = grant.patientId;
    _windowsSub = records
        .watchActivityWindows(identity: grant.identity, patientId: patientId)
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
                _windowsLoading = false;
                _windowsError = null;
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
              _windowsLoading = false;
              _windowsError = null;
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
              _windowsLoading = false;
              _firstPage = null;
              _appendedItems = const [];
              _nextCursor = null;
              _windowsError = error;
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
        records.watchActivityWindows(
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
        _appendedItems = [
          ..._appendedItems,
          ...observation.items.where(
            (item) => ![
              ...?_firstPage?.items,
              ..._appendedItems,
            ].any((w) => w.identity.documentId == item.identity.documentId),
          ),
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

  void _openWindow({
    required RecordsAccessGrant grant,
    required ActivityWindowSummary window,
  }) {
    if (!window.finalized || _openingWindowId != null) {
      return;
    }
    setState(() => _openingWindowId = window.windowId);
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AuthenticatedActivityHistoryDetailScreen(
              windowId: window.windowId,
              backLabel: grant.isCaretakerView
                  ? '‹  Linked patient'
                  : widget.backLabel,
            ),
          ),
        )
        .whenComplete(() {
          if (mounted) {
            setState(() => _openingWindowId = null);
          }
        });
  }

  List<ActivityWindowSummary> get _mergedWindows {
    final first = _firstPage?.items ?? const <ActivityWindowSummary>[];
    return mergeRecordPages(
      firstPageItems: first,
      appendedItems: _appendedItems,
      documentIdOf: (w) => w.identity.documentId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppSessionScope.of(context);
    return ListenableBuilder(
      listenable: scope.recordsAccess,
      builder: (context, _) {
        final accessState = scope.recordsAccess.state;
        final meta = _viewMeta(accessState, widget.backLabel);

        if (accessState is RecordsAccessLoading) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'Confirming access…',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
          );
        }
        if (accessState is RecordsAccessDenied) {
          return recordsAccessDeniedScreen(
            denied: accessState,
            screenTitle: 'Activity history',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
            onRetry: () => scope.recordsAccess.retrySelectedPatientAccess(),
          );
        }
        if (accessState is! RecordsAccessAuthorized) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'Records are unavailable.',
            backLabel: meta.backLabel,
          );
        }

        final grant = accessState.grant;
        if (_windowsError != null) {
          return RecordsStatusView(
            title: 'Activity history',
            message: describePatientRecordError(_windowsError!),
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
            onRetry: () => _startWatch(
              grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (_windowsLoading && _firstPage == null) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'Loading activity windows…',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
          );
        }
        final windowsObs = _firstPage;
        if (windowsObs == null) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'Activity windows are unavailable.',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
            onRetry: () => _startWatch(
              grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (!windowsObs.isServerConfirmed) {
          return RecordsStatusView(
            title: 'Activity history',
            message:
                'Activity window list is still confirming from the server. '
                'Cached results are not shown as empty or complete records.',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
          );
        }
        if (windowsObs.parseError != null && windowsObs.items.isEmpty) {
          return RecordsStatusView(
            title: 'Activity history',
            message:
                'One or more activity windows could not be read safely. '
                'Totals are not shown.',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
            onRetry: () => _startWatch(
              grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }
        if (windowsObs.isConfirmedEmpty && _appendedItems.isEmpty) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'No activity windows are recorded for this patient yet.',
            backLabel: meta.backLabel,
            viewedPatientName: meta.viewedName,
          );
        }

        final windows = _mergedWindows;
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
                    child: Text(meta.backLabel),
                  ),
                ),
                if (meta.viewedName != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Viewing records for ${meta.viewedName}',
                    style: const TextStyle(color: AppColors.muted),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Activity history',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: AppColors.navy,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Select a finalized reporting window. Coverage opens only '
                  'for server-confirmed complete assemblies.',
                  style: TextStyle(color: AppColors.muted, height: 1.35),
                ),
                if (_paginationResetNotice) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Refreshing… Loaded pages were cleared after the first '
                    'page changed on the server.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ],
                const SizedBox(height: 16),
                for (final window in windows)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      title: Text(
                        '${window.intervalStartText} → ${window.intervalEndText}',
                      ),
                      subtitle: Text(
                        window.finalized
                            ? '${window.segmentCount} segments'
                            : 'Not finalized',
                      ),
                      trailing: _openingWindowId == window.windowId
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right),
                      onTap: window.finalized && _openingWindowId == null
                          ? () => _openWindow(grant: grant, window: window)
                          : null,
                    ),
                  ),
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
                            grant: grant,
                            records: scope.patientRecordService,
                          ),
                    child: Text(_loadingMore ? 'Loading…' : 'Load more'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Continuously watches one assembled window under the active records grant.
class AuthenticatedActivityHistoryDetailScreen extends StatefulWidget {
  const AuthenticatedActivityHistoryDetailScreen({
    super.key,
    required this.windowId,
    this.backLabel = '‹  Dashboard',
  });

  final String windowId;
  final String backLabel;

  @override
  State<AuthenticatedActivityHistoryDetailScreen> createState() =>
      _AuthenticatedActivityHistoryDetailScreenState();
}

class _AuthenticatedActivityHistoryDetailScreenState
    extends State<AuthenticatedActivityHistoryDetailScreen> {
  RecordsAccessController? _access;
  PatientRecordService? _records;
  StreamSubscription<AssembledActivityWindowObservation>? _sub;

  int _boundGeneration = -1;
  String? _boundPatientId;
  AssembledActivityWindowObservation? _observation;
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
        .watchAssembledActivityWindow(
          identity: grant.identity,
          patientId: patientId,
          windowId: widget.windowId,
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
            title: 'Activity history',
            message: 'Confirming access…',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (accessState is RecordsAccessDenied) {
          return recordsAccessDeniedScreen(
            denied: accessState,
            screenTitle: 'Activity history',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => scope.recordsAccess.retrySelectedPatientAccess(),
          );
        }
        if (accessState is! RecordsAccessAuthorized) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'Records are unavailable.',
            backLabel: backLabel,
          );
        }

        if (_error != null) {
          return RecordsStatusView(
            title: 'Activity history',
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
            title: 'Activity history',
            message: 'Loading activity window…',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        final obs = _observation;
        if (obs == null) {
          return RecordsStatusView(
            title: 'Activity history',
            message: 'This activity window is unavailable.',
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
            title: 'Activity history',
            message:
                'This window is still confirming from the server. Coverage '
                'stays hidden until the assembly is server-confirmed.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
          );
        }
        if (!obs.isServerConfirmedComplete || obs.assembly.history == null) {
          return RecordsStatusView(
            title: 'Activity history',
            message:
                obs.assembly.detail ??
                'Coverage is only shown for server-confirmed complete windows.',
            backLabel: backLabel,
            viewedPatientName: viewedName,
            onRetry: () => _start(
              accessState.grant,
              scope.recordsAccess.generation,
              scope.patientRecordService,
            ),
          );
        }

        return ActivityHistoryScreen(
          history: obs.assembly.history,
          viewedPatientName: viewedName,
          backLabel: backLabel,
        );
      },
    );
  }
}

({String backLabel, String? viewedName}) _viewMeta(
  RecordsAccessState accessState,
  String defaultBack,
) {
  if (accessState is RecordsAccessAuthorized &&
      accessState.grant.isCaretakerView) {
    return (
      backLabel: '‹  Linked patient',
      viewedName: accessState.grant.patientDisplayName,
    );
  }
  return (backLabel: defaultBack, viewedName: null);
}
