import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import 'performance_monitoring_event.dart';
import 'performance_monitoring_state.dart';

/// Performance Monitoring BLoC using source-based event architecture
///
/// Handles source registration and simple event recording, performs all performance
/// calculations, smoothing, and provides unified metrics to UI.
///
/// ARCHITECTURAL NOTE: This BLoC intentionally uses internal error handling
/// and should NOT be migrated to use UserTasksRepository. The errors here represent
/// technical/diagnostic system failures (performance calculation errors), not
/// user-actionable tasks. Performance metrics are for analytics and system
/// monitoring, not task reporting to users.
final _log = Logger('PerformanceMonitoringBloc');

class PerformanceMonitoringBloc
    extends Bloc<PerformanceMonitoringEvent, PerformanceMonitoringState> {
  // Source registration and event tracking
  final Map<PerformanceSource, List<DateTime>> _sourceEventTimestamps = {};
  final Set<PerformanceSource> _registeredSources = {};

  // Periodic calculation timer
  Timer? _calculationTimer;

  /// The owner of the link. A source that measures the link holds no rate
  /// while it is closed, so the metrics project the connection state
  /// rather than leaving each reader to decide whether a zero means
  /// "slow" or "absent" (§spec:performance-indicator).
  final ConnectionStateProvider _link;
  StreamSubscription<CncConnectionState>? _linkSubscription;

  /// The time source, injectable so tests can step the window.
  final DateTime Function() _clock;

  /// The link the link sources' rates belong to, or null while closed.
  int? _measuredGeneration;

  /// When the link being measured opened.
  DateTime _linkOpenedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Times of the status requests sent within the window.
  final List<DateTime> _requestTimestamps = [];

  /// The quality of the open link, or null while it is closed. The next
  /// quality is a function of this one (§spec:link-quality).
  LinkQuality? _linkQuality;

  /// Forgets what the last link measured. A link that opened starts at its
  /// target rate rather than climbing from zero
  /// (§spec:performance-indicator).
  void _startLink({required bool isOpen}) {
    for (final source in _registeredSources.where((s) => s.measuresLink)) {
      _sourceEventTimestamps[source]?.clear();
    }
    _requestTimestamps.clear();
    _linkQuality = isOpen ? LinkQuality.starting(_linkSource.targetRate) : null;
  }

  static const _linkSource = CommunicationSource();

  // Configuration
  static const Duration _windowDuration = Duration(
    seconds: 2,
  ); // 2-second sliding window
  static const Duration _updateInterval = Duration(
    milliseconds: 250,
  ); // Update UI every 250ms
  static const double _smoothingFactor = 0.3; // Exponential smoothing factor

  // Smoothed values per source
  final Map<PerformanceSource, double> _smoothedRates = {};

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [PerformanceMonitoringState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    PerformanceMonitoringState current,
    PerformanceMonitoringState next,
  ) => switch (current) {
    PerformanceMonitoringInitial() =>
      next is PerformanceMonitoringLoading ||
          next is PerformanceMonitoringLoaded,
    PerformanceMonitoringLoading() =>
      next is PerformanceMonitoringLoaded || next is PerformanceMonitoringError,
    PerformanceMonitoringLoaded() =>
      next is PerformanceMonitoringLoaded || next is PerformanceMonitoringError,
    PerformanceMonitoringError() =>
      next is PerformanceMonitoringLoaded || next is PerformanceMonitoringError,
  };

  void _emitValidated(
    Emitter<PerformanceMonitoringState> emit,
    PerformanceMonitoringState nextState,
  ) {
    if (isValidTransition(state, nextState)) {
      emit(nextState);
      return;
    }
    assert(
      false,
      'Invalid PerformanceMonitoringBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid PerformanceMonitoringBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  PerformanceMonitoringBloc({
    required ConnectionStateProvider link,
    DateTime Function()? clock,
  }) : _link = link,
       _clock = clock ?? DateTime.now,
       super(const PerformanceMonitoringInitial()) {
    on<PerformanceMonitoringLoadRequested>(_onLoadRequested);
    on<PerformanceMonitoringSourceRegistered>(_onSourceRegistered);
    on<PerformanceMonitoringEventRecorded>(_onEventRecorded);
    on<PerformanceMonitoringStatusRequested>(_onStatusRequested);
    on<PerformanceMonitoringCalculationRequested>(_onCalculationRequested);
    on<PerformanceMonitoringAnalysisRequested>(_onAnalysisRequested);

    // Start periodic calculations
    _startPeriodicCalculations();

    // Start or drop the link rate as soon as the link opens or closes, not
    // at the next tick.
    _linkSubscription = _link.connectionStateStream.listen((_) {
      if (!isClosed) add(const PerformanceMonitoringCalculationRequested());
    });
  }

  /// Start periodic performance calculations and UI updates
  void _startPeriodicCalculations() {
    _calculationTimer = Timer.periodic(_updateInterval, (timer) {
      if (!isClosed) {
        add(const PerformanceMonitoringCalculationRequested());
      }
    });
  }

  /// Load initial performance metrics
  void _onLoadRequested(
    PerformanceMonitoringLoadRequested event,
    Emitter<PerformanceMonitoringState> emit,
  ) {
    _emitValidated(emit, const PerformanceMonitoringLoading());

    // Start with empty calculated metrics
    final metrics = CalculatedPerformanceMetrics.empty();
    _emitValidated(emit, PerformanceMonitoringLoaded(metrics: metrics));
  }

  /// Register a performance source
  void _onSourceRegistered(
    PerformanceMonitoringSourceRegistered event,
    Emitter<PerformanceMonitoringState> emit,
  ) {
    final source = event.source;
    _registeredSources.add(source);
    _sourceEventTimestamps[source] = [];
    _smoothedRates[source] = source.targetRate;
  }

  /// Record a performance event from a source
  void _onEventRecorded(
    PerformanceMonitoringEventRecorded event,
    Emitter<PerformanceMonitoringState> emit,
  ) {
    final source = event.source;
    final now = _clock();

    // Ensure source is registered
    if (!_registeredSources.contains(source)) {
      _log.warning('Event received from unregistered source: ${source.name}');
      add(PerformanceMonitoringSourceRegistered(source: source));
    }

    // Store the event timestamp
    _sourceEventTimestamps[source]?.add(now);

    // Clean old events outside window
    _cleanOldEvents(source, now);
  }

  /// Record a status request sent to the controller
  void _onStatusRequested(
    PerformanceMonitoringStatusRequested event,
    Emitter<PerformanceMonitoringState> emit,
  ) {
    final now = _clock();
    _requestTimestamps.add(now);
    _dropBeforeWindow(_requestTimestamps, now);
  }

  /// Measures the open link over the window that ends at [now].
  ///
  /// A link open for less than a window keeps its starting quality. A link
  /// still silent after one window is measured as it is.
  void _measureLink(DateTime now) {
    final previous = _linkQuality;
    if (previous == null || now.difference(_linkOpenedAt) < _windowDuration) {
      return;
    }
    final reports = _sourceEventTimestamps[_linkSource] ?? [];
    _dropBeforeWindow(reports, now);
    _dropBeforeWindow(_requestTimestamps, now);
    _linkQuality = LinkQuality.next(
      previous: previous,
      measures: LinkMeasures.over(
        reports: reports,
        requestsSent: _requestTimestamps.length,
        now: now,
        window: _windowDuration,
      ),
      targetRate: _linkSource.targetRate,
      now: now,
    );
  }

  /// Perform periodic calculations and emit updated state
  void _onCalculationRequested(
    PerformanceMonitoringCalculationRequested event,
    Emitter<PerformanceMonitoringState> emit,
  ) {
    try {
      final now = _clock();
      final calculatedRates = <PerformanceSource, double>{};

      final generation = _link.openLinkGeneration;
      if (generation != _measuredGeneration) {
        _measuredGeneration = generation;
        _linkOpenedAt = now;
        _startLink(isOpen: generation != null);
      }
      _measureLink(now);

      // Calculate rates for each registered source
      for (final source in _registeredSources) {
        // The link's rate is part of its quality.
        if (source.measuresLink) {
          final link = _linkQuality;
          if (link != null) calculatedRates[source] = link.reportRate;
          continue;
        }

        final currentRate = _calculateRate(source, now);

        // Apply exponential smoothing
        final previousSmoothed = _smoothedRates[source] ?? 0.0;
        final smoothedRate = _applySmoothing(
          previousSmoothed,
          currentRate,
          _smoothingFactor,
        );
        _smoothedRates[source] = smoothedRate;

        // Include in calculated rates if rate > 0
        if (smoothedRate > 0) {
          calculatedRates[source] = smoothedRate;
        }
      }

      // Create calculated metrics
      final metrics = CalculatedPerformanceMetrics.create(
        calculatedRates,
        link: _linkQuality,
      );

      // Emit updated state
      if (state case final PerformanceMonitoringLoaded currentState) {
        _emitValidated(emit, currentState.copyWithMetrics(metrics));
      } else {
        _emitValidated(emit, PerformanceMonitoringLoaded(metrics: metrics));
      }
    } on Exception catch (e) {
      // ARCHITECTURAL NOTE: This error handling is intentionally kept as internal
      // state emission rather than using UserTasksRepository. This represents a
      // technical system failure in performance calculation, not a user-actionable
      // task. Performance metrics are diagnostic/analytics data for developers,
      // not errors that users can resolve.
      _log.severe('Failed to calculate performance metrics', e);
      _emitValidated(
        emit,
        PerformanceMonitoringError(currentMetrics: _getCurrentMetrics()),
      );
    }
  }

  /// Handle analysis request (for debugging/diagnostics)
  void _onAnalysisRequested(
    PerformanceMonitoringAnalysisRequested event,
    Emitter<PerformanceMonitoringState> emit,
  ) {
    getPerformanceStats();
  }

  /// Calculate rate for a specific source from events in sliding window
  double _calculateRate(PerformanceSource source, DateTime now) {
    final timestamps = _sourceEventTimestamps[source];
    if (timestamps == null || timestamps.length < 2) return 0.0;

    final windowStart = now.subtract(_windowDuration);
    final recentTimestamps = timestamps
        .where((timestamp) => timestamp.isAfter(windowStart))
        .toList();

    if (recentTimestamps.length < 2) return 0.0;

    final duration = now.difference(recentTimestamps.first);
    if (duration.inMilliseconds <= 0) return 0.0;

    return (recentTimestamps.length * 1000.0) / duration.inMilliseconds;
  }

  /// Apply exponential smoothing to a value
  double _applySmoothing(
    double previousValue,
    double currentValue,
    double factor,
  ) {
    // If previous was 0 (reset) but current > 0 (coming back online),
    // restart from current value to avoid slow climb from 0
    if (previousValue == 0.0 && currentValue > 0.0) {
      return currentValue;
    }

    return (factor * currentValue) + ((1.0 - factor) * previousValue);
  }

  /// Clean events older than the sliding window for a specific source
  void _cleanOldEvents(PerformanceSource source, DateTime now) {
    final timestamps = _sourceEventTimestamps[source];
    if (timestamps == null) return;

    _dropBeforeWindow(timestamps, now);
  }

  /// Drops the times that left the window ending at [now].
  static void _dropBeforeWindow(List<DateTime> timestamps, DateTime now) {
    final cutoff = now.subtract(_windowDuration);
    timestamps.removeWhere((timestamp) => !timestamp.isAfter(cutoff));
  }

  /// Get current calculated metrics (for error states)
  CalculatedPerformanceMetrics _getCurrentMetrics() {
    final rates = <PerformanceSource, double>{};

    for (final entry in _smoothedRates.entries) {
      if (entry.value > 0 && !entry.key.measuresLink) {
        rates[entry.key] = entry.value;
      }
    }

    final link = _linkQuality;
    if (link != null) rates[_linkSource] = link.reportRate;

    return CalculatedPerformanceMetrics.create(rates, link: link);
  }

  /// Get performance statistics for debugging
  Map<String, dynamic> getPerformanceStats() {
    final stats = <String, dynamic>{
      'registeredSources': _registeredSources.length,
      'windowDuration': _windowDuration.inSeconds,
      'updateInterval': _updateInterval.inMilliseconds,
      'sources': <String, dynamic>{},
    };

    for (final source in _registeredSources) {
      final timestamps = _sourceEventTimestamps[source];
      (stats['sources'] as Map<String, dynamic>)[source.name] = {
        'eventCount': timestamps?.length ?? 0,
        'smoothedRate': (_smoothedRates[source] ?? 0.0).toStringAsFixed(2),
        'targetRate': source.targetRate,
        'units': source.units,
      };
    }

    return stats;
  }

  /// Convenience method for sources to register themselves
  void registerSource(PerformanceSource source) {
    add(PerformanceMonitoringSourceRegistered(source: source));
  }

  /// Convenience method for sources to record events
  void recordEvent(PerformanceSource source) {
    add(PerformanceMonitoringEventRecorded(source: source));
  }

  /// Records a status request sent to the controller, against which the
  /// reports received are counted (§spec:link-quality).
  void recordStatusRequest() {
    add(const PerformanceMonitoringStatusRequested());
  }

  @override
  Future<void> close() async {
    _calculationTimer?.cancel();
    unawaited(_linkSubscription?.cancel());
    _sourceEventTimestamps.clear();
    _registeredSources.clear();
    _smoothedRates.clear();

    return super.close();
  }
}
