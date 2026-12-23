import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'gcode_comments.dart';
import 'gcode_modal_state.dart';

/// Risk level for an implicit state assumption.
///
/// Ordered by severity: [critical] > [moderate] > [low].
enum ImplicitStateRisk {
  /// May cause crashes or catastrophic damage (G90/G91, G20/G21, tool).
  critical,

  /// May cause incorrect behavior (plane, feed rate mode, WCS).
  moderate,

  /// Unlikely to cause damage but worth noting (spindle, feed rate).
  low,
}

/// A warning about a modal field that the program assumes without
/// explicitly setting before the first motion command.
@immutable
class ImplicitStateWarning extends Equatable {
  /// The modal field that is implicitly assumed.
  final ModalField field;

  /// Risk classification for this assumption.
  final ImplicitStateRisk risk;

  /// Zero-based line index of the first motion command.
  final int firstMotionLineIndex;

  /// Human-readable description of the assumption.
  final String message;

  const ImplicitStateWarning({
    required this.field,
    required this.risk,
    required this.firstMotionLineIndex,
    required this.message,
  });

  @override
  List<Object?> get props => [field, risk, firstMotionLineIndex, message];
}

/// Risk classification for each modal field.
const _fieldRisk = <ModalField, ImplicitStateRisk>{
  ModalField.distanceMode: ImplicitStateRisk.critical,
  ModalField.units: ImplicitStateRisk.critical,
  ModalField.toolNumber: ImplicitStateRisk.critical,
  ModalField.planeSelect: ImplicitStateRisk.moderate,
  ModalField.feedRateMode: ImplicitStateRisk.moderate,
  ModalField.wcs: ImplicitStateRisk.moderate,
  ModalField.spindleMode: ImplicitStateRisk.low,
  ModalField.feedRate: ImplicitStateRisk.low,
};

/// Default value descriptions for warning messages.
const _fieldDefaults = <ModalField, String>{
  ModalField.distanceMode: 'G90 (absolute)',
  ModalField.units: 'G21 (millimeters)',
  ModalField.toolNumber: 'no tool loaded',
  ModalField.planeSelect: 'G17 (XY plane)',
  ModalField.feedRateMode: 'G94 (units per minute)',
  ModalField.wcs: 'G54 (WCS 1)',
  ModalField.spindleMode: 'M5 (spindle off)',
  ModalField.feedRate: 'F0 (undefined)',
};

/// Walk a G-code program from start to first motion command (G0/G1/G2/G3).
/// Report modal fields still at default as implicit assumptions.
///
/// Returns an empty list if no motion command exists in the program.
List<ImplicitStateWarning> analyzeImplicitState(List<String> lines) {
  final tracker = GCodeModalStateTracker();

  // Find first motion command
  int? firstMotionLine;
  for (var i = 0; i < lines.length; i++) {
    final before = tracker.currentState;
    tracker.processLine(lines[i]);
    final after = tracker.currentState;

    // Detect motion command by checking if motionMode was set on this line
    if (after.isExplicitlySet(ModalField.motionMode) &&
        !before.isExplicitlySet(ModalField.motionMode)) {
      firstMotionLine = i;
      break;
    }
    // Also detect if motionMode was re-set (already explicit but changed)
    if (after.motionMode != before.motionMode &&
        after.isExplicitlySet(ModalField.motionMode)) {
      firstMotionLine = i;
      break;
    }
    // Check for coordinate words with an active motion mode — these
    // are also motion commands (e.g. "X10 Y20" with modal G0 active).
    if (_hasCoordinateWord(lines[i]) &&
        after.isExplicitlySet(ModalField.motionMode)) {
      firstMotionLine = i;
      break;
    }
  }

  if (firstMotionLine == null) return const [];

  // Get the state at the line just before the first motion command.
  // We want to know what was set *before* the motion line itself,
  // plus anything set on the same line as the motion command (preamble
  // words on the same line count as explicit).
  final stateAtMotion = tracker.currentState;
  final displayLine = firstMotionLine + 1; // 1-based for messages

  final warnings = <ImplicitStateWarning>[];

  for (final entry in _fieldRisk.entries) {
    final field = entry.key;
    final risk = entry.value;

    if (!stateAtMotion.isExplicitlySet(field)) {
      final fieldName = field.displayName;
      final defaultDesc = _fieldDefaults[field]!;

      warnings.add(
        ImplicitStateWarning(
          field: field,
          risk: risk,
          firstMotionLineIndex: firstMotionLine,
          message:
              '$fieldName not explicitly set before first motion '
              'at line $displayLine. Program assumes $defaultDesc.',
        ),
      );
    }
  }

  return warnings;
}

/// Check if a line contains coordinate words (X, Y, Z) that imply motion.
bool _hasCoordinateWord(String line) {
  final commandPart = GCodeComments.strip(line);
  if (commandPart.isEmpty) return false;

  final regex = RegExp(r'[XYZ][+-]?\d*\.?\d+', caseSensitive: false);
  return regex.hasMatch(commandPart);
}
