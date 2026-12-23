import 'dart:math' as math;

import 'package:meta/meta.dart';

/// The spindle as the controller reports it, which the tool's rotation
/// arcs follow (§spec:tool-activity-glyphs).
@immutable
class SpindleActivity {
  const SpindleActivity({
    required this.running,
    this.clockwise,
    this.speedRatio = 1,
  });

  /// A spindle the controller does not report on, which draws no arcs.
  static const unknown = SpindleActivity(running: false);

  /// Whether the controller reports the spindle on.
  final bool running;

  /// Whether it turns clockwise (M3), or counterclockwise (M4) when false.
  /// Null when the controller does not say.
  final bool? clockwise;

  /// Actual speed over commanded speed, or 1 when the controller reports
  /// no actual speed.
  final double speedRatio;

  @override
  bool operator ==(Object other) =>
      other is SpindleActivity &&
      other.running == running &&
      other.clockwise == clockwise &&
      other.speedRatio == speedRatio;

  @override
  int get hashCode => Object.hash(running, clockwise, speedRatio);
}

/// How strongly the spindle's rotation streaks draw, from frame to frame,
/// and which way they orbit.
///
/// The strength eases toward the reported speed ratio, so a spindle
/// without speed feedback still spins up and down on screen instead of
/// popping (§spec:tool-activity-glyphs).
class SpindleArcMotion {
  /// Time constant the strength eases toward its target with, in seconds.
  static const strengthTimeConstant = 0.3;

  /// Distance from the target at which the strength settles on it.
  static const _settle = 0.01;

  double _strength = 0;
  bool _clockwise = true;

  /// How strongly the streaks draw, from 0 at rest to 1 at commanded speed.
  double get strength => _strength;

  /// The direction the streaks orbit in: the last one the controller
  /// reported, so a spindle spinning down keeps its direction.
  bool get clockwise => _clockwise;

  /// Moves the strength [elapsed] forward while the spindle does
  /// [activity].
  void advance(Duration elapsed, SpindleActivity activity) {
    final seconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    if (activity.clockwise case final clockwise?) _clockwise = clockwise;

    final target = activity.running ? activity.speedRatio.clamp(0.0, 1.0) : 0.0;
    _strength +=
        (target - _strength) * (1 - math.exp(-seconds / strengthTimeConstant));
    if ((target - _strength).abs() < _settle) _strength = target;
  }
}

/// One rotation streak: where it orbits, how long it is, and how far
/// through its life.
class SpindleStreak {
  SpindleStreak._({
    required this.id,
    required this.slot,
    required this.height,
    required this.spread,
    required this.sweep,
    required this.speed,
    required this.life,
    required double angle,
  }) : _angle = angle;

  /// A number no other streak of its field has held.
  final int id;

  /// The slot the streak draws in, below its field's
  /// [SpindleStreakField.slots].
  final int slot;

  /// Its height within the span the streaks orbit in, from 0 at the bottom
  /// to 1 at the top.
  final double height;

  /// How far beyond the clearance it orbits, from 0 at the clearance to 1
  /// at the widest gap a streak takes.
  final double spread;

  /// Its length as a share of the longest streak.
  final double sweep;

  /// Its orbit rate as a multiple of [SpindleStreakField.orbitTurnsPerSecond].
  final double speed;

  /// How long it lives, in seconds.
  final double life;

  double _angle;
  double _age = 0;

  /// Its angle about the tool axis, in radians, counterclockwise seen from
  /// above. A clockwise orbit makes it fall.
  double get angle => _angle;

  /// How far it has faded in, from 0 at birth and death to 1 between.
  double get presence {
    final fadeIn = math.min(SpindleStreakField.fadeInSeconds, life / 2);
    final fadeOut = math.min(SpindleStreakField.fadeOutSeconds, life / 2);
    if (_age < fadeIn) return _age / fadeIn;
    final left = life - _age;
    if (left < fadeOut) return math.max(0, left / fadeOut);
    return 1;
  }

  bool get _ended => _age >= life;
}

/// The rotation streaks that orbit the tool: two to six at a time, each
/// at its own height, length and rate, coming and going at random so the
/// glyph reads as motion rather than a turning part
/// (§spec:tool-activity-glyphs).
///
/// The variation is bounded. Every streak orbits in the spindle's
/// direction, its rate stays within [speedVariation] of a fixed display
/// rate unrelated to spindle speed, and the strength sets how many
/// streaks there are and how long, so speed still reads through.
class SpindleStreakField {
  /// A field of at most [slots] streaks, drawn from [random].
  SpindleStreakField({this.slots = defaultSlots, math.Random? random})
    : assert(slots >= minStreaks, 'a field holds at least minStreaks'),
      _random = random ?? math.Random();

  /// A field of the streaks [spanHeight] mm of assembly asks for: one per
  /// [mmPerStreak], at least [minStreaks] and at most [maxSlots].
  factory SpindleStreakField.forSpan(
    double spanHeight, {
    math.Random? random,
  }) => SpindleStreakField(
    slots: (spanHeight / mmPerStreak).round().clamp(minStreaks, maxSlots),
    random: random,
  );

  /// The most streaks at once: each draws in its own slot.
  final int slots;

  /// The slots of a field made without a span.
  static const defaultSlots = 6;

  /// The height of assembly, in mm, one streak covers at full strength.
  static const mmPerStreak = 4.0;

  /// The most slots any field holds, however tall its assembly.
  static const maxSlots = 24;

  /// The fewest streaks a turning spindle keeps.
  static const minStreaks = 2;

  /// Turns per second a streak of average speed orbits at, whatever the
  /// spindle speed.
  static const orbitTurnsPerSecond = 0.75;

  /// How far a streak's rate strays from the average, as a fraction.
  static const speedVariation = 0.25;

  /// A streak's shortest and longest life, in seconds.
  static const minLifeSeconds = 0.6;
  static const maxLifeSeconds = 1.5;

  /// How long a streak takes to fade in and out, in seconds.
  static const fadeInSeconds = 0.2;
  static const fadeOutSeconds = 0.3;

  /// A streak's shortest length, as a share of the longest, at no strength
  /// and at full strength.
  static const _minSweepAtRest = 0.3;
  static const _minSweepAtSpeed = 0.5;

  /// The shortest and longest wait between two births, as a share of the
  /// average life over the streaks wanted: the field keeps its number
  /// without all of them arriving together.
  static const _minSpawnGap = 0.5;
  static const _maxSpawnGap = 1.5;

  /// How much faster a streak ages while there are more than the strength
  /// asks for, so a spindle spinning down sheds them sooner.
  static const _surplusAging = 3.0;

  final math.Random _random;
  final List<SpindleStreak> _streaks = [];
  double _untilSpawn = 0;
  int _nextId = 0;

  /// The live streaks.
  List<SpindleStreak> get streaks => List.unmodifiable(_streaks);

  /// The number of streaks [strength] asks for.
  int countFor(double strength) => strength <= 0
      ? 0
      : (minStreaks + (slots - minStreaks) * strength.clamp(0.0, 1.0)).round();

  /// Moves every streak [elapsed] forward at [strength], orbiting
  /// [clockwise] or not, and gives birth to and ends streaks to keep the
  /// number the strength asks for.
  void advance(
    Duration elapsed, {
    required double strength,
    required bool clockwise,
  }) {
    final seconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final wanted = countFor(strength);
    final aging = _streaks.length > wanted ? _surplusAging : 1.0;
    final sense = clockwise ? -1.0 : 1.0;
    for (final streak in _streaks) {
      streak
        .._age += seconds * aging
        .._angle +=
            sense * 2 * math.pi * orbitTurnsPerSecond * streak.speed * seconds;
    }
    _streaks.removeWhere((streak) => streak._ended);

    _untilSpawn -= seconds;
    if (_streaks.length < wanted && _untilSpawn <= 0) {
      _spawn(strength);
      _untilSpawn =
          _between(_minSpawnGap, _maxSpawnGap) *
          (minLifeSeconds + maxLifeSeconds) /
          2 /
          wanted;
    }
  }

  void _spawn(double strength) {
    final taken = {for (final streak in _streaks) streak.slot};
    final free = [
      for (var slot = 0; slot < slots; slot++)
        if (!taken.contains(slot)) slot,
    ];
    if (free.isEmpty) return;
    final shortest =
        _minSweepAtRest + (_minSweepAtSpeed - _minSweepAtRest) * strength;
    _streaks.add(
      SpindleStreak._(
        id: _nextId++,
        slot: free[_random.nextInt(free.length)],
        height: _random.nextDouble(),
        spread: _random.nextDouble(),
        sweep: _between(shortest, 1),
        speed: _between(1 - speedVariation, 1 + speedVariation),
        life: _between(minLifeSeconds, maxLifeSeconds),
        angle: _random.nextDouble() * 2 * math.pi,
      ),
    );
  }

  double _between(double low, double high) =>
      low + (high - low) * _random.nextDouble();
}
