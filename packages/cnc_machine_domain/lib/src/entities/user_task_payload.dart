import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import 'machine_configuration.dart';

/// The structured data a user task carries beside its text
/// (§spec:closed-set-value-typing).
///
/// One variant per shape of data, so the panel formats each field under a
/// label of its own and a new shape fails to compile until the panel
/// handles it. A payload lives in memory only: it has no string form.
@immutable
sealed class UserTaskPayload extends Equatable {
  const UserTaskPayload();
}

/// The alarm the controller reported.
final class AlarmPayload extends UserTaskPayload {
  const AlarmPayload({required this.alarmCode});

  /// The alarm number, as the controller reported it.
  final int alarmCode;

  @override
  List<Object?> get props => [alarmCode];
}

/// The e-stop input, for a controller that reports it apart from the
/// e-stop state.
final class EStopPayload extends UserTaskPayload {
  const EStopPayload({required this.inputAsserted});

  /// Whether the switch is pressed.
  final bool inputAsserted;

  @override
  List<Object?> get props => [inputAsserted];
}

/// The cause of a failure that has one.
final class FailureReasonPayload extends UserTaskPayload {
  const FailureReasonPayload({required this.reason});

  final String reason;

  @override
  List<Object?> get props => [reason];
}

/// The file an operation failed on.
final class FileFailurePayload extends UserTaskPayload {
  const FileFailurePayload({required this.filename, this.reason});

  final String filename;

  /// Why it failed, or null when the task text is the whole account.
  final String? reason;

  @override
  List<Object?> get props => [filename, reason];
}

/// The operation that was refused or failed.
final class OperationPayload extends UserTaskPayload {
  const OperationPayload({required this.operation, this.reason});

  final String operation;

  /// Why it failed, or null for an operation refused in the current state.
  final String? reason;

  @override
  List<Object?> get props => [operation, reason];
}

/// Where a controller-paced run halted before the end of its program.
///
/// Lines are 1-based, and each is null when the controller never reported
/// it.
final class ProgramHaltPayload extends UserTaskPayload {
  const ProgramHaltPayload({
    this.sourceLine,
    this.restLine,
    this.controllerMessage,
  });

  /// The interpreter's read frontier: where it faulted. The interpreter
  /// reads ahead of motion, so the machine does not rest here.
  final int? sourceLine;

  /// The executing line at which the machine came to rest.
  final int? restLine;

  /// The controller's own account of the halt.
  final String? controllerMessage;

  /// Whether the controller reported anything to carry.
  bool get isEmpty =>
      sourceLine == null && restLine == null && controllerMessage == null;

  @override
  List<Object?> get props => [sourceLine, restLine, controllerMessage];
}

/// A program line the controller rejected while it streamed.
final class StreamingErrorPayload extends UserTaskPayload {
  const StreamingErrorPayload({
    required this.lineNumber,
    required this.errorCode,
    required this.commandText,
    this.errorDescription,
  });

  /// The rejected line, 1-based as every payload's lines are.
  final int lineNumber;

  /// The error number, as the controller reported it.
  final int errorCode;

  /// The command the controller rejected.
  final String commandText;

  /// The controller's description of [errorCode], when it gave one.
  final String? errorDescription;

  @override
  List<Object?> get props => [
    lineNumber,
    errorCode,
    commandText,
    errorDescription,
  ];
}

/// How many findings a validation stage reported.
final class ValidationCountPayload extends UserTaskPayload {
  const ValidationCountPayload({
    required this.blockingCount,
    this.warningCount,
  });

  /// Findings that refuse the run.
  final int blockingCount;

  /// Findings that do not, or null for a stage whose every finding
  /// refuses it.
  final int? warningCount;

  @override
  List<Object?> get props => [blockingCount, warningCount];
}

/// The tool a program asks for at a tool change.
final class ToolChangePayload extends UserTaskPayload {
  const ToolChangePayload({required this.targetToolNumber});

  final int targetToolNumber;

  @override
  List<Object?> get props => [targetToolNumber];
}

/// A coordinate offset in effect, in millimetres.
final class CoordinateOffsetPayload extends UserTaskPayload {
  const CoordinateOffsetPayload({
    required this.x,
    required this.y,
    required this.z,
  });

  final double x;
  final double y;
  final double z;

  @override
  List<Object?> get props => [x, y, z];
}

/// A tool length offset in effect, in millimetres.
final class ToolLengthOffsetPayload extends UserTaskPayload {
  const ToolLengthOffsetPayload({required this.offset});

  final double offset;

  @override
  List<Object?> get props => [offset];
}

/// The tool change mode the controller is set to.
final class ToolChangeModePayload extends UserTaskPayload {
  const ToolChangeModePayload({required this.mode});

  final ToolChangeMode mode;

  @override
  List<Object?> get props => [mode];
}

/// The status report mask a controller holds against the one it needs.
final class StatusReportMaskPayload extends UserTaskPayload {
  const StatusReportMaskPayload({
    this.reportedMask,
    required this.requiredMask,
  });

  /// The mask the controller reported, or null when it did not answer.
  final int? reportedMask;

  final int requiredMask;

  @override
  List<Object?> get props => [reportedMask, requiredMask];
}

/// How long an initialization step waited before it gave up.
final class InitializationTimeoutPayload extends UserTaskPayload {
  const InitializationTimeoutPayload({
    required this.timeoutSeconds,
    this.configMessagesReceived,
  });

  final int timeoutSeconds;

  /// How many configuration messages arrived in that time, for a step
  /// that counts them.
  final int? configMessagesReceived;

  @override
  List<Object?> get props => [timeoutSeconds, configMessagesReceived];
}

/// The port a link is open on against the port the controller is set to.
final class PortAdvisoryPayload extends UserTaskPayload {
  const PortAdvisoryPayload({
    required this.connectedPort,
    required this.configuredPort,
  });

  final int connectedPort;
  final int configuredPort;

  @override
  List<Object?> get props => [connectedPort, configuredPort];
}

/// The modal state a finding concerns.
final class ModalFieldsPayload extends UserTaskPayload {
  ModalFieldsPayload({required List<ModalField> fields})
    : fields = List.unmodifiable(fields);

  final List<ModalField> fields;

  @override
  List<Object?> get props => [fields];
}

/// The program lines a finding concerns, 1-based.
final class ProgramLinesPayload extends UserTaskPayload {
  ProgramLinesPayload({required List<int> lineNumbers})
    : lineNumbers = List.unmodifiable(lineNumbers);

  final List<int> lineNumbers;

  @override
  List<Object?> get props => [lineNumbers];
}
