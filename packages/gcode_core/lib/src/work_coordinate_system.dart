/// Work coordinate system (modal group 12).
///
/// Represents the G54–G59 active WCS at a given G-code line.
/// Named `GCodeWCS` to avoid collision with the domain-level
/// `WorkCoordinateSystem` in `cnc_machine_domain`.
enum GCodeWCS {
  g54,
  g55,
  g56,
  g57,
  g58,
  g59;

  /// Parse from a G-code word. Returns null if not a WCS code.
  static GCodeWCS? fromGCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'G54' => g54,
      'G55' => g55,
      'G56' => g56,
      'G57' => g57,
      'G58' => g58,
      'G59' => g59,
      _ => null,
    };
  }

  /// G-code representation.
  String get gCode => switch (this) {
    g54 => 'G54',
    g55 => 'G55',
    g56 => 'G56',
    g57 => 'G57',
    g58 => 'G58',
    g59 => 'G59',
  };
}
