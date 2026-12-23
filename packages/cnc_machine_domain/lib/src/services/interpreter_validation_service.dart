import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Result of validating a program through the controller's own RS274
/// interpreter (§spec:controller-interpreter-validation).
///
/// Rove parses G-code with its own backend-neutral parser and cannot see
/// controller semantics — the tool table, tool-length offsets, O-word
/// subroutines, remaps, expressions. A program Rove renders and
/// geometrically validates cleanly can still fault the controller's
/// interpreter (e.g. an `M6 Tn` whose tool is absent from the tool
/// table). The LinuxCNC bridge runs the program through standalone
/// `rs274` against the live tool table and parameters; this is its
/// answer.
@immutable
class InterpreterValidationResult extends Equatable {
  /// True when the interpreter accepted the whole program.
  final bool ok;

  /// The interpreter's error message (e.g. "Tool 5 not in tool table").
  /// Empty when [ok].
  final String errorText;

  /// The source G-code line the interpreter faulted on — the offending
  /// line's text, the interpreter's own error-location citation. Empty
  /// when [ok] or when the interpreter reported no line.
  final String lineText;

  /// 1-based number of the faulting line within the program, or 0 when
  /// [ok] or unknown. The interpreter read frontier leads motion; this
  /// is where interpretation stopped (§spec:linuxcnc-program-execution).
  final int lineNumber;

  const InterpreterValidationResult({
    required this.ok,
    this.errorText = '',
    this.lineText = '',
    this.lineNumber = 0,
  });

  /// A clean result — the interpreter accepted the whole program.
  static const valid = InterpreterValidationResult(ok: true);

  @override
  List<Object?> get props => [ok, errorText, lineText, lineNumber];
}

/// Domain service: validate a resident program through the controller's
/// own interpreter at load (§spec:controller-interpreter-validation).
///
/// Implemented for the LinuxCNC backend over the bridge's `validate`
/// control-plane command; grblHAL has no separate interpreter (its
/// check-mode is [CheckModeValidationService]).
abstract class InterpreterValidationService {
  /// Validate the program at [controllerPath] (relative to the
  /// controller's program directory).
  ///
  /// Returns the interpreter's verdict. Throws [InterpreterValidationException]
  /// when the bridge cannot run validation (transport failure, the bridge
  /// rejected the request) — distinct from a clean "the program faulted"
  /// result, which is a non-`ok` [InterpreterValidationResult].
  ///
  /// [contentSha256] is the checksum of the program the caller holds, as
  /// the fetch reported it. The verdict is on the file at [controllerPath]
  /// when the interpreter reads it, so the call throws when that file's
  /// checksum differs: the verdict would be on another program. The two
  /// are compared without regard to the case of their hex digits. Null
  /// skips the comparison, for a program held with no checksum, and the
  /// caller says so by passing it.
  ///
  /// Throws [InterpreterValidationOutdatedException] when the controller's
  /// validation service is too old to say which request a verdict answers.
  Future<InterpreterValidationResult> validate(
    String controllerPath, {
    required String? contentSha256,
  });
}

/// Validation could not be performed (transport failure, bridge error) —
/// not the same as the program failing validation.
class InterpreterValidationException implements Exception {
  final String message;

  const InterpreterValidationException(this.message);

  @override
  String toString() => 'InterpreterValidationException: $message';
}

/// The controller's validation service predates the request key, so its
/// verdicts name no request and none of them can be taken
/// (§spec:controller-interpreter-validation). No validation on this link
/// can succeed until the service on the controller is updated.
class InterpreterValidationOutdatedException
    extends InterpreterValidationException {
  const InterpreterValidationOutdatedException(super.message);
}
