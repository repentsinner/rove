/// Flutter-free RGBA color for per-vertex toolpath encoding.
///
/// Components are normalized to [0.0, 1.0], in sRGB. The rendering layer
/// converts to the color space its shaders read.
class SceneColor {
  final double r;
  final double g;
  final double b;
  final double a;

  const SceneColor(this.r, this.g, this.b, this.a);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SceneColor &&
          other.r == r &&
          other.g == g &&
          other.b == b &&
          other.a == a;

  @override
  int get hashCode => Object.hash(r, g, b, a);

  @override
  String toString() => 'SceneColor($r, $g, $b, $a)';
}

/// How wide a primitive's lines draw, and when they draw among translucent
/// geometry.
class SceneLineStyle {
  /// Line width on screen, in logical pixels, at any depth.
  final double widthPixels;

  /// Render priority among translucent geometry, 0 (first) to 7 (last), or
  /// null for the renderer's default.
  final int? priority;

  const SceneLineStyle({required this.widthPixels, this.priority});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SceneLineStyle &&
          other.widthPixels == widthPixels &&
          other.priority == priority;

  @override
  int get hashCode => Object.hash(widthPixels, priority);

  @override
  String toString() => 'SceneLineStyle($widthPixels, priority: $priority)';
}

/// Resolves a scene primitive's key to the color and line style it draws
/// in.
///
/// The key is the opaque value a primitive carries (`Primitive.key`), so
/// the contract names no domain vocabulary: the app decides what its keys
/// mean and maps each to a value. The renderer reads every key-based color
/// and line width through it.
abstract interface class SceneStyleResolver {
  /// Returns the color a primitive with [key] draws in, in sRGB.
  SceneColor colorOf(Object? key);

  /// Returns the line style a primitive with [key] draws its lines in.
  SceneLineStyle lineStyleOf(Object? key);
}
