/// Modal spindle direction for toolpath visualization.
///
/// Represents the M3/M4/M5 modal state at a given G-code segment.
/// Distinct from the real-time SpindleState in grblhal_protocol:
/// this type captures the *programmed* intent from parsed G-code,
/// not the live machine state.
enum SpindleMode {
  /// Spindle off (M5).
  off,

  /// Spindle clockwise (M3).
  clockwise,

  /// Spindle counter-clockwise (M4).
  counterClockwise;

  /// Parse from an M-code word. Returns null if not a spindle code.
  static SpindleMode? fromMCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'M3' || 'M03' => clockwise,
      'M4' || 'M04' => counterClockwise,
      'M5' || 'M05' => off,
      _ => null,
    };
  }

  /// G-code representation.
  String get mCode => switch (this) {
    clockwise => 'M3',
    counterClockwise => 'M4',
    off => 'M5',
  };
}

/// Modal coolant state (modal group 9).
///
/// Represents the M7/M8/M9 modal state at a given G-code line.
enum CoolantMode {
  /// Coolant off (M9).
  off,

  /// Mist coolant (M7).
  mist,

  /// Flood coolant (M8).
  flood;

  /// Parse from an M-code word. Returns null if not a coolant code.
  static CoolantMode? fromMCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'M7' || 'M07' => mist,
      'M8' || 'M08' => flood,
      'M9' || 'M09' => off,
      _ => null,
    };
  }

  /// G-code representation.
  String get mCode => switch (this) {
    mist => 'M7',
    flood => 'M8',
    off => 'M9',
  };
}
