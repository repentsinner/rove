import 'dart:math' as math;

import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/scene_composer.dart';
import 'package:rove_application/src/services/spindle_arc_motion.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The line primitives of one streak.
List<LinePrimitive> _streak({
  double radius = 10,
  double sweep = 1,
  double opacity = 1,
  bool clockwise = true,
}) => [
  for (final element in SceneComposer.createSpindleStreak(
    radius: radius,
    sweep: sweep,
    opacity: opacity,
    clockwise: clockwise,
  ))
    (element as PrimitiveElement).primitive as LinePrimitive,
];

double _radius(vm.Vector3 p) => math.sqrt(p.x * p.x + p.y * p.y);

double _length(List<LinePrimitive> lines) =>
    lines.fold(0.0, (sum, line) => sum + (line.end - line.start).length);

const _frame = Duration(milliseconds: 16);

/// Runs [field] in frames for [total] at [strength].
void _run(
  SpindleStreakField field,
  Duration total, {
  required double strength,
  bool clockwise = true,
  void Function(SpindleStreakField field)? eachFrame,
}) {
  for (var t = Duration.zero; t < total; t += _frame) {
    field.advance(_frame, strength: strength, clockwise: clockwise);
    eachFrame?.call(field);
  }
}

void main() {
  group('createSpindleStreak (§spec:tool-activity-glyphs)', () {
    final tool = DefaultTools.definitions.first;
    final holder = DefaultHolders.defaultEntry.holder.visiblePart();

    test('a streak is spindle arc lines', () {
      final streak = _streak();
      expect(streak, isNotEmpty);
      for (final line in streak) {
        expect(line.key, LineCategory.spindleArc);
      }
    });

    test('a streak keeps its radius for any length', () {
      final radii = {
        for (final line in [..._streak(sweep: 0.3), ..._streak()])
          for (final p in [line.start, line.end]) _radius(p).toStringAsFixed(6),
      };
      expect(radii, {10.0.toStringAsFixed(6)});
    });

    test('the span leaves the tip clear and reaches the top of the '
        'holder', () {
      final span = SceneComposer.spindleStreakSpan;
      final holderHeight = holder.segments.fold(
        0.0,
        (sum, s) => sum + s.height,
      );
      expect(span.low, greaterThan(0));
      expect(span.low, lessThan(tool.fluteLength));
      expect(span.high, greaterThan(holderHeight));
    });

    test('the outline follows the tool, the holder, and the spindle nose '
        'above it', () {
      expect(
        SceneComposer.spindleOutlineRadiusAt(tool.fluteLength / 2),
        closeTo(tool.diameter / 2, 1e-3),
      );
      final stickout =
          tool.lengthBelowHolder ?? tool.fluteLength + tool.diameter;
      expect(
        SceneComposer.spindleOutlineRadiusAt(stickout + 0.01),
        closeTo(holder.segments.first.lowerDiameter / 2, 0.1),
      );
      final span = SceneComposer.spindleStreakSpan;
      expect(
        SceneComposer.spindleOutlineRadiusAt(span.high - 0.01),
        lessThanOrEqualTo(holder.noseDiameter! / 2 + 1e-3),
      );
    });

    test('the span reaches the top of every part the assembly draws', () {
      final top = [
        for (final element in SceneComposer.createMachinePositionIndicator(
          SceneConfiguration(
            machinePosition: vm.Vector3.zero(),
            isInitialized: true,
          ),
        ))
          if (element case PrimitiveElement(
            primitive: MeshPrimitive(:final mesh),
          ))
            for (var i = 2; i < mesh.positions.length; i += 3)
              mesh.positions[i],
      ].reduce(math.max);
      expect(SceneComposer.spindleStreakSpan.high, closeTo(top, 1e-3));
    });

    test('a streak rides close to the outline, within a fifth of its '
        'radius', () {
      final span = SceneComposer.spindleStreakSpan;
      final z = span.high - 1;
      expect(
        SceneComposer.spindleStreakRadiusAt(z, spread: 1),
        lessThanOrEqualTo(SceneComposer.spindleOutlineRadiusAt(z) * 1.2 + 1e-9),
      );
    });

    test('a streak draws as translucent as the holder', () {
      for (final line in _streak()) {
        expect(line.opacity, lessThanOrEqualTo(0.5));
      }
    });

    test('a streak orbits outside the outline at its height, closer '
        'around the tool than around the holder', () {
      final span = SceneComposer.spindleStreakSpan;
      for (var i = 0; i <= 20; i++) {
        final z = span.low + (span.high - span.low) * i / 20;
        for (final spread in [0.0, 1.0]) {
          expect(
            SceneComposer.spindleStreakRadiusAt(z, spread: spread),
            greaterThan(SceneComposer.spindleOutlineRadiusAt(z)),
          );
        }
      }
      expect(
        SceneComposer.spindleStreakRadiusAt(span.low),
        lessThan(SceneComposer.spindleStreakRadiusAt(span.high - 0.01)),
      );
    });

    test('a wider spread orbits farther out', () {
      final z = SceneComposer.spindleStreakSpan.high - 1;
      expect(
        SceneComposer.spindleStreakRadiusAt(z, spread: 1),
        greaterThan(SceneComposer.spindleStreakRadiusAt(z)),
      );
    });

    test('a longer sweep draws a longer streak', () {
      expect(_length(_streak()), greaterThan(_length(_streak(sweep: 0.3))));
    });

    test('a streak fades from its head to its tail', () {
      final streak = _streak();
      expect(streak.first.opacity, greaterThan(streak.last.opacity));
    });

    test('the tail trails the rotation, so the direction mirrors it', () {
      final cw = _streak();
      final ccw = _streak(clockwise: false);
      expect(cw.first.end.y, greaterThan(0));
      expect(cw.first.end.y, closeTo(-ccw.first.end.y, 1e-9));
    });
  });

  group('SpindleStreakField (§spec:tool-activity-glyphs)', () {
    test('a taller assembly gets more streaks, one per few mm', () {
      expect(SpindleStreakField.forSpan(40).slots, 10);
      expect(SpindleStreakField.forSpan(100).slots, 24);
      expect(
        SpindleStreakField.forSpan(2).slots,
        SpindleStreakField.minStreaks,
      );
    });

    test('a field at speed fills most of its slots', () {
      final streaks = SpindleStreakField(slots: 12, random: math.Random(7));
      final counts = <int>[];
      _run(streaks, const Duration(seconds: 2), strength: 1);
      _run(
        streaks,
        const Duration(seconds: 5),
        strength: 1,
        eachFrame: (f) => counts.add(f.streaks.length),
      );
      expect(counts.reduce((a, b) => a + b) / counts.length, greaterThan(9));
    });

    SpindleStreakField field() => SpindleStreakField(random: math.Random(7));

    test('a resting spindle has no streaks', () {
      final streaks = field();
      _run(streaks, const Duration(seconds: 2), strength: 0);
      expect(streaks.streaks, isEmpty);
    });

    test('a spindle at speed keeps from two up to its slots, and more than at '
        'spin-up', () {
      final fast = field();
      final slow = field();
      final fastCounts = <int>[];
      final slowCounts = <int>[];
      _run(fast, const Duration(seconds: 2), strength: 1);
      _run(slow, const Duration(seconds: 2), strength: 0.1);
      _run(
        fast,
        const Duration(seconds: 5),
        strength: 1,
        eachFrame: (f) => fastCounts.add(f.streaks.length),
      );
      _run(
        slow,
        const Duration(seconds: 5),
        strength: 0.1,
        eachFrame: (f) => slowCounts.add(f.streaks.length),
      );

      expect(fastCounts.reduce(math.min), greaterThanOrEqualTo(2));
      expect(fastCounts.reduce(math.max), lessThanOrEqualTo(fast.slots));
      expect(
        fastCounts.reduce((a, b) => a + b) / fastCounts.length,
        greaterThan(slowCounts.reduce((a, b) => a + b) / slowCounts.length),
      );
    });

    test('streaks vary in height, length and speed within bounds', () {
      final streaks = field();
      final seen = <SpindleStreak>{};
      _run(
        streaks,
        const Duration(seconds: 5),
        strength: 1,
        eachFrame: (f) => seen.addAll(f.streaks),
      );

      expect(seen.map((s) => s.height).toSet().length, greaterThan(3));
      expect(seen.map((s) => s.sweep).toSet().length, greaterThan(3));
      for (final streak in seen) {
        expect(streak.height, inInclusiveRange(0, 1));
        expect(streak.sweep, inInclusiveRange(0, 1));
        expect(
          streak.speed,
          inInclusiveRange(
            1 - SpindleStreakField.speedVariation,
            1 + SpindleStreakField.speedVariation,
          ),
        );
      }
    });

    test('every streak orbits in the spindle direction', () {
      for (final clockwise in [true, false]) {
        final streaks = field();
        _run(
          streaks,
          const Duration(seconds: 1),
          strength: 1,
          clockwise: clockwise,
        );
        final before = {for (final s in streaks.streaks) s: s.angle};
        _run(streaks, _frame, strength: 1, clockwise: clockwise);
        final moved = streaks.streaks.where(before.containsKey);
        expect(moved, isNotEmpty);
        for (final s in moved) {
          expect(
            s.angle,
            clockwise ? lessThan(before[s]!) : greaterThan(before[s]!),
          );
        }
      }
    });

    test('a streak fades in and out rather than popping', () {
      final streaks = field();
      final presences = <SpindleStreak, List<double>>{};
      _run(
        streaks,
        const Duration(seconds: 5),
        strength: 1,
        eachFrame: (f) {
          for (final s in f.streaks) {
            (presences[s] ??= []).add(s.presence);
          }
        },
      );
      // Streaks born and ended inside the run.
      final whole = presences.values.where(
        (life) => life.first < 0.5 && life.last < 0.5 && life.length > 10,
      );
      expect(whole, isNotEmpty);
      for (final life in whole) {
        expect(life.reduce(math.max), 1);
      }
    });

    test('each streak holds its own slot, within its field slots', () {
      final streaks = field();
      _run(
        streaks,
        const Duration(seconds: 5),
        strength: 1,
        eachFrame: (f) {
          final slots = f.streaks.map((s) => s.slot).toList();
          expect(slots.toSet(), hasLength(slots.length));
          for (final slot in slots) {
            expect(slot, inExclusiveRange(-1, f.slots));
          }
        },
      );
    });

    test('streaks die away after the spindle stops', () {
      final streaks = field();
      _run(streaks, const Duration(seconds: 2), strength: 1);
      _run(streaks, const Duration(seconds: 3), strength: 0);
      expect(streaks.streaks, isEmpty);
    });
  });

  group('SpindleArcMotion (§spec:tool-activity-glyphs)', () {
    const running = SpindleActivity(running: true, clockwise: true);
    const second = Duration(seconds: 1);

    test('starts at rest', () {
      expect(SpindleArcMotion().strength, 0);
    });

    test('rises to full strength while the spindle runs at speed', () {
      final motion = SpindleArcMotion()..advance(second * 3, running);
      expect(motion.strength, 1);
    });

    test('follows the ratio of actual to commanded speed', () {
      final motion = SpindleArcMotion()
        ..advance(
          second * 3,
          const SpindleActivity(
            running: true,
            clockwise: true,
            speedRatio: 0.5,
          ),
        );
      expect(motion.strength, closeTo(0.5, 0.05));
    });

    test('fades to rest after the spindle stops', () {
      final motion = SpindleArcMotion()
        ..advance(second * 3, running)
        ..advance(
          const Duration(milliseconds: 100),
          const SpindleActivity(running: false),
        );
      expect(motion.strength, inExclusiveRange(0, 1));
      motion.advance(second * 3, const SpindleActivity(running: false));
      expect(motion.strength, 0);
    });

    test('keeps the last direction while the spindle spins down', () {
      final motion = SpindleArcMotion()
        ..advance(
          second,
          const SpindleActivity(running: true, clockwise: false),
        )
        ..advance(second, const SpindleActivity(running: false));
      expect(motion.clockwise, isFalse);
    });
  });
}
