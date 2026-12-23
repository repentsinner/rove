/// Flutter-free ARGB color representation for the domain layer.
///
/// Stores color as a 32-bit ARGB integer, identical to Flutter's Color
/// internal representation. Infrastructure rendering code converts to
/// Flutter Color at the rendering boundary.
class SurfaceColor {
  /// 32-bit ARGB color value (0xAARRGGBB).
  final int value;

  const SurfaceColor(this.value);

  /// Construct from individual ARGB channel values (0-255).
  const SurfaceColor.fromARGB(int a, int r, int g, int b)
    : value =
          ((a & 0xFF) << 24) |
          ((r & 0xFF) << 16) |
          ((g & 0xFF) << 8) |
          ((b & 0xFF) << 0);

  /// Construct from individual ARGB channel values (0.0-1.0).
  SurfaceColor.fromDouble(double a, double r, double g, double b)
    : value =
          (((a * 255).round() & 0xFF) << 24) |
          (((r * 255).round() & 0xFF) << 16) |
          (((g * 255).round() & 0xFF) << 8) |
          (((b * 255).round() & 0xFF) << 0);

  /// Alpha channel (0-255).
  int get a => (value >> 24) & 0xFF;

  /// Red channel (0-255).
  int get r => (value >> 16) & 0xFF;

  /// Green channel (0-255).
  int get g => (value >> 8) & 0xFF;

  /// Blue channel (0-255).
  int get b => (value >> 0) & 0xFF;

  /// Return the 32-bit ARGB integer representation.
  ///
  /// Mirrors Flutter's `Color.toARGB32()` for seamless boundary conversion.
  int toARGB32() => value;

  /// Alpha as normalized double (0.0-1.0).
  double get alphaDouble => a / 255.0;

  /// Red as normalized double (0.0-1.0).
  double get redDouble => r / 255.0;

  /// Green as normalized double (0.0-1.0).
  double get greenDouble => g / 255.0;

  /// Blue as normalized double (0.0-1.0).
  double get blueDouble => b / 255.0;

  /// Return a copy with modified alpha (0.0-1.0).
  SurfaceColor withAlpha(double alpha) =>
      SurfaceColor.fromARGB((alpha * 255).round(), r, g, b);

  /// Compute relative luminance per W3C formula.
  ///
  /// Uses the sRGB luminance coefficients (0.2126 R + 0.7152 G + 0.0722 B)
  /// with a simplified linearization (gamma 2.0 approximation).
  double computeLuminance() {
    final rLinear = redDouble * redDouble;
    final gLinear = greenDouble * greenDouble;
    final bLinear = blueDouble * blueDouble;
    return 0.2126 * rLinear + 0.7152 * gLinear + 0.0722 * bLinear;
  }

  // Common colors matching Flutter's Colors constants.
  static const SurfaceColor transparent = SurfaceColor(0x00000000);
  static const SurfaceColor black = SurfaceColor(0xFF000000);
  static const SurfaceColor white = SurfaceColor(0xFFFFFFFF);
  static const SurfaceColor red = SurfaceColor(0xFFF44336);
  static const SurfaceColor green = SurfaceColor(0xFF4CAF50);
  static const SurfaceColor blue = SurfaceColor(0xFF2196F3);
  static const SurfaceColor yellow = SurfaceColor(0xFFFFEB3B);
  static const SurfaceColor orange = SurfaceColor(0xFFFF9800);
  static const SurfaceColor grey = SurfaceColor(0xFF9E9E9E);
  static const SurfaceColor deepOrange = SurfaceColor(0xFFFF5722);
  static const SurfaceColor white70 = SurfaceColor(0xB3FFFFFF);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SurfaceColor && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() =>
      'SurfaceColor(0x${value.toRadixString(16).padLeft(8, '0')})';
}
