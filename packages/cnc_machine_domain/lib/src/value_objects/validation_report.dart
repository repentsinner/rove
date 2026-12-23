import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Severity of a validation finding.
enum ValidationSeverity {
  /// Blocks execution — must be resolved.
  blocking,

  /// Warns operator — can be overridden.
  warning,

  /// Cosmetic or informational.
  info,
}

/// Which validation stage produced this finding.
enum ValidationStage {
  /// Stage 1: offline envelope check.
  envelope,

  /// Stage 2 (grblHAL): firmware check-mode parser validation.
  parser,

  /// Stage 2 (LinuxCNC): the controller's own RS274 interpreter, run at
  /// load against the live tool table and parameters
  /// (§spec:controller-interpreter-validation). Catches faults Rove's
  /// backend-neutral parser cannot see — a tool absent from the tool
  /// table, an undefined O-word subroutine, a bad expression.
  interpreter,

  /// Stage 1: characters outside comments that no line may carry to a
  /// controller reading real-time commands in-band. Needs only the file.
  characters,
}

/// A single validation finding from either stage.
@immutable
class ValidationError extends Equatable {
  /// Zero-based line index in the G-code program.
  final int lineIndex;

  /// Motion command index into [GCodePath.motionCommands].
  ///
  /// Non-null for envelope errors (maps to a specific toolpath segment).
  /// Null for parser errors (which don't correspond to motion commands).
  final int? motionIndex;

  /// The G-code command text.
  final String commandText;

  /// grblHAL error code (for parser errors) or -1 for envelope errors.
  final int errorCode;

  /// Severity classification.
  final ValidationSeverity severity;

  /// Which stage found this error.
  final ValidationStage stage;

  /// Human-readable description (from $EE metadata enrichment).
  final String? description;

  /// Zero-based column of the finding in its line, in characters, when it
  /// has one.
  final int? column;

  /// Whether an operator override lets a blocking finding start the run.
  /// False when the program cannot run as written, whatever the operator
  /// accepts.
  final bool overridable;

  const ValidationError({
    required this.lineIndex,
    this.column,
    this.motionIndex,
    required this.commandText,
    required this.errorCode,
    required this.severity,
    required this.stage,
    this.description,
    this.overridable = true,
  });

  /// Create a copy with a description attached.
  ValidationError withDescription(String description) => ValidationError(
    lineIndex: lineIndex,
    column: column,
    motionIndex: motionIndex,
    commandText: commandText,
    errorCode: errorCode,
    severity: severity,
    stage: stage,
    description: description,
    overridable: overridable,
  );

  @override
  List<Object?> get props => [
    lineIndex,
    column,
    motionIndex,
    commandText,
    errorCode,
    severity,
    stage,
    description,
    overridable,
  ];

  @override
  String toString() {
    final desc = description != null ? ', desc: $description' : '';
    return 'ValidationError(line: $lineIndex, error: $errorCode, '
        'severity: ${severity.name}, stage: ${stage.name}$desc)';
  }
}

/// Aggregated validation report combining results from all stages.
@immutable
class ValidationReport extends Equatable {
  final List<ValidationError> errors;

  ValidationReport({required List<ValidationError> errors})
    : errors = List.unmodifiable(errors);

  /// Empty report — no errors found.
  static final empty = ValidationReport(errors: const []);

  bool get hasErrors => errors.isNotEmpty;

  /// Whether any blocking error exists.
  bool get hasBlockingErrors => errors.any((e) => e.severity == .blocking);

  /// Whether a blocking error exists that an override cannot lift.
  bool get hasUnoverridableErrors =>
      errors.any((e) => e.severity == .blocking && !e.overridable);

  /// Whether an operator override would let the run start: blocking
  /// errors exist, and an override lifts every one.
  bool get canOverride => hasBlockingErrors && !hasUnoverridableErrors;

  /// All blocking errors.
  List<ValidationError> get blockingErrors =>
      errors.where((e) => e.severity == .blocking).toList();

  /// All warnings.
  List<ValidationError> get warnings =>
      errors.where((e) => e.severity == .warning).toList();

  /// All info findings.
  List<ValidationError> get infoFindings =>
      errors.where((e) => e.severity == .info).toList();

  /// Merge two reports into one.
  ValidationReport merge(ValidationReport other) =>
      ValidationReport(errors: [...errors, ...other.errors]);

  /// Enrich errors with descriptions from $EE metadata.
  ///
  /// [metadata] maps grblHAL error codes to human-readable descriptions.
  ValidationReport enrichWithMetadata(Map<int, String> metadata) {
    final enriched = errors.map((error) {
      final desc = metadata[error.errorCode];
      return desc != null ? error.withDescription(desc) : error;
    }).toList();
    return ValidationReport(errors: enriched);
  }

  @override
  List<Object?> get props => [errors];

  @override
  String toString() =>
      'ValidationReport(${errors.length} error(s), '
      '${blockingErrors.length} blocking)';
}
