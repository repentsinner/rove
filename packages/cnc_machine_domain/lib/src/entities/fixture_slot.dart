import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import 'distributor_events.dart' show WorkCoordinateSystem;

/// A single WCS fixture slot (G54–G59.3) with its offset and optional label.
///
/// `systemNumber` maps 0=G54, 1=G55, ..., 5=G59, 6=G59.1, ..., 8=G59.3.
/// `offset` is the XYZ offset read from the controller via `$#`.
/// `label` is a user-defined name persisted in the machine profile.
@immutable
class FixtureSlot extends Equatable {
  final int systemNumber;
  final Point offset;
  final String? label;

  const FixtureSlot({
    required this.systemNumber,
    required this.offset,
    this.label,
  });

  /// G-code name (e.g. "G54", "G59.1").
  String get gCodeName => WorkCoordinateSystem.nameOf(systemNumber);

  /// Display label: user label if set, otherwise G-code name.
  String get displayLabel => label ?? gCodeName;

  /// Whether the offset is non-zero (fixture has been set).
  bool get hasOffset => offset.x != 0.0 || offset.y != 0.0 || offset.z != 0.0;

  FixtureSlot copyWith({Point? offset, String? label}) {
    return FixtureSlot(
      systemNumber: systemNumber,
      offset: offset ?? this.offset,
      label: label ?? this.label,
    );
  }

  @override
  List<Object?> get props => [systemNumber, offset, label];
}
