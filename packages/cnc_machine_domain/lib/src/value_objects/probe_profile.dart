import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Discriminator for the physical probe device type.
enum ProbeType {
  /// Flat conductive plate for Z touch-off and corner finding.
  touchPlate,

  /// Fixed tool length sensor mounted on the machine bed.
  toolLengthSensor,

  /// Contact stylus probe (edge finder, center finder).
  stylus,
}

/// Physical probe device profile — geometry, defaults, and type.
///
/// Describes a probe device's physical dimensions and default probing
/// parameters. Stored as part of a machine profile. Probe routines
/// reference these values to generate motion sequences.
///
/// All dimensions in mm. Feed rates in mm/min.
@immutable
class ProbeProfile extends Equatable {
  /// Unique identifier for this profile (UUID or slug).
  final String id;

  /// Human-readable name (e.g. "Carbide 3D BitZero v2").
  final String name;

  /// Physical device type.
  final ProbeType type;

  /// Thickness of the touch plate or sensor trigger point height (mm).
  /// Zero for stylus probes.
  final double plateThickness;

  /// X offset from probe reference edge to spindle centerline (mm).
  /// Zero for simple Z-only touch plates.
  final double xOffset;

  /// Y offset from probe reference edge to spindle centerline (mm).
  /// Zero for simple Z-only touch plates.
  final double yOffset;

  /// Default probing feed rate for contact move (mm/min). Must be positive.
  final double defaultFeedRate;

  /// Default seek rate for initial fast approach (mm/min). Must be positive.
  final double defaultSeekRate;

  /// Distance to retract after probe contact before second tap (mm).
  /// Must be positive.
  final double retractDistance;

  ProbeProfile({
    required this.id,
    required this.name,
    required this.type,
    required this.plateThickness,
    required this.xOffset,
    required this.yOffset,
    required this.defaultFeedRate,
    required this.defaultSeekRate,
    required this.retractDistance,
  }) {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'must not be empty');
    }
    if (name.isEmpty) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }
    _requireFiniteNonNegative(plateThickness, 'plateThickness');
    _requireFinitePositive(defaultFeedRate, 'defaultFeedRate');
    _requireFinitePositive(defaultSeekRate, 'defaultSeekRate');
    _requireFinitePositive(retractDistance, 'retractDistance');
    if (!xOffset.isFinite) {
      throw ArgumentError.value(xOffset, 'xOffset', 'must be finite');
    }
    if (!yOffset.isFinite) {
      throw ArgumentError.value(yOffset, 'yOffset', 'must be finite');
    }
  }

  static void _requireFiniteNonNegative(double value, String name) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, name, 'must be finite');
    }
    if (value < 0) {
      throw ArgumentError.value(value, name, 'must be non-negative');
    }
  }

  static void _requireFinitePositive(double value, String name) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, name, 'must be finite');
    }
    if (value <= 0) {
      throw ArgumentError.value(value, name, 'must be positive');
    }
  }

  /// Create a copy with optional field overrides.
  ProbeProfile copyWith({
    String? id,
    String? name,
    ProbeType? type,
    double? plateThickness,
    double? xOffset,
    double? yOffset,
    double? defaultFeedRate,
    double? defaultSeekRate,
    double? retractDistance,
  }) {
    return ProbeProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      plateThickness: plateThickness ?? this.plateThickness,
      xOffset: xOffset ?? this.xOffset,
      yOffset: yOffset ?? this.yOffset,
      defaultFeedRate: defaultFeedRate ?? this.defaultFeedRate,
      defaultSeekRate: defaultSeekRate ?? this.defaultSeekRate,
      retractDistance: retractDistance ?? this.retractDistance,
    );
  }

  /// Serialize to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'type': type.name,
      'plateThickness': plateThickness,
      'xOffset': xOffset,
      'yOffset': yOffset,
      'defaultFeedRate': defaultFeedRate,
      'defaultSeekRate': defaultSeekRate,
      'retractDistance': retractDistance,
    };
  }

  /// Deserialize from a JSON-compatible map.
  factory ProbeProfile.fromJson(Map<String, dynamic> json) {
    return ProbeProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      type: ProbeType.values.byName(json['type'] as String),
      plateThickness: (json['plateThickness'] as num).toDouble(),
      xOffset: (json['xOffset'] as num).toDouble(),
      yOffset: (json['yOffset'] as num).toDouble(),
      defaultFeedRate: (json['defaultFeedRate'] as num).toDouble(),
      defaultSeekRate: (json['defaultSeekRate'] as num).toDouble(),
      retractDistance: (json['retractDistance'] as num).toDouble(),
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    type,
    plateThickness,
    xOffset,
    yOffset,
    defaultFeedRate,
    defaultSeekRate,
    retractDistance,
  ];

  @override
  String toString() =>
      'ProbeProfile($id, ${type.name}, plate: ${plateThickness}mm)';
}
