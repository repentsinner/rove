import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show WorkCoordinateSystem;
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// Immutable view-model state for the DRO display.
///
/// Aggregates machine coordinates, performance data, fixture labels,
/// and lifecycle visibility into a single state object. The widget
/// needs only one [BlocBuilder] instead of a nested pyramid.
@immutable
class DROViewState extends Equatable {
  /// Whether the DRO should be visible (machine is operational).
  final bool isOperational;

  /// Work position (WPos), null when unavailable.
  final Point? workPosition;

  /// Machine position (MPos), null when unavailable.
  final Point? machinePosition;

  /// Active work coordinate system (G54–G59).
  final WorkCoordinateSystem? workCoordinateSystem;

  /// Display label for the active WCS (e.g. "G54" or user-defined name).
  final String wcsLabel;

  /// Current feed rate in mm/min.
  final double feedRate;

  /// Programmed spindle RPM.
  final double spindleRpm;

  /// Feed override percentage, null when unavailable.
  final int? feedOverride;

  /// Spindle override percentage, null when unavailable.
  final int? spindleOverride;

  /// Whether performance data (feed/spindle) is available.
  final bool hasPerformanceData;

  /// Whether status reports are overdue, so the values are the last known
  /// ones and not current (§spec:status-report-watchdog).
  final bool reportsOverdue;

  const DROViewState({
    this.isOperational = false,
    this.workPosition,
    this.machinePosition,
    this.workCoordinateSystem,
    this.wcsLabel = '',
    this.feedRate = 0.0,
    this.spindleRpm = 0.0,
    this.feedOverride,
    this.spindleOverride,
    this.hasPerformanceData = false,
    this.reportsOverdue = false,
  });

  DROViewState copyWith({
    bool? isOperational,
    Point? workPosition,
    Point? machinePosition,
    WorkCoordinateSystem? workCoordinateSystem,
    String? wcsLabel,
    double? feedRate,
    double? spindleRpm,
    int? feedOverride,
    int? spindleOverride,
    bool? hasPerformanceData,
    bool? reportsOverdue,
    // Allow clearing nullable fields.
    bool clearWorkPosition = false,
    bool clearMachinePosition = false,
    bool clearWorkCoordinateSystem = false,
    bool clearFeedOverride = false,
    bool clearSpindleOverride = false,
  }) {
    return DROViewState(
      isOperational: isOperational ?? this.isOperational,
      workPosition: clearWorkPosition
          ? null
          : workPosition ?? this.workPosition,
      machinePosition: clearMachinePosition
          ? null
          : machinePosition ?? this.machinePosition,
      workCoordinateSystem: clearWorkCoordinateSystem
          ? null
          : workCoordinateSystem ?? this.workCoordinateSystem,
      wcsLabel: wcsLabel ?? this.wcsLabel,
      feedRate: feedRate ?? this.feedRate,
      spindleRpm: spindleRpm ?? this.spindleRpm,
      feedOverride: clearFeedOverride
          ? null
          : feedOverride ?? this.feedOverride,
      spindleOverride: clearSpindleOverride
          ? null
          : spindleOverride ?? this.spindleOverride,
      hasPerformanceData: hasPerformanceData ?? this.hasPerformanceData,
      reportsOverdue: reportsOverdue ?? this.reportsOverdue,
    );
  }

  @override
  List<Object?> get props => [
    isOperational,
    workPosition,
    machinePosition,
    workCoordinateSystem,
    wcsLabel,
    feedRate,
    spindleRpm,
    feedOverride,
    spindleOverride,
    hasPerformanceData,
    reportsOverdue,
  ];
}
