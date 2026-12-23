import 'dart:math' as math;

/// The lens the camera films through.
class Lens {
  const Lens({required this.verticalFieldOfView});

  /// A lens with a 45° vertical field of view.
  static const standard = Lens(verticalFieldOfView: math.pi / 4);

  /// The vertical field of view, in radians.
  final double verticalFieldOfView;
}
