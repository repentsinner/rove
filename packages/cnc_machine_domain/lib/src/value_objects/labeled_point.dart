import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// Semantic role of a labeled point in the 3D scene.
///
/// The visualizer maps each category to visual properties (size, color,
/// opacity) via the theme. Domain code never specifies appearance.
enum LabeledPointCategory {
  /// Current machine position (updated at report rate).
  machinePosition,

  /// Work coordinate system origin (G54–G59).
  workOrigin,

  /// User-defined named destination.
  destination,
}

/// A point in machine coordinates with a text label and semantic role.
///
/// Unifies positioned markers across machine position, WCS origins,
/// and named destinations. See SPEC §spec:labeled-points.
@immutable
class LabeledPoint extends Equatable {
  final Point position;
  final String label;
  final LabeledPointCategory category;

  const LabeledPoint({
    required this.position,
    required this.label,
    required this.category,
  });

  @override
  List<Object> get props => [position, label, category];

  @override
  String toString() => 'LabeledPoint($label, $category, $position)';
}
