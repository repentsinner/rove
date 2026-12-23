import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('SpindleState', () {
    test('should create SpindleState with required parameters', () {
      const spindleState = SpindleState(
        isRunning: true,
        speed: 1000.0,
        targetSpeed: 1200.0,
      );

      expect(spindleState.isRunning, isTrue);
      expect(spindleState.speed, equals(1000.0));
      expect(spindleState.targetSpeed, equals(1200.0));
      expect(spindleState.isClockwise, isTrue); // default value
    });

    test('should create SpindleState with custom clockwise direction', () {
      const spindleState = SpindleState(
        isRunning: true,
        speed: 800.0,
        targetSpeed: 800.0,
        isClockwise: false,
      );

      expect(spindleState.isClockwise, isFalse);
    });

    test('should support equality comparison', () {
      const spindleState1 = SpindleState(
        isRunning: true,
        speed: 1000.0,
        targetSpeed: 1200.0,
      );

      const spindleState2 = SpindleState(
        isRunning: true,
        speed: 1000.0,
        targetSpeed: 1200.0,
      );

      const spindleState3 = SpindleState(
        isRunning: false,
        speed: 1000.0,
        targetSpeed: 1200.0,
      );

      expect(spindleState1, equals(spindleState2));
      expect(spindleState1, isNot(equals(spindleState3)));
    });

    test('should create copy with modified values', () {
      const original = SpindleState(
        isRunning: false,
        speed: 0.0,
        targetSpeed: 1000.0,
      );

      final copy = original.copyWith(isRunning: true, speed: 1000.0);

      expect(copy.isRunning, isTrue);
      expect(copy.speed, equals(1000.0));
      expect(copy.targetSpeed, equals(1000.0)); // unchanged
      expect(copy.isClockwise, isTrue); // unchanged
    });

    test('should provide meaningful string representation', () {
      const runningSpindle = SpindleState(
        isRunning: true,
        speed: 1500.0,
        targetSpeed: 1500.0,
      );

      const stoppedSpindle = SpindleState(
        isRunning: false,
        speed: 0.0,
        targetSpeed: 0.0,
        isClockwise: false,
      );

      expect(
        runningSpindle.toString(),
        equals('SpindleState(Running, 1500 RPM CW)'),
      );
      expect(
        stoppedSpindle.toString(),
        equals('SpindleState(Stopped, 0 RPM CCW)'),
      );
    });

    test('should handle edge cases for speed values', () {
      const zeroSpeed = SpindleState(
        isRunning: false,
        speed: 0.0,
        targetSpeed: 0.0,
      );

      const highSpeed = SpindleState(
        isRunning: true,
        speed: 24000.0,
        targetSpeed: 24000.0,
      );

      expect(zeroSpeed.speed, equals(0.0));
      expect(highSpeed.speed, equals(24000.0));
      expect(zeroSpeed.toString(), contains('0 RPM'));
      expect(highSpeed.toString(), contains('24000 RPM'));
    });

    test(
      'should handle fractional speeds correctly in string representation',
      () {
        const fractionalSpeed = SpindleState(
          isRunning: true,
          speed: 1234.56,
          targetSpeed: 1234.56,
        );

        // Should round to nearest integer in string representation
        expect(
          fractionalSpeed.toString(),
          equals('SpindleState(Running, 1235 RPM CW)'),
        );
      },
    );
  });
}
