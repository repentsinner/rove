import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart' show DistanceMode, UnitMode;
import 'package:meta/meta.dart';

/// State for [PreRunValidationCubit].
@immutable
sealed class PreRunValidationState extends Equatable {
  const PreRunValidationState();

  /// The program this state's verdict is for, or null when no verdict
  /// stands: no program is loaded, the program is being read, or it could
  /// not be read. The start gate refuses a selected program that is not
  /// this one (§spec:pre-run-validation).
  GCodeFile? get program;

  /// Envelope classification result, if available.
  ToolpathEnvelopeClassification? get envelopeClassification => null;

  /// Whether the current state carries blocking validation findings — the
  /// single predicate the start gate and every reflecting surface key off
  /// (§spec:program-execution). Only a completed report can block; idle and
  /// in-progress states are not blocking.
  bool get hasBlockingErrors => switch (this) {
    PreRunValidationCompleted(:final report) => report.hasBlockingErrors,
    _ => false,
  };

  /// Whether the operator has overridden the blocking findings for this
  /// result (set via [PreRunValidationCubit.setOverride]). Resets with each
  /// new validation result.
  bool get overridden => switch (this) {
    PreRunValidationCompleted(:final overridden) => overridden,
    _ => false,
  };

  /// Whether an override would let the run start: blocking findings exist,
  /// and an override lifts every one. A surface offers the override only
  /// then, so it never offers one that does nothing.
  bool get canOverride => switch (this) {
    PreRunValidationCompleted(:final report) => report.canOverride,
    _ => false,
  };

  /// Whether starting is gated by validation: blocking findings the operator
  /// has not overridden, or one no override lifts. The single decision the
  /// bloc enforces and every start surface reflects
  /// (§spec:program-execution).
  bool get startBlocked => hasBlockingErrors && !(overridden && canOverride);
}

/// Nothing to report: no program is loaded, or [program] has no findings
/// and nothing to check it against.
final class PreRunValidationIdle extends PreRunValidationState {
  @override
  final GCodeFile? program;

  const PreRunValidationIdle({this.program});

  @override
  List<Object?> get props => [program];
}

/// The selected program is being read, so no verdict stands. Reading a
/// program clears the previous program's verdict and its override.
final class PreRunValidationReading extends PreRunValidationState {
  const PreRunValidationReading();

  @override
  GCodeFile? get program => null;

  @override
  List<Object?> get props => [];
}

/// The selected program could not be read, so no verdict stands. A task
/// that offers no dismiss action says so while it is selected.
final class PreRunValidationUnreadable extends PreRunValidationState {
  /// The program that could not be read.
  final GCodeFile file;

  const PreRunValidationUnreadable(this.file);

  @override
  GCodeFile? get program => null;

  @override
  List<Object?> get props => [file];
}

/// Validation is in progress.
final class PreRunValidationRunning extends PreRunValidationState {
  @override
  final GCodeFile program;

  /// Which stage is currently running.
  final ValidationStage activeStage;

  /// Partial report from completed stages (may be empty).
  final ValidationReport partialReport;

  PreRunValidationRunning({
    required this.program,
    required this.activeStage,
    ValidationReport? partialReport,
  }) : partialReport = partialReport ?? ValidationReport.empty;

  @override
  List<Object?> get props => [program, activeStage, partialReport];
}

/// Validation completed with results.
final class PreRunValidationCompleted extends PreRunValidationState {
  @override
  final GCodeFile program;

  final ValidationReport report;

  @override
  final ToolpathEnvelopeClassification? envelopeClassification;

  /// Operator override of this result's blocking findings (§spec:program-execution).
  @override
  final bool overridden;

  /// The distance mode the envelope check read the program as starting
  /// in. Null when no envelope check ran.
  final DistanceMode? startDistanceMode;

  /// The units the envelope check read the program as starting in. Null
  /// when no envelope check ran.
  final UnitMode? startUnits;

  const PreRunValidationCompleted({
    required this.program,
    required this.report,
    this.envelopeClassification,
    this.overridden = false,
    this.startDistanceMode,
    this.startUnits,
  });

  PreRunValidationCompleted copyWith({bool? overridden}) =>
      PreRunValidationCompleted(
        program: program,
        report: report,
        envelopeClassification: envelopeClassification,
        overridden: overridden ?? this.overridden,
        startDistanceMode: startDistanceMode,
        startUnits: startUnits,
      );

  @override
  List<Object?> get props => [
    program,
    report,
    envelopeClassification,
    overridden,
    startDistanceMode,
    startUnits,
  ];
}
