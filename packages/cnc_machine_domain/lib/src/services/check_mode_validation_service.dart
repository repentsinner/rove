import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Result of a single command validated in check mode.
@immutable
class CheckModeLineResult extends Equatable {
  /// Zero-based index into the command list.
  final int lineIndex;

  /// True if controller responded with `ok`, false for `error:N`.
  final bool ok;

  /// Controller error code, or null when ok.
  final int? errorCode;

  const CheckModeLineResult({
    required this.lineIndex,
    required this.ok,
    this.errorCode,
  });

  @override
  List<Object?> get props => [lineIndex, ok, errorCode];
}

/// Aggregated result of check-mode validation for an entire program.
@immutable
class CheckModeReport extends Equatable {
  /// Per-line results in program order.
  final List<CheckModeLineResult> results;

  CheckModeReport({required List<CheckModeLineResult> results})
    : results = List.unmodifiable(results);

  /// Lines that produced errors.
  List<CheckModeLineResult> get errors => results.where((r) => !r.ok).toList();

  /// Whether any command failed validation.
  bool get hasErrors => results.any((r) => !r.ok);

  @override
  List<Object?> get props => [results];
}

/// A check-mode validation ended without a verdict: it was cancelled, or
/// the controller it validated on no longer holds what it was fed.
class CheckModeValidationAbandoned implements Exception {
  const CheckModeValidationAbandoned(this.reason);

  /// Why the validation ended.
  final String reason;

  @override
  String toString() => 'CheckModeValidationAbandoned: $reason';
}

/// Domain service interface for check-mode validation.
///
/// Sends a G-code program through the controller's check mode to validate
/// parser acceptance without physical machine motion.
abstract class CheckModeValidationService {
  /// Validate [commands] by streaming them through check mode.
  ///
  /// The implementation must:
  /// 1. Enter check mode (toggle check mode, wait for confirmation)
  /// 2. Stream all commands with buffer-aware flow control
  /// 3. Collect per-line ok/error responses
  /// 4. Exit check mode (toggle again, wait for reset)
  ///
  /// Returns a [CheckModeReport] mapping each line to its result. A call
  /// while a validation is in progress ends that one, as [cancel] does, and
  /// starts once it has ended. Throws [CheckModeValidationAbandoned] when
  /// [cancel] or a later call ends it, or the controller restarts before it
  /// finishes.
  Future<CheckModeReport> validate(List<String> commands);

  /// Cancel an in-progress validation, and complete once it has ended.
  ///
  /// If no validation is in progress, this is a no-op. A controller that is
  /// still in check mode leaves it, which triggers a soft reset.
  Future<void> cancel();
}
