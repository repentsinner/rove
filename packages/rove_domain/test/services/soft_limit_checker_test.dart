import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:work-envelope-protection — SafetyValidator soft limit boundary checking
  group('SafetyValidator Domain Service Tests', () {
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

    group('shouldEnforceLimits', () {
      test('returns true when work envelope is available', () {
        expect(
          safetyValidator.shouldEnforceLimits(workEnvelope: testWorkEnvelope),
          isTrue,
        );
      });

      test('returns false when work envelope is null', () {
        expect(
          safetyValidator.shouldEnforceLimits(workEnvelope: null),
          isFalse,
        );
      });
    });

    group('isPositionWithinLimits', () {
      test('returns true for position at center', () {
        final position = vm.Vector3(0.0, 0.0, 0.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, testWorkEnvelope),
          isTrue,
        );
      });

      test('returns true for position within bounds', () {
        final position = vm.Vector3(50.0, 50.0, 25.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, testWorkEnvelope),
          isTrue,
        );
      });

      test('returns false for position outside X bounds', () {
        final position = vm.Vector3(150.0, 0.0, 0.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, testWorkEnvelope),
          isFalse,
        );
      });

      test('returns false for position outside Y bounds', () {
        final position = vm.Vector3(0.0, 150.0, 0.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, testWorkEnvelope),
          isFalse,
        );
      });

      test('returns false for position outside Z bounds', () {
        final position = vm.Vector3(0.0, 0.0, 75.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, testWorkEnvelope),
          isFalse,
        );
      });
    });

    group('filterMovement3D', () {
      test('allows safe movement within bounds', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(10.0, 10.0, 10.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result.x, closeTo(10.0, 0.001));
        expect(result.y, closeTo(10.0, 0.001));
        expect(result.z, closeTo(10.0, 0.001));
      });

      test('filters X movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(95.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(10.0, 0.0, 0.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result.x, lessThan(10.0));
        expect(result.y, closeTo(0.0, 0.001));
        expect(result.z, closeTo(0.0, 0.001));
      });

      test('filters Y movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(0.0, 95.0, 0.0);
        final requestedMovement = vm.Vector3(0.0, 10.0, 0.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result.x, closeTo(0.0, 0.001));
        expect(result.y, lessThan(10.0));
        expect(result.z, closeTo(0.0, 0.001));
      });

      test('filters Z movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 45.0);
        final requestedMovement = vm.Vector3(0.0, 0.0, 10.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result.x, closeTo(0.0, 0.001));
        expect(result.y, closeTo(0.0, 0.001));
        expect(result.z, lessThan(10.0));
      });

      test('filters multiple axes simultaneously', () {
        final currentPosition = vm.Vector3(95.0, 95.0, 45.0);
        final requestedMovement = vm.Vector3(10.0, 10.0, 10.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result.x, lessThan(10.0));
        expect(result.y, lessThan(10.0));
        expect(result.z, lessThan(10.0));
      });

      test('clamps very small movements to zero', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(0.0005, 0.0005, 0.0005);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result.x, equals(0.0));
        expect(result.y, equals(0.0));
        expect(result.z, equals(0.0));
      });

      test('respects custom safety buffer', () {
        final currentPosition = vm.Vector3(98.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(3.0, 0.0, 0.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          customSafetyBuffer: 2.0,
        );

        expect(result.x, equals(0.0)); // Should be filtered with 2mm buffer
      });
    });

    group('filterJoystickInput', () {
      test('allows safe joystick input', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        const baseDistance = 10.0;

        final result = safetyValidator.filterJoystickInput(
          rawX: 0.5,
          rawY: 0.5,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        expect(result.x, closeTo(0.5, 0.001));
        expect(result.y, closeTo(0.5, 0.001));
      });

      test('correctly handles Y-axis inversion for CNC coordinates', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        const baseDistance = 10.0;

        final result = safetyValidator.filterJoystickInput(
          rawX: 0.0,
          rawY: 1.0, // Joystick down
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        // Y should be inverted: joystick Y+ (down) → CNC Y- (towards operator)
        expect(result.x, closeTo(0.0, 0.001));
        expect(result.y, closeTo(1.0, 0.001));
      });

      test('handles zero base distance gracefully', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);

        final result = safetyValidator.filterJoystickInput(
          rawX: 0.5,
          rawY: 0.5,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: 0.0,
        );

        expect(result.x, equals(0.0));
        expect(result.y, equals(0.0));
      });
    });

    group('performance benchmarks', () {
      test('filterMovement3D completes within performance budget', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(10.0, 10.0, 10.0);

        final stopwatch = Stopwatch()..start();
        for (int i = 0; i < 1000; i++) {
          safetyValidator.filterMovement3D(
            requestedMovement: requestedMovement,
            currentPosition: currentPosition,
            workEnvelope: testWorkEnvelope,
          );
        }
        stopwatch.stop();

        final timePerOperation =
            stopwatch.elapsedMicroseconds / 1000.0 / 1000.0;
        expect(timePerOperation, lessThan(0.5)); // < 0.5ms per operation
      });

      test('filterJoystickInput completes within performance budget', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);

        final stopwatch = Stopwatch()..start();
        for (int i = 0; i < 1000; i++) {
          safetyValidator.filterJoystickInput(
            rawX: 0.5,
            rawY: 0.5,
            currentPosition: currentPosition,
            workEnvelope: testWorkEnvelope,
            baseDistance: 10.0,
          );
        }
        stopwatch.stop();

        final timePerOperation =
            stopwatch.elapsedMicroseconds / 1000.0 / 1000.0;
        expect(timePerOperation, lessThan(0.1)); // < 0.1ms per operation
      });
    });

    group('edge cases and error conditions', () {
      test('handles very small work envelope', () {
        final smallEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-1.0, -1.0, -1.0),
            maxBounds: vm.Vector3(1.0, 1.0, 1.0),
          ),
        );

        final position = vm.Vector3(0.0, 0.0, 0.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, smallEnvelope),
          isTrue,
        );
      });

      test('handles negative work envelope bounds', () {
        final negativeEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-200.0, -200.0, -100.0),
            maxBounds: vm.Vector3(-50.0, -50.0, -10.0),
          ),
        );

        final position = vm.Vector3(-100.0, -100.0, -50.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, negativeEnvelope),
          isTrue,
        );
      });

      test('handles extreme position values', () {
        final position = vm.Vector3(double.maxFinite, 0.0, 0.0);
        expect(
          safetyValidator.isPositionWithinLimits(position, testWorkEnvelope),
          isFalse,
        );
      });
    });
  });
}
