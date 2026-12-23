/// Jog direction along an axis.
enum JogDirection {
  positive,
  negative;

  /// Multiplier for converting direction to a signed value.
  double get multiplier => this == positive ? 1.0 : -1.0;
}
