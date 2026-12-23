import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Value object representing a machine axis
/// Encapsulates axis identification with validation and type safety
@immutable
sealed class Axis extends Equatable {
  const Axis._(this._name, this._type);

  final String _name;
  final AxisType _type;

  /// Primary linear axes
  static const Axis x = XAxis._();
  static const Axis y = YAxis._();
  static const Axis z = ZAxis._();

  /// Rotational axes
  static const Axis a = AAxis._();
  static const Axis b = BAxis._();
  static const Axis c = CAxis._();

  /// All standard axes
  static const List<Axis> all = [x, y, z, a, b, c];

  /// Primary linear axes only
  static const List<Axis> linear = [x, y, z];

  /// Rotational axes only
  static const List<Axis> rotational = [a, b, c];

  /// Create axis from string name with validation
  factory Axis.fromString(String name) {
    final upperName = name.toUpperCase();
    switch (upperName) {
      case 'X':
        return Axis.x;
      case 'Y':
        return Axis.y;
      case 'Z':
        return Axis.z;
      case 'A':
        return Axis.a;
      case 'B':
        return Axis.b;
      case 'C':
        return Axis.c;
      default:
        throw ArgumentError(
          'Invalid axis name: $name. Must be X, Y, Z, A, B, or C',
        );
    }
  }

  /// Get axis name
  String get name => _name;

  /// Get axis type
  AxisType get type => _type;

  /// Check if this is a linear axis
  bool get isLinear => _type == .linear;

  /// Check if this is a rotational axis
  bool get isRotational => _type == .rotational;

  /// Check if this is a primary axis (X, Y, Z)
  bool get isPrimary => linear.contains(this);

  /// Get the index of this axis in the standard ordering (X=0, Y=1, Z=2, A=3, B=4, C=5)
  int get index => all.indexOf(this);

  @override
  List<Object> get props => [_name, _type];

  @override
  String toString() => 'Axis($_name)';
}

/// X-axis (linear)
final class XAxis extends Axis {
  const XAxis._() : super._('X', .linear);
}

/// Y-axis (linear)
final class YAxis extends Axis {
  const YAxis._() : super._('Y', .linear);
}

/// Z-axis (linear)
final class ZAxis extends Axis {
  const ZAxis._() : super._('Z', .linear);
}

/// A-axis (rotational)
final class AAxis extends Axis {
  const AAxis._() : super._('A', .rotational);
}

/// B-axis (rotational)
final class BAxis extends Axis {
  const BAxis._() : super._('B', .rotational);
}

/// C-axis (rotational)
final class CAxis extends Axis {
  const CAxis._() : super._('C', .rotational);
}

/// Types of machine axes
enum AxisType { linear, rotational }
