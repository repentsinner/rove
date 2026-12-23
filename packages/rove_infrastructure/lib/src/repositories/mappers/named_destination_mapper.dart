import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';

/// Maps [NamedDestination] (user-created) domain objects to/from JSON.
class NamedDestinationMapper {
  static Map<String, dynamic> toJson(NamedDestination destination) {
    return {
      'id': destination.id,
      'label': destination.label,
      'coordinates': {
        'x': destination.coordinates.x,
        'y': destination.coordinates.y,
        'z': destination.coordinates.z,
      },
      'enabled': destination.enabled,
    };
  }

  static NamedDestination fromJson(Map<String, dynamic> json) {
    final coords = json['coordinates'] as Map<String, dynamic>;

    return NamedDestination(
      id: json['id'] as String,
      label: (json['label'] ?? json['name']) as String,
      coordinates: Point.xyz(
        (coords['x'] as num).toDouble(),
        (coords['y'] as num).toDouble(),
        (coords['z'] as num).toDouble(),
      ),
      // Default to enabled for profiles created before this field existed.
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// Maps [WellKnownDestination] domain objects to/from JSON.
class WellKnownDestinationMapper {
  static Map<String, dynamic> toJson(WellKnownDestination destination) {
    return {
      'kind': destination.kind.name,
      'label': destination.label,
      if (destination.coordinates != null)
        'coordinates': {
          'x': destination.coordinates!.x,
          'y': destination.coordinates!.y,
          'z': destination.coordinates!.z,
        },
      'enabled': destination.enabled,
    };
  }

  static WellKnownDestination fromJson(Map<String, dynamic> json) {
    final kind = WellKnownDestinationKind.values.byName(json['kind'] as String);
    final coordsJson = json['coordinates'] as Map<String, dynamic>?;
    final coordinates = coordsJson != null
        ? Point.xyz(
            (coordsJson['x'] as num).toDouble(),
            (coordsJson['y'] as num).toDouble(),
            (coordsJson['z'] as num).toDouble(),
          )
        : null;

    return WellKnownDestination(
      kind: kind,
      label: json['label'] as String,
      coordinates: coordinates,
      enabled: json['enabled'] as bool? ?? false,
    );
  }
}
