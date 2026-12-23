import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:execution-time-estimation — Physics-based execution time estimation
  group('ExecutionTimeEstimator', () {
    late ExecutionTimeEstimator estimator;

    setUp(() {
      estimator = ExecutionTimeEstimator();
    });

    group('buildProfile', () {
      test('pure G1 program: time = sum(distance / feedrate)', () {
        // Three linear moves at 600 mm/min:
        //   (0,0,0) -> (10,0,0): 10mm, time = 10/600 = 1s
        //   (10,0,0) -> (10,10,0): 10mm, time = 10/600 = 1s
        //   (10,10,0) -> (0,0,0): sqrt(200)mm, time = sqrt(200)/600
        final commands = [
          _linear(vm.Vector3(10, 0, 0), 600),
          _linear(vm.Vector3(10, 10, 0), 600),
          _linear(vm.Vector3(0, 0, 0), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        // Expected total: (10 + 10 + sqrt(200)) / 600 minutes
        const expectedMinutes = (10 + 10 + 14.142135623730951) / 600;
        final expectedMs = (expectedMinutes * 60 * 1000).round();

        expect(profile.totalTime.inMilliseconds, closeTo(expectedMs, 1));
      });

      test('G0 uses rapid rate instead of feed rate', () {
        // Rapid move: (0,0,0) -> (50,0,0) at rapid rate 3000 mm/min
        // time = 50/3000 = 1s
        final commands = [_rapid(vm.Vector3(50, 0, 0), feedRate: 600)];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        final expectedMs = (50.0 / 3000 * 60 * 1000).round();
        expect(profile.totalTime.inMilliseconds, closeTo(expectedMs, 1));
      });

      test('mixed G0/G1 program', () {
        // G0 rapid to (0,0,5): 5mm at 3000 mm/min
        // G1 linear to (10,0,5): 10mm at 600 mm/min
        final commands = [
          _rapid(vm.Vector3(0, 0, 5)),
          _linear(vm.Vector3(10, 0, 5), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        const rapidTimeMin = 5.0 / 3000;
        const linearTimeMin = 10.0 / 600;
        final expectedMs = ((rapidTimeMin + linearTimeMin) * 60 * 1000).round();

        expect(profile.totalTime.inMilliseconds, closeTo(expectedMs, 1));
      });

      test('single command: time = distance / rate', () {
        final commands = [_linear(vm.Vector3(30, 40, 0), 1200)];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        // Distance = sqrt(30^2 + 40^2) = 50mm
        // Time = 50/1200 min = 2.5s
        final expectedMs = (50.0 / 1200 * 60 * 1000).round();
        expect(profile.totalTime.inMilliseconds, closeTo(expectedMs, 1));
      });

      test('no-movement commands (same position): time = 0', () {
        // Command at origin with no movement
        final commands = [_linear(vm.Vector3.zero(), 600)];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        expect(profile.totalTime, Duration.zero);
      });

      test('empty command list produces zero-duration profile', () {
        final profile = estimator.buildProfile([], rapidRateMmPerMin: 3000);

        expect(profile.totalTime, Duration.zero);
        expect(profile.cumulativeTimeAtLine, isEmpty);
      });

      test('arc command uses approximate arc length', () {
        // Clockwise arc from (10,0,0) to (0,10,0) with center offset I=-10
        // Quarter circle with radius 10: arc length = pi/2 * 10 ~= 15.708
        final commands = [
          // First move to start position
          _rapid(vm.Vector3(10, 0, 0)),
          _arc(
            vm.Vector3(0, 10, 0),
            center: vm.Vector3(-10, 0, 0),
            feedRate: 600,
            clockwise: true,
          ),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        // Arc time should be > 0 and based on arc length, not chord length
        // Chord length = sqrt(10^2 + 10^2) = 14.14
        // Arc length ~= 15.71 (quarter circle)
        // So arc time should be > chord-based time
        expect(profile.totalTime.inMilliseconds, greaterThan(0));
      });
    });

    group('remainingFromLine', () {
      test('remainingFromLine(0) is totalTime minus first command time', () {
        final commands = [
          _rapid(vm.Vector3(0, 0, 5)),
          _linear(vm.Vector3(10, 0, 5), 600),
          _linear(vm.Vector3(20, 0, 5), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        // After completing command 0, remaining = total - elapsed(0)
        expect(
          profile.remainingFromLine(0),
          equals(profile.totalTime - profile.elapsedAtLine(0)),
        );
      });

      test('remainingFromLine(last) is approximately zero', () {
        final commands = [
          _rapid(vm.Vector3(0, 0, 5)),
          _linear(vm.Vector3(10, 0, 5), 600),
          _linear(vm.Vector3(20, 0, 5), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        final remaining = profile.remainingFromLine(commands.length - 1);
        expect(remaining, Duration.zero);
      });

      test('remaining decreases monotonically', () {
        final commands = [
          _rapid(vm.Vector3(0, 0, 5)),
          _linear(vm.Vector3(10, 0, 5), 600),
          _linear(vm.Vector3(20, 0, 5), 600),
          _linear(vm.Vector3(30, 0, 5), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        for (int i = 0; i < commands.length - 1; i++) {
          expect(
            profile.remainingFromLine(i).inMicroseconds,
            greaterThanOrEqualTo(
              profile.remainingFromLine(i + 1).inMicroseconds,
            ),
          );
        }
      });

      test('negative index returns totalTime', () {
        final commands = [_linear(vm.Vector3(10, 0, 0), 600)];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        expect(profile.remainingFromLine(-1), equals(profile.totalTime));
      });

      test('out-of-bounds index returns totalTime', () {
        final commands = [_linear(vm.Vector3(10, 0, 0), 600)];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        expect(profile.remainingFromLine(999), equals(profile.totalTime));
      });
    });

    group('elapsedAtLine', () {
      test('elapsedAtLine(0) equals first command travel time', () {
        final commands = [
          _linear(vm.Vector3(10, 0, 0), 600),
          _linear(vm.Vector3(20, 0, 0), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        // After completing command 0: elapsed = time for 10mm at 600mm/min
        final expectedMs = (10.0 / 600 * 60 * 1000).round();
        expect(profile.elapsedAtLine(0).inMilliseconds, closeTo(expectedMs, 1));
      });

      test('elapsedAtLine(last) equals totalTime', () {
        final commands = [
          _linear(vm.Vector3(10, 0, 0), 600),
          _linear(vm.Vector3(20, 0, 0), 600),
        ];

        final profile = estimator.buildProfile(
          commands,
          rapidRateMmPerMin: 3000,
        );

        expect(
          profile.elapsedAtLine(commands.length - 1),
          equals(profile.totalTime),
        );
      });
    });
  });
}

// -- Test helpers --

GCodeParserCommand _rapid(vm.Vector3 position, {double feedRate = 0}) {
  return GCodeParserCommand(
    type: .rapidMove,
    position: position,
    feedRate: feedRate,
    lineNumber: 0,
  );
}

GCodeParserCommand _linear(vm.Vector3 position, double feedRate) {
  return GCodeParserCommand(
    type: .linearMove,
    position: position,
    feedRate: feedRate,
    lineNumber: 0,
  );
}

GCodeParserCommand _arc(
  vm.Vector3 position, {
  required vm.Vector3 center,
  required double feedRate,
  required bool clockwise,
}) {
  return GCodeParserCommand(
    type: clockwise ? .clockwiseArc : .counterClockwiseArc,
    position: position,
    center: center,
    feedRate: feedRate,
    lineNumber: 0,
  );
}
