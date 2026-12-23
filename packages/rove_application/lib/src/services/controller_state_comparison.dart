import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// Result of comparing an implicit assumption against controller state.
///
/// Ordered by severity: [conflict] > [unverified] > [confirmed].
enum ComparisonSeverity {
  /// Controller state conflicts with the program's assumption.
  conflict,

  /// Field not present in `$G` response — cannot verify.
  unverified,

  /// Controller state matches the program's assumption.
  confirmed,
}

/// A single comparison result pairing a warning with controller state.
@immutable
class ControllerStateComparison extends Equatable {
  /// The original implicit state warning.
  final ImplicitStateWarning warning;

  /// Comparison outcome.
  final ComparisonSeverity severity;

  /// The controller's active value for this field (null if unverified).
  final String? controllerValue;

  const ControllerStateComparison({
    required this.warning,
    required this.severity,
    this.controllerValue,
  });

  @override
  List<Object?> get props => [warning, severity, controllerValue];
}

/// Compare implicit state warnings against the controller's `$G` parser state.
///
/// For each warning, look up the corresponding code in [activeCodes].
/// - If the controller's value matches the assumed default: [ComparisonSeverity.confirmed].
/// - If the controller's value differs: [ComparisonSeverity.conflict].
/// - If the field is not present in `$G`: [ComparisonSeverity.unverified].
List<ControllerStateComparison> compareControllerState({
  required List<ImplicitStateWarning> warnings,
  required ActiveCodes activeCodes,
}) {
  return warnings.map((warning) {
    final result = _compareField(warning.field, activeCodes);
    return ControllerStateComparison(
      warning: warning,
      severity: result.severity,
      controllerValue: result.controllerValue,
    );
  }).toList();
}

/// Per-field comparison logic.
({ComparisonSeverity severity, String? controllerValue}) _compareField(
  ModalField field,
  ActiveCodes activeCodes,
) {
  final allCodes = activeCodes.allCodes;

  return switch (field) {
    ModalField.distanceMode => _matchGCode(
      allCodes,
      defaultCode: 'G90',
      candidates: {'G90', 'G91'},
    ),
    ModalField.units => _matchGCode(
      allCodes,
      defaultCode: 'G21',
      candidates: {'G20', 'G21'},
    ),
    ModalField.planeSelect => _matchGCode(
      allCodes,
      defaultCode: 'G17',
      candidates: {'G17', 'G18', 'G19'},
    ),
    ModalField.feedRateMode => _matchGCode(
      allCodes,
      defaultCode: 'G94',
      candidates: {'G93', 'G94'},
    ),
    ModalField.wcs => _matchGCode(
      allCodes,
      defaultCode: 'G54',
      candidates: {'G54', 'G55', 'G56', 'G57', 'G58', 'G59'},
    ),
    ModalField.spindleMode => _matchGCode(
      allCodes,
      defaultCode: 'M5',
      candidates: {'M3', 'M4', 'M5'},
    ),
    ModalField.toolNumber => _matchToolNumber(allCodes),
    ModalField.feedRate => _matchNumericWord(
      allCodes,
      letter: 'F',
      defaultValue: 0,
    ),
    ModalField.spindleSpeed => _matchNumericWord(
      allCodes,
      letter: 'S',
      defaultValue: 0,
    ),
    // Position coordinates are not compared against controller state.
    _ => (severity: ComparisonSeverity.unverified, controllerValue: null),
  };
}

/// Find a matching code from candidates in the active codes list.
({ComparisonSeverity severity, String? controllerValue}) _matchGCode(
  List<String> allCodes, {
  required String defaultCode,
  required Set<String> candidates,
}) {
  for (final code in allCodes) {
    final upper = code.toUpperCase();
    if (candidates.contains(upper)) {
      if (upper == defaultCode) {
        return (severity: ComparisonSeverity.confirmed, controllerValue: upper);
      }
      return (severity: ComparisonSeverity.conflict, controllerValue: upper);
    }
  }
  return (severity: ComparisonSeverity.unverified, controllerValue: null);
}

/// Match tool number (T word) in active codes. Default assumption is T0.
({ComparisonSeverity severity, String? controllerValue}) _matchToolNumber(
  List<String> allCodes,
) {
  for (final code in allCodes) {
    final upper = code.toUpperCase();
    if (upper.startsWith('T')) {
      final num = int.tryParse(upper.substring(1));
      if (num != null) {
        if (num == 0) {
          return (
            severity: ComparisonSeverity.confirmed,
            controllerValue: upper,
          );
        }
        return (severity: ComparisonSeverity.conflict, controllerValue: upper);
      }
    }
  }
  return (severity: ComparisonSeverity.unverified, controllerValue: null);
}

/// Match a numeric word (F or S) in active codes against a default value.
///
/// `$G` reports `F0` and `S0` when no feed rate or spindle speed is set.
/// The analyzer's default assumption for these is also 0, so F0/S0 confirms.
({ComparisonSeverity severity, String? controllerValue}) _matchNumericWord(
  List<String> allCodes, {
  required String letter,
  required num defaultValue,
}) {
  for (final code in allCodes) {
    final upper = code.toUpperCase();
    if (upper.startsWith(letter)) {
      final value = num.tryParse(upper.substring(letter.length));
      if (value != null) {
        if (value == defaultValue) {
          return (
            severity: ComparisonSeverity.confirmed,
            controllerValue: upper,
          );
        }
        return (severity: ComparisonSeverity.conflict, controllerValue: upper);
      }
    }
  }
  return (severity: ComparisonSeverity.unverified, controllerValue: null);
}
