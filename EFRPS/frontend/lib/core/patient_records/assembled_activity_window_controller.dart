import 'dart:async';

import 'package:flutter/foundation.dart';

import 'patient_record_assembly.dart';
import 'patient_record_errors.dart';
import 'patient_record_firestore_access.dart';
import 'patient_record_models.dart';
import 'patient_record_observation.dart';
import 'patient_record_parsing.dart';

/// Production orchestration for [watchAssembledActivityWindow].
///
/// Starts work only when [stream] is listened to. Uses a generation token so
/// cancelled or rebound subscriptions cannot restore stale completeness.
@visibleForTesting
class AssembledActivityWindowController {
  AssembledActivityWindowController({
    required this.patientId,
    required this.windowId,
    required Stream<PatientRecordDocFrame> Function() watchWindow,
    required Stream<PatientRecordQueryFrame> Function(int fetchLimit)
    watchSegments,
  }) : _watchWindow = watchWindow,
       _watchSegments = watchSegments {
    _controller = StreamController<AssembledActivityWindowObservation>(
      onListen: _onListen,
      onCancel: _onCancel,
    );
  }

  final String patientId;
  final String windowId;
  final Stream<PatientRecordDocFrame> Function() _watchWindow;
  final Stream<PatientRecordQueryFrame> Function(int fetchLimit) _watchSegments;

  late final StreamController<AssembledActivityWindowObservation> _controller;

  StreamSubscription<PatientRecordDocFrame>? _windowSub;
  StreamSubscription<PatientRecordQueryFrame>? _segmentsSub;

  PatientRecordDocFrame? _latestWindow;
  PatientRecordQueryFrame? _latestSegments;
  Object? _windowFailure;
  Object? _segmentsFailure;

  int? _boundFetchLimit;
  int _generation = 0;
  var _started = false;
  var _cancelled = false;

  /// Active segment fetch limit after binding; null when not watching segments.
  int? get boundFetchLimit => _boundFetchLimit;

  /// Whether a segment subscription is currently attached.
  bool get hasSegmentSubscription => _segmentsSub != null;

  /// Whether the window subscription is currently attached.
  bool get hasWindowSubscription => _windowSub != null;

  /// Whether underlying listeners were started (stream was listened to).
  bool get didStart => _started;

  Stream<AssembledActivityWindowObservation> get stream => _controller.stream;

  void _onListen() {
    if (_started || _cancelled) {
      return;
    }
    _started = true;
    final gen = _generation;
    _windowSub = _watchWindow().listen(
      (frame) {
        if (_isStale(gen)) {
          return;
        }
        _windowFailure = null;
        _latestWindow = frame;
        _onWindowFrame(frame, gen);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (_isStale(gen)) {
          return;
        }
        _failWindow(mapFirestorePatientRecordError(error), gen);
      },
      cancelOnError: false,
    );
  }

  Future<void> _onCancel() async {
    _cancelled = true;
    // Invalidate before awaiting async cleanup so in-flight events drop.
    _generation += 1;
    final window = _windowSub;
    final segments = _segmentsSub;
    _windowSub = null;
    _segmentsSub = null;
    _latestWindow = null;
    _latestSegments = null;
    _windowFailure = null;
    _segmentsFailure = null;
    _boundFetchLimit = null;
    await window?.cancel();
    await segments?.cancel();
  }

  bool _isStale(int gen) => _cancelled || gen != _generation;

  void _onWindowFrame(PatientRecordDocFrame frame, int gen) {
    if (!frame.exists || frame.data == null) {
      _stopSegments(clearSnapshot: true);
      _emitMissingOrStopped(
        assembly: assembleActivityWindow(
          patientId: patientId,
          windowId: windowId,
          summary: null,
          fetchedSegments: const [],
          fetchedExtraBeyondCount: false,
        ),
        window: frame,
        gen: gen,
      );
      return;
    }

    final ActivityWindowSummary summary;
    try {
      summary = parseActivityWindowDocument(
        documentId: frame.id,
        expectedPatientId: patientId,
        data: frame.data!,
      );
      if (summary.windowId != windowId || summary.patientId != patientId) {
        throw const PatientRecordException(
          PatientRecordFailureCode.malformedRecord,
          'Window summary identity does not match assembly scope.',
        );
      }
    } catch (error) {
      _stopSegments(clearSnapshot: true);
      final mapped = mapFirestorePatientRecordError(error);
      _emit(
        AssembledActivityWindowObservation(
          assembly: AssembledActivityWindow(
            status: ActivityWindowAssemblyStatus.malformedWindow,
            patientId: patientId,
            windowId: windowId,
            detail: mapped.message,
          ),
          windowIsFromCache: frame.isFromCache,
          windowHasPendingWrites: frame.hasPendingWrites,
          segmentsIsFromCache: false,
          segmentsHasPendingWrites: false,
          error: mapped,
        ),
        gen,
      );
      return;
    }

    if (!summary.finalized) {
      _stopSegments(clearSnapshot: true);
      _emit(
        AssembledActivityWindowObservation(
          assembly: assembleActivityWindow(
            patientId: patientId,
            windowId: windowId,
            summary: summary,
            fetchedSegments: const [],
            fetchedExtraBeyondCount: false,
          ),
          windowIsFromCache: frame.isFromCache,
          windowHasPendingWrites: frame.hasPendingWrites,
          segmentsIsFromCache: false,
          segmentsHasPendingWrites: false,
        ),
        gen,
      );
      return;
    }

    final int fetchLimit;
    try {
      fetchLimit = segmentFetchLimitForWindow(summary.segmentCount);
    } catch (error) {
      _stopSegments(clearSnapshot: true);
      final mapped = mapFirestorePatientRecordError(error);
      _emit(
        AssembledActivityWindowObservation(
          assembly: AssembledActivityWindow(
            status: ActivityWindowAssemblyStatus.malformedWindow,
            patientId: patientId,
            windowId: windowId,
            summary: summary,
            detail: mapped.message,
          ),
          windowIsFromCache: frame.isFromCache,
          windowHasPendingWrites: frame.hasPendingWrites,
          segmentsIsFromCache: false,
          segmentsHasPendingWrites: false,
          error: mapped,
        ),
        gen,
      );
      return;
    }

    if (_boundFetchLimit != fetchLimit) {
      _rebindSegments(fetchLimit, gen);
      // Wait for the first fresh segment frame after rebinding.
      return;
    }

    _emitCombined(summary: summary, window: frame, gen: gen);
  }

  void _rebindSegments(int fetchLimit, int gen) {
    // Clear retained segment snapshot before attaching the new query.
    _latestSegments = null;
    _segmentsFailure = null;
    final previous = _segmentsSub;
    _segmentsSub = null;
    _boundFetchLimit = fetchLimit;
    previous?.cancel();

    if (_isStale(gen)) {
      return;
    }

    final segmentGen = _generation;
    _segmentsSub = _watchSegments(fetchLimit).listen(
      (frame) {
        if (_isStale(segmentGen)) {
          return;
        }
        _segmentsFailure = null;
        _latestSegments = frame;
        _emitCombined(gen: segmentGen);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (_isStale(segmentGen)) {
          return;
        }
        _failSegments(mapFirestorePatientRecordError(error), segmentGen);
      },
      cancelOnError: false,
    );
  }

  void _stopSegments({required bool clearSnapshot}) {
    final previous = _segmentsSub;
    _segmentsSub = null;
    _boundFetchLimit = null;
    if (clearSnapshot) {
      _latestSegments = null;
      _segmentsFailure = null;
    }
    previous?.cancel();
  }

  void _failWindow(PatientRecordException error, int gen) {
    _windowFailure = error;
    _latestWindow = null;
    _stopSegments(clearSnapshot: true);
    if (_isStale(gen) || _controller.isClosed) {
      return;
    }
    _controller.addError(error);
  }

  void _failSegments(PatientRecordException error, int gen) {
    _segmentsFailure = error;
    _latestSegments = null;
    if (_isStale(gen) || _controller.isClosed) {
      return;
    }
    // Invalidate completeness: emit error; retained window alone cannot succeed.
    _controller.addError(error);
  }

  void _emitMissingOrStopped({
    required AssembledActivityWindow assembly,
    required PatientRecordDocFrame window,
    required int gen,
  }) {
    _emit(
      AssembledActivityWindowObservation(
        assembly: assembly,
        windowIsFromCache: window.isFromCache,
        windowHasPendingWrites: window.hasPendingWrites,
        segmentsIsFromCache: false,
        segmentsHasPendingWrites: false,
      ),
      gen,
    );
  }

  void _emitCombined({
    ActivityWindowSummary? summary,
    PatientRecordDocFrame? window,
    required int gen,
  }) {
    if (_isStale(gen)) {
      return;
    }
    if (_windowFailure != null || _segmentsFailure != null) {
      // Failures are surfaced via addError; never assemble from retained data.
      return;
    }

    final windowFrame = window ?? _latestWindow;
    if (windowFrame == null) {
      return;
    }

    ActivityWindowSummary? resolvedSummary = summary;
    if (resolvedSummary == null) {
      if (!windowFrame.exists || windowFrame.data == null) {
        _emitMissingOrStopped(
          assembly: assembleActivityWindow(
            patientId: patientId,
            windowId: windowId,
            summary: null,
            fetchedSegments: const [],
            fetchedExtraBeyondCount: false,
          ),
          window: windowFrame,
          gen: gen,
        );
        return;
      }
      try {
        resolvedSummary = parseActivityWindowDocument(
          documentId: windowFrame.id,
          expectedPatientId: patientId,
          data: windowFrame.data!,
        );
        if (resolvedSummary.windowId != windowId ||
            resolvedSummary.patientId != patientId) {
          throw const PatientRecordException(
            PatientRecordFailureCode.malformedRecord,
            'Window summary identity does not match assembly scope.',
          );
        }
      } catch (error) {
        final mapped = mapFirestorePatientRecordError(error);
        _emit(
          AssembledActivityWindowObservation(
            assembly: AssembledActivityWindow(
              status: ActivityWindowAssemblyStatus.malformedWindow,
              patientId: patientId,
              windowId: windowId,
              detail: mapped.message,
            ),
            windowIsFromCache: windowFrame.isFromCache,
            windowHasPendingWrites: windowFrame.hasPendingWrites,
            segmentsIsFromCache: false,
            segmentsHasPendingWrites: false,
            error: mapped,
          ),
          gen,
        );
        return;
      }
    }

    final segmentsFrame = _latestSegments;
    if (segmentsFrame == null) {
      return;
    }

    final parsed = <AuthenticatedActivitySegment>[];
    Object? segmentParseError;
    for (final doc in segmentsFrame.docs) {
      try {
        parsed.add(
          parseActivitySegmentDocument(
            documentId: doc.id,
            expectedPatientId: patientId,
            expectedWindowId: windowId,
            data: doc.data!,
          ),
        );
      } catch (error) {
        segmentParseError ??= mapFirestorePatientRecordError(error);
      }
    }

    if (segmentParseError != null) {
      final mapped = segmentParseError is PatientRecordException
          ? segmentParseError
          : mapFirestorePatientRecordError(segmentParseError);
      _emit(
        AssembledActivityWindowObservation(
          assembly: AssembledActivityWindow(
            status: ActivityWindowAssemblyStatus.malformedSegments,
            patientId: patientId,
            windowId: windowId,
            summary: resolvedSummary,
            detail: mapped.message,
          ),
          windowIsFromCache: windowFrame.isFromCache,
          windowHasPendingWrites: windowFrame.hasPendingWrites,
          segmentsIsFromCache: segmentsFrame.isFromCache,
          segmentsHasPendingWrites: segmentsFrame.hasPendingWrites,
          error: mapped,
        ),
        gen,
      );
      return;
    }

    final expected = resolvedSummary.segmentCount;
    final extra = parsed.length > expected;
    final assembly = assembleActivityWindow(
      patientId: patientId,
      windowId: windowId,
      summary: resolvedSummary,
      fetchedSegments: extra ? parsed.sublist(0, expected) : parsed,
      fetchedExtraBeyondCount: extra,
    );

    Object? assemblyError;
    if (!assembly.isComplete &&
        assembly.status != ActivityWindowAssemblyStatus.notFinalized &&
        assembly.status != ActivityWindowAssemblyStatus.missing) {
      assemblyError = PatientRecordException(
        assembly.status == ActivityWindowAssemblyStatus.incomplete
            ? PatientRecordFailureCode.incompleteWindow
            : PatientRecordFailureCode.malformedRecord,
        assembly.detail ?? 'Activity window assembly failed.',
      );
    }

    _emit(
      AssembledActivityWindowObservation(
        assembly: assembly,
        windowIsFromCache: windowFrame.isFromCache,
        windowHasPendingWrites: windowFrame.hasPendingWrites,
        segmentsIsFromCache: segmentsFrame.isFromCache,
        segmentsHasPendingWrites: segmentsFrame.hasPendingWrites,
        error: assemblyError,
      ),
      gen,
    );
  }

  void _emit(AssembledActivityWindowObservation observation, int gen) {
    if (_isStale(gen) || _controller.isClosed) {
      return;
    }
    _controller.add(observation);
  }
}
