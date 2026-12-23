/// A 2D point on the tool's cross-section profile.
///
/// The profile is defined in (radius, height) space where height runs
/// along the Z axis (tool axis) and radius is perpendicular distance
/// from that axis.
class ProfilePoint {
  /// Perpendicular distance from the tool axis, in mm.
  final double radius;

  /// Height along the tool axis (Z), in mm. Tip is at Z=0.
  final double height;

  /// Outward-facing 2D normal direction (normalRadius, normalHeight).
  /// Must be a unit vector.
  final double normalRadius;
  final double normalHeight;

  const ProfilePoint({
    required this.radius,
    required this.height,
    required this.normalRadius,
    required this.normalHeight,
  });

  @override
  String toString() =>
      'ProfilePoint(r=$radius, h=$height, nr=$normalRadius, nh=$normalHeight)';
}
