/// The side of the machine the operator works from, as the horizontal
/// machine axis that points from the work area toward them.
///
/// Z is up. The operator's right follows from the side by the right-hand
/// rule: Z × front, so an operator on the −Y side has +X on their right.
enum MachineFront {
  /// The operator stands on the +X side.
  positiveX,

  /// The operator stands on the −X side.
  negativeX,

  /// The operator stands on the +Y side: Y points toward the operator and
  /// X runs to their left.
  positiveY,

  /// The operator stands on the −Y side, the default: Y points away from
  /// the operator and X runs to their right.
  negativeY;

  /// The side a profile takes when none is set. CNC machine coordinates
  /// run X to the operator's right and Y away from them, which puts the
  /// operator on the −Y side.
  static const standard = negativeY;
}
