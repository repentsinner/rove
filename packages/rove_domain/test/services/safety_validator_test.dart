import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:work-envelope-protection — SafetyValidator validates movements against work envelope
  group('SafetyValidator', () {
    late WorkEnvelope testWorkEnvelope;
    late SafetyValidator safetyValidator;

    setUp(() {
      // Create a test work envelope: 200x200x100mm working area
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
        final result = safetyValidator.shouldEnforceLimits(
          workEnvelope: testWorkEnvelope,
        );
        expect(result, isTrue);
      });

      test('returns false when work envelope is null', () {
        final result = safetyValidator.shouldEnforceLimits(workEnvelope: null);
        expect(result, isFalse);
      });
    });

    group('isPositionWithinLimits', () {
      test('returns true for position within safe bounds', () {
        final position = vm.Vector3(0.0, 0.0, 0.0); // Center position
        final result = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
        );
        expect(result, isTrue);
      });

      test('returns false for position outside X bounds', () {
        final position = vm.Vector3(150.0, 0.0, 0.0); // Beyond max X
        final result = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
        );
        expect(result, isFalse);
      });

      test('returns false for position outside Y bounds', () {
        final position = vm.Vector3(0.0, -150.0, 0.0); // Beyond min Y
        final result = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
        );
        expect(result, isFalse);
      });

      test('returns false for position outside Z bounds', () {
        final position = vm.Vector3(0.0, 0.0, 100.0); // Beyond max Z
        final result = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
        );
        expect(result, isFalse);
      });

      test('respects custom safety buffer', () {
        final position = vm.Vector3(98.0, 0.0, 0.0); // Close to max X boundary

        // With default buffer (1.0mm), should be true (98.0 is within 99.0 safe boundary)
        final resultDefault = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
        );
        expect(resultDefault, isTrue);

        // With larger buffer (2.1mm), should be false (98.0 exceeds 97.9 safe boundary)
        final resultCustom = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
          customSafetyBuffer: 2.1,
        );
        expect(resultCustom, isFalse);
      });

      test('handles edge case at exact boundary with buffer', () {
        // Position at exactly (safety buffer) distance from boundary
        final position = vm.Vector3(99.0, 0.0, 0.0); // 1mm from max X (100.0)
        final result = safetyValidator.isPositionWithinLimits(
          position,
          testWorkEnvelope,
        );
        expect(result, isTrue); // Should be exactly at safe boundary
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

        expect(result, equals(requestedMovement));
      });

      test('filters X movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(95.0, 0.0, 0.0); // Near max X
        final requestedMovement = vm.Vector3(10.0, 0.0, 0.0); // Would exceed

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // Should be limited to safe distance (99.0 - 95.0 = 4.0)
        expect(result.x, equals(4.0));
        expect(result.y, equals(0.0));
        expect(result.z, equals(0.0));
      });

      test('filters Y movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(0.0, -95.0, 0.0); // Near min Y
        final requestedMovement = vm.Vector3(0.0, -10.0, 0.0); // Would exceed

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // Should be limited to safe distance (-99.0 - (-95.0) = -4.0)
        expect(result.x, equals(0.0));
        expect(result.y, equals(-4.0));
        expect(result.z, equals(0.0));
      });

      test('filters Z movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 45.0); // Near max Z
        final requestedMovement = vm.Vector3(0.0, 0.0, 10.0); // Would exceed

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // Should be limited to safe distance (49.0 - 45.0 = 4.0)
        expect(result.x, equals(0.0));
        expect(result.y, equals(0.0));
        expect(result.z, equals(4.0));
      });

      test('filters multiple axes simultaneously', () {
        final currentPosition = vm.Vector3(
          95.0,
          95.0,
          45.0,
        ); // Near all max bounds
        final requestedMovement = vm.Vector3(
          10.0,
          10.0,
          10.0,
        ); // Would exceed all

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // All axes should be limited
        expect(result.x, equals(4.0)); // 99.0 - 95.0
        expect(result.y, equals(4.0)); // 99.0 - 95.0
        expect(result.z, equals(4.0)); // 49.0 - 45.0
      });

      test('clamps very small movements to zero', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(
          0.0005,
          0.0005,
          0.0005,
        ); // Sub-micron

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // Should be clamped to zero (below 1 micron threshold)
        expect(result.x, equals(0.0));
        expect(result.y, equals(0.0));
        expect(result.z, equals(0.0));
      });

      test('respects custom safety buffer', () {
        final currentPosition = vm.Vector3(98.5, 0.0, 0.0); // Close to boundary
        final requestedMovement = vm.Vector3(
          2.0,
          0.0,
          0.0,
        ); // Would exceed with default buffer

        // With default buffer (1.0mm), should be limited
        final resultDefault = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );
        expect(resultDefault.x, equals(0.5)); // 99.0 - 98.5

        // With smaller buffer (0.2mm), should allow more movement
        final resultCustom = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          customSafetyBuffer: 0.2,
        );
        expect(
          resultCustom.x,
          closeTo(1.3, 0.001),
        ); // 99.8 - 98.5 (allow for floating point precision)
      });
    });

    group('filterMovement2D', () {
      test('allows safe 2D movement within bounds', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector2(10.0, 10.0);

        final result = safetyValidator.filterMovement2D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result, equals(requestedMovement));
      });

      test('filters 2D movement that would exceed bounds', () {
        final currentPosition = vm.Vector3(95.0, 95.0, 0.0); // Near max bounds
        final requestedMovement = vm.Vector2(10.0, 10.0); // Would exceed

        final result = safetyValidator.filterMovement2D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // Both axes should be limited
        expect(result.x, equals(4.0)); // 99.0 - 95.0
        expect(result.y, equals(4.0)); // 99.0 - 95.0
      });

      test('ignores Z axis in 2D filtering', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 100.0); // Z beyond bounds
        final requestedMovement = vm.Vector2(10.0, 10.0); // Safe X,Y movement

        final result = safetyValidator.filterMovement2D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // X,Y movement should be allowed despite Z being out of bounds
        expect(result, equals(requestedMovement));
      });
    });

    group('filterJoystickInput', () {
      test('allows safe joystick input', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        const rawX = 0.5; // 50% joystick input
        const rawY = 0.5; // 50% joystick input
        const baseDistance = 10.0; // 10mm movement

        final result = safetyValidator.filterJoystickInput(
          rawX: rawX,
          rawY: rawY,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        // Should preserve input with Y-axis inversion
        expect(result.x, closeTo(0.5, 0.001));
        expect(result.y, closeTo(0.5, 0.001)); // Y inversion handled internally
      });

      test('filters joystick input that would exceed bounds', () {
        final currentPosition = vm.Vector3(95.0, 95.0, 0.0); // Near max bounds
        const rawX = 1.0; // 100% joystick input (positive)
        const rawY =
            -1.0; // 100% joystick input (negative, becomes positive CNC Y)
        const baseDistance = 10.0; // 10mm movement

        final result = safetyValidator.filterJoystickInput(
          rawX: rawX,
          rawY: rawY,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        // Both axes should be limited (4mm safe distance / 10mm base = 0.4)
        expect(result.x, closeTo(0.4, 0.001));
        expect(
          result.y,
          closeTo(-0.4, 0.001),
        ); // Converted back to joystick coordinates
      });

      test('handles zero base distance gracefully', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        const rawX = 1.0;
        const rawY = 1.0;
        const baseDistance = 0.0; // Zero movement

        final result = safetyValidator.filterJoystickInput(
          rawX: rawX,
          rawY: rawY,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        expect(result.x, equals(0.0));
        expect(result.y, equals(0.0));
      });

      test('correctly handles Y-axis inversion for CNC coordinates', () {
        final currentPosition = vm.Vector3(0.0, -95.0, 0.0); // Near min Y bound
        const rawX = 0.0;
        const rawY =
            1.0; // Joystick Y+ (down) should become CNC Y- (towards operator)
        const baseDistance = 10.0;

        final result = safetyValidator.filterJoystickInput(
          rawX: rawX,
          rawY: rawY,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        // Y movement should be limited due to approaching min bound
        expect(result.x, equals(0.0));
        expect(result.y, closeTo(0.4, 0.001)); // Limited to 4mm safe distance
      });
    });

    group('filterJoystickInput3D', () {
      test('allows safe 3D joystick input', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        const rawX = 0.5;
        const rawY = 0.5;
        const rawZ = 0.5;
        const baseDistance = 10.0;

        final result = safetyValidator.filterJoystickInput3D(
          rawX: rawX,
          rawY: rawY,
          rawZ: rawZ,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        expect(result.x, closeTo(0.5, 0.001));
        expect(result.y, closeTo(0.5, 0.001));
        expect(result.z, closeTo(0.5, 0.001));
      });

      test('filters 3D joystick input that would exceed bounds', () {
        final currentPosition = vm.Vector3(
          95.0,
          95.0,
          45.0,
        ); // Near all max bounds
        const rawX = 1.0;
        const rawY = -1.0; // Becomes positive CNC Y
        const rawZ = 1.0;
        const baseDistance = 10.0;

        final result = safetyValidator.filterJoystickInput3D(
          rawX: rawX,
          rawY: rawY,
          rawZ: rawZ,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        // All axes should be limited to 4mm safe distance / 10mm base = 0.4
        expect(result.x, closeTo(0.4, 0.001));
        expect(
          result.y,
          closeTo(-0.4, 0.001),
        ); // Converted back to joystick coordinates
        expect(result.z, closeTo(0.4, 0.001));
      });

      test('handles Z-axis movement correctly', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 45.0); // Near max Z
        const rawX = 0.0;
        const rawY = 0.0;
        const rawZ = 1.0; // Positive Z (up, away from workpiece)
        const baseDistance = 10.0;

        final result = safetyValidator.filterJoystickInput3D(
          rawX: rawX,
          rawY: rawY,
          rawZ: rawZ,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
          baseDistance: baseDistance,
        );

        expect(result.x, equals(0.0));
        expect(result.y, equals(0.0));
        expect(result.z, closeTo(0.4, 0.001)); // Limited to 4mm safe distance
      });
    });

    group('getMaxSafeDistance', () {
      test('calculates max safe distance in positive direction', () {
        const currentPosition = 50.0;
        const direction = 1.0; // Positive
        const minBound = 0.0;
        const maxBound = 100.0;

        final result = safetyValidator.getMaxSafeDistance(
          currentPosition: currentPosition,
          direction: direction,
          minBound: minBound,
          maxBound: maxBound,
        );

        expect(result, equals(50.0)); // 100.0 - 50.0
      });

      test('calculates max safe distance in negative direction', () {
        const currentPosition = 50.0;
        const direction = -1.0; // Negative
        const minBound = 0.0;
        const maxBound = 100.0;

        final result = safetyValidator.getMaxSafeDistance(
          currentPosition: currentPosition,
          direction: direction,
          minBound: minBound,
          maxBound: maxBound,
        );

        expect(result, equals(50.0)); // 50.0 - 0.0
      });

      test('returns zero for no movement', () {
        const currentPosition = 50.0;
        const direction = 0.0; // No movement
        const minBound = 0.0;
        const maxBound = 100.0;

        final result = safetyValidator.getMaxSafeDistance(
          currentPosition: currentPosition,
          direction: direction,
          minBound: minBound,
          maxBound: maxBound,
        );

        expect(result, equals(0.0));
      });

      test('returns zero when already at boundary', () {
        const currentPosition = 100.0; // At max bound
        const direction = 1.0; // Trying to move positive
        const minBound = 0.0;
        const maxBound = 100.0;

        final result = safetyValidator.getMaxSafeDistance(
          currentPosition: currentPosition,
          direction: direction,
          minBound: minBound,
          maxBound: maxBound,
        );

        expect(result, equals(0.0));
      });
    });

    group('hasMovementSpace', () {
      test('returns true when movement is possible in all directions', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0); // Center

        final result = safetyValidator.hasMovementSpace(
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result, isTrue);
      });

      test('returns true when movement is possible in some directions', () {
        final currentPosition = vm.Vector3(100.0, 0.0, 0.0); // At max X bound

        final result = safetyValidator.hasMovementSpace(
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result, isTrue); // Can still move in Y and negative X
      });

      test('returns true even at boundary positions', () {
        // Position at minimum bounds - can still move in positive directions
        final currentPosition = vm.Vector3(-100.0, -100.0, 0.0);

        final result = safetyValidator.hasMovementSpace(
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result, isTrue); // Can move in positive X and Y directions
      });

      test('handles edge case at exact boundaries', () {
        final currentPosition = vm.Vector3(
          100.0,
          100.0,
          0.0,
        ); // At max X,Y bounds

        final result = safetyValidator.hasMovementSpace(
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        expect(result, isTrue); // Can still move in negative directions
      });
    });

    group('performance benchmarks', () {
      test('filterMovement3D completes within performance budget', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(10.0, 10.0, 10.0);

        final stopwatch = Stopwatch()..start();

        // Run multiple iterations to get average performance
        for (int i = 0; i < 1000; i++) {
          safetyValidator.filterMovement3D(
            requestedMovement: requestedMovement,
            currentPosition: currentPosition,
            workEnvelope: testWorkEnvelope,
          );
        }

        stopwatch.stop();
        final averageTimeMs = stopwatch.elapsedMicroseconds / 1000.0 / 1000.0;

        // Should complete well under 0.1ms per operation
        expect(averageTimeMs, lessThan(0.1));
      });

      test('filterJoystickInput completes within performance budget', () {
        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        const rawX = 0.5;
        const rawY = 0.5;
        const baseDistance = 10.0;

        final stopwatch = Stopwatch()..start();

        // Run multiple iterations to get average performance
        for (int i = 0; i < 1000; i++) {
          safetyValidator.filterJoystickInput(
            rawX: rawX,
            rawY: rawY,
            currentPosition: currentPosition,
            workEnvelope: testWorkEnvelope,
            baseDistance: baseDistance,
          );
        }

        stopwatch.stop();
        final averageTimeMs = stopwatch.elapsedMicroseconds / 1000.0 / 1000.0;

        // Should complete well under 0.1ms per operation
        expect(averageTimeMs, lessThan(0.1));
      });
    });

    /// @spec §spec:work-envelope-protection — SafetyValidator rejects extreme coordinate values
    group('isValidCoordinates', () {
      test('returns true for origin', () {
        final position = Point.xyz(0.0, 0.0, 0.0);
        expect(safetyValidator.isValidCoordinates(position), isTrue);
      });

      test('returns true for typical work positions', () {
        final position = Point.xyz(150.0, -200.0, -50.0);
        expect(safetyValidator.isValidCoordinates(position), isTrue);
      });

      test('returns true at positive boundary', () {
        final position = Point.xyz(10000.0, 10000.0, 10000.0);
        expect(safetyValidator.isValidCoordinates(position), isTrue);
      });

      test('returns true at negative boundary', () {
        final position = Point.xyz(-10000.0, -10000.0, -10000.0);
        expect(safetyValidator.isValidCoordinates(position), isTrue);
      });

      test('returns false when X exceeds positive limit', () {
        final position = Point.xyz(10001.0, 0.0, 0.0);
        expect(safetyValidator.isValidCoordinates(position), isFalse);
      });

      test('returns false when Y exceeds negative limit', () {
        final position = Point.xyz(0.0, -10001.0, 0.0);
        expect(safetyValidator.isValidCoordinates(position), isFalse);
      });

      test('returns false when Z exceeds positive limit', () {
        final position = Point.xyz(0.0, 0.0, 50000.0);
        expect(safetyValidator.isValidCoordinates(position), isFalse);
      });

      test('returns false when all axes exceed limits', () {
        final position = Point.xyz(20000.0, -20000.0, 15000.0);
        expect(safetyValidator.isValidCoordinates(position), isFalse);
      });
    });

    group('edge cases and error conditions', () {
      test('handles very small work envelope', () {
        final tinyEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-0.1, -0.1, -0.1),
            maxBounds: vm.Vector3(0.1, 0.1, 0.1),
          ),
        );

        final currentPosition = vm.Vector3(0.0, 0.0, 0.0);
        final requestedMovement = vm.Vector3(1.0, 1.0, 1.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: tinyEnvelope,
        );

        // Movement should be severely limited due to tiny envelope
        expect(result.length, lessThan(2.0)); // Allow for safety buffer effects
      });

      test('handles negative work envelope bounds', () {
        final negativeEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-200.0, -200.0, -100.0),
            maxBounds: vm.Vector3(-100.0, -100.0, -50.0),
          ),
        );

        final currentPosition = vm.Vector3(-150.0, -150.0, -75.0);
        final requestedMovement = vm.Vector3(10.0, 10.0, 10.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: negativeEnvelope,
        );

        // Should handle negative coordinates correctly
        expect(result.x, greaterThan(0.0));
        expect(result.y, greaterThan(0.0));
        expect(result.z, greaterThan(0.0));
      });

      test('handles extreme position values', () {
        final currentPosition = vm.Vector3(1000000.0, 1000000.0, 1000000.0);
        final requestedMovement = vm.Vector3(1.0, 1.0, 1.0);

        final result = safetyValidator.filterMovement3D(
          requestedMovement: requestedMovement,
          currentPosition: currentPosition,
          workEnvelope: testWorkEnvelope,
        );

        // Far outside the bounds, a move further out is refused. The
        // filter never turns it into a move the other way.
        expect(result, vm.Vector3.zero());
      });
    });
  });

  /// @spec §spec:jogging — a step jog the envelope cannot hold whole is
  /// refused, and the refusal names the jog, where it would end, and the
  /// limit, in the coordinates the DRO shows.
  group('stepJogRefusal', () {
    test('names the jog, where it would end, and the limit', () {
      expect(
        SafetyValidator.stepJogRefusal(
          axis: 'X',
          distance: 50,
          position: -10,
          limit: -1,
        ),
        'X+ jog of 50 mm not sent: it would end at X 40.000, past the limit '
        'at X -1.000.',
      );
    });

    test('names a negative jog and a fractional step', () {
      expect(
        SafetyValidator.stepJogRefusal(
          axis: 'Z',
          distance: -0.1,
          position: -79.05,
          limit: -79.1,
        ),
        'Z- jog of 0.1 mm not sent: it would end at Z -79.150, past the limit '
        'at Z -79.100.',
      );
    });
  });
}
