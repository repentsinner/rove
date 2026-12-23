import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  group('Domain Service Validation Tests', () {
    group('SafetyValidator Behavior Validation', () {
      late WorkEnvelope testWorkEnvelope;
      late SafetyValidator safetyValidator;

      setUp(() {
        testWorkEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-100.0, -100.0, -50.0),
            maxBounds: vm.Vector3(100.0, 100.0, 50.0),
          ),
        );
        safetyValidator = SafetyValidator();
      });

      test('shouldEnforceLimits returns correct results', () {
        // Test with valid envelope
        final result = safetyValidator.shouldEnforceLimits(
          workEnvelope: testWorkEnvelope,
        );
        expect(result, isTrue);

        // Test with null envelope
        final resultNull = safetyValidator.shouldEnforceLimits(
          workEnvelope: null,
        );
        expect(resultNull, isFalse);
      });

      test('isPositionWithinLimits validates positions correctly', () {
        final testCases = [
          {'position': vm.Vector3(0.0, 0.0, 0.0), 'expected': true},
          {'position': vm.Vector3(50.0, 50.0, 25.0), 'expected': true},
          {
            'position': vm.Vector3(98.0, 98.0, 48.0),
            'expected': true,
          }, // Within safety buffer
          {
            'position': vm.Vector3(150.0, 0.0, 0.0),
            'expected': false,
          }, // Outside bounds
          {
            'position': vm.Vector3(-150.0, 0.0, 0.0),
            'expected': false,
          }, // Outside bounds
        ];

        for (final testCase in testCases) {
          final position = testCase['position']! as vm.Vector3;
          final expected = testCase['expected']! as bool;

          final result = safetyValidator.isPositionWithinLimits(
            position,
            testWorkEnvelope,
          );
          expect(
            result,
            equals(expected),
            reason: 'Position $position should be $expected',
          );
        }
      });

      test('filterMovement3D filters unsafe movements', () {
        final testCases = [
          {
            'position': vm.Vector3(0.0, 0.0, 0.0),
            'movement': vm.Vector3(10.0, 10.0, 10.0),
            'expectFiltered': false,
          },
          {
            'position': vm.Vector3(95.0, 95.0, 45.0),
            'movement': vm.Vector3(10.0, 10.0, 10.0),
            'expectFiltered': true,
          },
          {
            'position': vm.Vector3(-95.0, -95.0, -45.0),
            'movement': vm.Vector3(-10.0, -10.0, -10.0),
            'expectFiltered': true,
          },
        ];

        for (final testCase in testCases) {
          final position = testCase['position']! as vm.Vector3;
          final movement = testCase['movement']! as vm.Vector3;
          final expectFiltered = testCase['expectFiltered']! as bool;

          final result = safetyValidator.filterMovement3D(
            requestedMovement: movement,
            currentPosition: position,
            workEnvelope: testWorkEnvelope,
          );

          if (expectFiltered) {
            // Movement should be reduced
            expect(result.length, lessThan(movement.length));
          } else {
            // Movement should be preserved
            expect(result.x, closeTo(movement.x, 0.001));
            expect(result.y, closeTo(movement.y, 0.001));
            expect(result.z, closeTo(movement.z, 0.001));
          }
        }
      });

      test('filterJoystickInput handles coordinate conversion correctly', () {
        final testCases = [
          {
            'position': vm.Vector3(0.0, 0.0, 0.0),
            'rawX': 0.5,
            'rawY': 0.5,
            'baseDistance': 10.0,
          },
          {
            'position': vm.Vector3(95.0, 95.0, 0.0),
            'rawX': 1.0,
            'rawY': -1.0,
            'baseDistance': 10.0,
          },
        ];

        for (final testCase in testCases) {
          final position = testCase['position']! as vm.Vector3;
          final rawX = testCase['rawX']! as double;
          final rawY = testCase['rawY']! as double;
          final baseDistance = testCase['baseDistance']! as double;

          final result = safetyValidator.filterJoystickInput(
            rawX: rawX,
            rawY: rawY,
            currentPosition: position,
            workEnvelope: testWorkEnvelope,
            baseDistance: baseDistance,
          );

          // Results should be valid
          expect(result.x.isFinite, isTrue);
          expect(result.y.isFinite, isTrue);
          expect(result.x.abs(), lessThanOrEqualTo(1.0));
          expect(result.y.abs(), lessThanOrEqualTo(1.0));
        }
      });

      test('performance validation meets requirements', () {
        final position = vm.Vector3(0.0, 0.0, 0.0);
        final movement = vm.Vector3(10.0, 10.0, 10.0);

        // Measure performance
        final stopwatch = Stopwatch()..start();
        for (int i = 0; i < 1000; i++) {
          safetyValidator.filterMovement3D(
            requestedMovement: movement,
            currentPosition: position,
            workEnvelope: testWorkEnvelope,
          );
        }
        stopwatch.stop();

        final timeMs = stopwatch.elapsedMicroseconds / 1000.0;
        final timePerOperation = timeMs / 1000.0;

        // Should be under performance budget (<0.5ms per operation)
        expect(timePerOperation, lessThan(0.5));
      });
    });
  });
}
