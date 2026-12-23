import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'gcode_comments.dart';
import 'spindle_mode.dart';
import 'work_coordinate_system.dart';

/// Active motion mode (modal group 1).
enum MotionMode {
  rapid,
  linear,
  arcCW,
  arcCCW;

  /// Parse from a G-code word. Returns null if not a motion code.
  static MotionMode? fromGCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'G0' || 'G00' => rapid,
      'G1' || 'G01' => linear,
      'G2' || 'G02' => arcCW,
      'G3' || 'G03' => arcCCW,
      _ => null,
    };
  }

  /// G-code representation.
  String get gCode => switch (this) {
    rapid => 'G0',
    linear => 'G1',
    arcCW => 'G2',
    arcCCW => 'G3',
  };
}

/// Distance mode (modal group 6).
enum DistanceMode {
  absolute,
  incremental;

  static DistanceMode? fromGCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'G90' => absolute,
      'G91' => incremental,
      _ => null,
    };
  }
}

/// Feed rate mode (modal group 5).
enum FeedRateMode {
  inverseTime,
  unitsPerMinute;

  static FeedRateMode? fromGCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'G93' => inverseTime,
      'G94' => unitsPerMinute,
      _ => null,
    };
  }
}

/// Unit mode (modal group 6).
enum UnitMode {
  inches,
  millimeters;

  static UnitMode? fromGCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'G20' => inches,
      'G21' => millimeters,
      _ => null,
    };
  }
}

/// Plane selection (modal group 2).
enum PlaneSelect {
  xy,
  xz,
  yz;

  static PlaneSelect? fromGCode(String word) {
    final upper = word.toUpperCase();
    return switch (upper) {
      'G17' => xy,
      'G18' => xz,
      'G19' => yz,
      _ => null,
    };
  }
}

/// Fields tracked for provenance (explicitly set vs inherited from default).
enum ModalField {
  motionMode,
  distanceMode,
  feedRateMode,
  units,
  planeSelect,
  feedRate,
  spindleSpeed,
  toolNumber,
  spindleMode,
  coolantMode,
  wcs,
  x,
  y,
  z;

  /// The field's name as a message or a surface shows it.
  String get displayName => switch (this) {
    motionMode => 'Motion mode',
    distanceMode => 'Distance mode',
    feedRateMode => 'Feed rate mode',
    units => 'Unit mode',
    planeSelect => 'Plane selection',
    feedRate => 'Feed rate',
    spindleSpeed => 'Spindle speed',
    toolNumber => 'Tool',
    spindleMode => 'Spindle',
    coolantMode => 'Coolant',
    wcs => 'Work coordinate system',
    x => 'X',
    y => 'Y',
    z => 'Z',
  };
}

/// Immutable snapshot of G-code modal state at a given line.
///
/// Tracks the active value of each modal group as lines are processed
/// sequentially. Defaults match grblHAL power-on state.
@immutable
class GCodeModalState extends Equatable {
  final MotionMode motionMode;
  final DistanceMode distanceMode;
  final FeedRateMode feedRateMode;
  final UnitMode units;
  final PlaneSelect planeSelect;
  final double feedRate;
  final double spindleSpeed;
  final int toolNumber;
  final SpindleMode spindleMode;
  final CoolantMode coolantMode;
  final GCodeWCS wcs;
  final double x;
  final double y;
  final double z;

  /// Bit set of fields that were explicitly set (not inherited from default).
  final Set<ModalField> _explicitlySet;

  const GCodeModalState({
    this.motionMode = MotionMode.rapid,
    this.distanceMode = DistanceMode.absolute,
    this.feedRateMode = FeedRateMode.unitsPerMinute,
    this.units = UnitMode.millimeters,
    this.planeSelect = PlaneSelect.xy,
    this.feedRate = 0.0,
    this.spindleSpeed = 0.0,
    this.toolNumber = 0,
    this.spindleMode = SpindleMode.off,
    this.coolantMode = CoolantMode.off,
    this.wcs = GCodeWCS.g54,
    this.x = 0.0,
    this.y = 0.0,
    this.z = 0.0,
    Set<ModalField> explicitlySet = const {},
  }) : _explicitlySet = explicitlySet;

  /// Whether [field] was explicitly set by a G-code command (not default).
  bool isExplicitlySet(ModalField field) => _explicitlySet.contains(field);

  /// The set of all explicitly set fields.
  Set<ModalField> get explicitlySetFields =>
      Set<ModalField>.unmodifiable(_explicitlySet);

  GCodeModalState copyWith({
    MotionMode? motionMode,
    DistanceMode? distanceMode,
    FeedRateMode? feedRateMode,
    UnitMode? units,
    PlaneSelect? planeSelect,
    double? feedRate,
    double? spindleSpeed,
    int? toolNumber,
    SpindleMode? spindleMode,
    CoolantMode? coolantMode,
    GCodeWCS? wcs,
    double? x,
    double? y,
    double? z,
    Set<ModalField>? setFields,
  }) {
    final merged = {..._explicitlySet, ...?setFields};
    return GCodeModalState(
      motionMode: motionMode ?? this.motionMode,
      distanceMode: distanceMode ?? this.distanceMode,
      feedRateMode: feedRateMode ?? this.feedRateMode,
      units: units ?? this.units,
      planeSelect: planeSelect ?? this.planeSelect,
      feedRate: feedRate ?? this.feedRate,
      spindleSpeed: spindleSpeed ?? this.spindleSpeed,
      toolNumber: toolNumber ?? this.toolNumber,
      spindleMode: spindleMode ?? this.spindleMode,
      coolantMode: coolantMode ?? this.coolantMode,
      wcs: wcs ?? this.wcs,
      x: x ?? this.x,
      y: y ?? this.y,
      z: z ?? this.z,
      explicitlySet: merged,
    );
  }

  @override
  List<Object?> get props => [
    motionMode,
    distanceMode,
    feedRateMode,
    units,
    planeSelect,
    feedRate,
    spindleSpeed,
    toolNumber,
    spindleMode,
    coolantMode,
    wcs,
    x,
    y,
    z,
    _explicitlySet,
  ];
}

/// Sequential tracker that processes G-code lines and maintains
/// cumulative modal state.
class GCodeModalStateTracker {
  GCodeModalState _state = const GCodeModalState();

  /// Current accumulated modal state.
  GCodeModalState get currentState => _state;

  /// Process a single G-code line and update modal state.
  void processLine(String line) {
    final commandPart = GCodeComments.withoutBlockDelete(
      GCodeComments.strip(line),
    );
    if (commandPart.isEmpty) return;

    final words = _tokenize(commandPart);

    MotionMode? motionMode;
    DistanceMode? distanceMode;
    FeedRateMode? feedRateMode;
    UnitMode? unitMode;
    PlaneSelect? planeSelect;
    GCodeWCS? wcs;
    double? feedRate;
    double? spindleSpeed;
    int? toolNumber;
    SpindleMode? spindleMode;
    CoolantMode? coolantMode;
    double? xWord;
    double? yWord;
    double? zWord;
    final setFields = <ModalField>{};

    for (final word in words) {
      final upper = word.toUpperCase();

      if (upper.startsWith('G')) {
        final mm = MotionMode.fromGCode(upper);
        if (mm != null) {
          motionMode = mm;
          setFields.add(ModalField.motionMode);
        }
        final dm = DistanceMode.fromGCode(upper);
        if (dm != null) {
          distanceMode = dm;
          setFields.add(ModalField.distanceMode);
        }
        final frm = FeedRateMode.fromGCode(upper);
        if (frm != null) {
          feedRateMode = frm;
          setFields.add(ModalField.feedRateMode);
        }
        final um = UnitMode.fromGCode(upper);
        if (um != null) {
          unitMode = um;
          setFields.add(ModalField.units);
        }
        final ps = PlaneSelect.fromGCode(upper);
        if (ps != null) {
          planeSelect = ps;
          setFields.add(ModalField.planeSelect);
        }
        final ws = GCodeWCS.fromGCode(upper);
        if (ws != null) {
          wcs = ws;
          setFields.add(ModalField.wcs);
        }
      } else if (upper.startsWith('M')) {
        final sm = SpindleMode.fromMCode(upper);
        if (sm != null) {
          spindleMode = sm;
          setFields.add(ModalField.spindleMode);
        }
        final cm = CoolantMode.fromMCode(upper);
        if (cm != null) {
          coolantMode = cm;
          setFields.add(ModalField.coolantMode);
        }
      } else if (upper.startsWith('F')) {
        final value = double.tryParse(upper.substring(1));
        if (value != null) {
          feedRate = value;
          setFields.add(ModalField.feedRate);
        }
      } else if (upper.startsWith('S')) {
        final value = double.tryParse(upper.substring(1));
        if (value != null) {
          spindleSpeed = value;
          setFields.add(ModalField.spindleSpeed);
        }
      } else if (upper.startsWith('T')) {
        final value = int.tryParse(upper.substring(1));
        if (value != null) {
          toolNumber = value;
          setFields.add(ModalField.toolNumber);
        }
      } else if (upper.startsWith('X')) {
        final value = double.tryParse(upper.substring(1));
        if (value != null) {
          xWord = value;
          setFields.add(ModalField.x);
        }
      } else if (upper.startsWith('Y')) {
        final value = double.tryParse(upper.substring(1));
        if (value != null) {
          yWord = value;
          setFields.add(ModalField.y);
        }
      } else if (upper.startsWith('Z')) {
        final value = double.tryParse(upper.substring(1));
        if (value != null) {
          zWord = value;
          setFields.add(ModalField.z);
        }
      }
    }

    // Compute absolute position from coordinate words
    double? xAbs;
    double? yAbs;
    double? zAbs;
    final isIncremental =
        (distanceMode ?? _state.distanceMode) == DistanceMode.incremental;
    if (xWord != null) {
      xAbs = isIncremental ? _state.x + xWord : xWord;
    }
    if (yWord != null) {
      yAbs = isIncremental ? _state.y + yWord : yWord;
    }
    if (zWord != null) {
      zAbs = isIncremental ? _state.z + zWord : zWord;
    }

    _state = _state.copyWith(
      motionMode: motionMode,
      distanceMode: distanceMode,
      feedRateMode: feedRateMode,
      units: unitMode,
      planeSelect: planeSelect,
      wcs: wcs,
      feedRate: feedRate,
      spindleSpeed: spindleSpeed,
      toolNumber: toolNumber,
      spindleMode: spindleMode,
      coolantMode: coolantMode,
      x: xAbs,
      y: yAbs,
      z: zAbs,
      setFields: setFields,
    );
  }

  /// Reset tracker to default state.
  void reset() {
    _state = const GCodeModalState();
  }

  /// Build a snapshot array — one [GCodeModalState] per line.
  ///
  /// For files over ~1K lines, precomputing avoids repeated O(N)
  /// scans when querying state at arbitrary line indices.
  static List<GCodeModalState> buildSnapshots(List<String> lines) {
    final tracker = GCodeModalStateTracker();
    return List.generate(lines.length, (i) {
      tracker.processLine(lines[i]);
      return tracker.currentState;
    });
  }

  /// Tokenize a G-code command part into words.
  ///
  /// Handles both space-separated (`G1 X10 Y20`) and concatenated
  /// (`G1X10Y20`) formats.
  static List<String> _tokenize(String commandPart) {
    final words = <String>[];
    final regex = RegExp(r'[A-Za-z][+-]?\d*\.?\d*');
    for (final match in regex.allMatches(commandPart)) {
      final word = match.group(0)!;
      if (word.isNotEmpty) words.add(word);
    }
    return words;
  }
}
