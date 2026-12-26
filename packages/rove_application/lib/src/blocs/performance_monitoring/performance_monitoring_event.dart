import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// Events for Performance Monitoring BLoC using source-based architecture
@immutable
sealed class PerformanceMonitoringEvent extends Equatable {
  const PerformanceMonitoringEvent();

  @override
  List<Object?> get props => [];
}

/// Load current performance metrics
final class PerformanceMonitoringLoadRequested
    extends PerformanceMonitoringEvent {
  const PerformanceMonitoringLoadRequested();
}

/// Register a performance source with its target rate
final class PerformanceMonitoringSourceRegistered
    extends PerformanceMonitoringEvent {
  final PerformanceSource source;

  const PerformanceMonitoringSourceRegistered({required this.source});

  @override
  List<Object> get props => [source];
}

/// Record a performance event from a source
final class PerformanceMonitoringEventRecorded
    extends PerformanceMonitoringEvent {
  final PerformanceSource source;

  const PerformanceMonitoringEventRecorded({required this.source});

  @override
  List<Object> get props => [source];
}

/// Record a status request sent to the controller
final class PerformanceMonitoringStatusRequested
    extends PerformanceMonitoringEvent {
  const PerformanceMonitoringStatusRequested();
}

/// Request performance analysis
final class PerformanceMonitoringAnalysisRequested
    extends PerformanceMonitoringEvent {
  final int sampleSize;

  const PerformanceMonitoringAnalysisRequested({this.sampleSize = 60});

  @override
  List<Object> get props => [sampleSize];
}

/// Internal event to trigger periodic performance calculations and UI updates
final class PerformanceMonitoringCalculationRequested
    extends PerformanceMonitoringEvent {
  const PerformanceMonitoringCalculationRequested();

  @override
  List<Object> get props => [];
}
