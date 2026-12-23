import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Settings for clearance-route construction.
///
/// [traversalZ] is the absolute Z coordinate of the XY traverse plane
/// (top surface of the machine envelope). Lateral moves happen here.
///
/// [clearanceFloor] is the absolute Z below which kinematic blend curves
/// must not descend. Equals `traversalZ - clearanceHeightOffset`.
///
/// [defaultFeedRate] is the feed rate in mm/min used for route segments
/// that do not supply their own rate.
@immutable
class RouteSettings extends Equatable {
  final double traversalZ;
  final double clearanceFloor;
  final double defaultFeedRate;

  const RouteSettings({
    this.traversalZ = 0.0,
    this.clearanceFloor = -5.0,
    this.defaultFeedRate = 1000.0, // Default 1000 mm/min
  });

  RouteSettings copyWith({
    double? traversalZ,
    double? clearanceFloor,
    double? defaultFeedRate,
  }) {
    return RouteSettings(
      traversalZ: traversalZ ?? this.traversalZ,
      clearanceFloor: clearanceFloor ?? this.clearanceFloor,
      defaultFeedRate: defaultFeedRate ?? this.defaultFeedRate,
    );
  }

  @override
  List<Object> get props => [traversalZ, clearanceFloor, defaultFeedRate];
}
