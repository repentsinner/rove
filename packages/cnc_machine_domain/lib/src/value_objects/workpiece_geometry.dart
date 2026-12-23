import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Workpiece setup parameters for pre-run validation and visualization.
///
/// All Z values in Work Coordinate System (WCS). Operator-supplied during
/// work zero setup.
@immutable
class WorkpieceGeometry extends Equatable {
  /// Z coordinate of the material top surface (work zero reference).
  final double materialTopZ;

  /// Material thickness in mm (positive).
  final double materialThickness;

  /// Computed Z coordinate of the spoilboard surface.
  double get spoilboardSurfaceZ => materialTopZ - materialThickness;

  /// Creates a [WorkpieceGeometry] with validated parameters.
  ///
  /// Throws [ArgumentError] if:
  /// - [materialThickness] is not positive (> 0)
  /// - Either value is NaN or infinite
  WorkpieceGeometry({
    required this.materialTopZ,
    required this.materialThickness,
  }) {
    if (!materialTopZ.isFinite) {
      throw ArgumentError.value(materialTopZ, 'materialTopZ', 'must be finite');
    }
    if (!materialThickness.isFinite) {
      throw ArgumentError.value(
        materialThickness,
        'materialThickness',
        'must be finite',
      );
    }
    if (materialThickness <= 0) {
      throw ArgumentError.value(
        materialThickness,
        'materialThickness',
        'must be positive',
      );
    }
  }

  /// Returns a copy with optional field overrides. Validates new values.
  WorkpieceGeometry copyWith({
    double? materialTopZ,
    double? materialThickness,
  }) {
    return WorkpieceGeometry(
      materialTopZ: materialTopZ ?? this.materialTopZ,
      materialThickness: materialThickness ?? this.materialThickness,
    );
  }

  @override
  List<Object?> get props => [materialTopZ, materialThickness];

  @override
  String toString() =>
      'WorkpieceGeometry(topZ: $materialTopZ, thickness: $materialThickness, '
      'spoilboardZ: $spoilboardSurfaceZ)';
}
