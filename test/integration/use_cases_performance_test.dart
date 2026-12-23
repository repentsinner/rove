import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/testing.dart';

void main() {
  group('Use Cases Performance Tests', () {
    // Validation must do no expensive work (no I/O, no allocation-heavy
    // loops). Assert that as steady-state cost: warm up, then take the
    // fastest of several runs. The minimum is the least-noisy estimate of
    // compute cost — scheduler preemption, GC, and cold-start JIT only ever
    // add time. A single cold-call wall-clock ceiling flakes on shared CI
    // runners, where one warm-up call can exceed 2ms under load.
    int fastestMicros(void Function() body) {
      for (var i = 0; i < 5; i++) {
        body();
      }
      var best = 1 << 30;
      for (var i = 0; i < 20; i++) {
        final stopwatch = Stopwatch()..start();
        body();
        stopwatch.stop();
        if (stopwatch.elapsedMicroseconds < best) {
          best = stopwatch.elapsedMicroseconds;
        }
      }
      return best;
    }

    test('Request validation completes within 2ms', () {
      final request = DiscreteJogRequest(
        axis: Axis.x,
        distance: 10.0,
        feedRate: FeedRate.mmPerMin(1000.0),
      );

      expect(request.validate(), isNull);
      expect(
        fastestMicros(request.validate),
        lessThan(2000),
        reason: 'Request validation should complete within 2ms',
      );
    });

    test('Continuous jog request validation completes within 2ms', () {
      final request = ContinuousJogRequest(
        xInput: 0.5,
        yInput: -0.3,
        feedRate: FeedRate.mmPerMin(1000.0),
        baseDistance: 1.0,
      );

      expect(request.validate(), isNull);
      expect(request.hasMovement, isTrue);
      expect(
        fastestMicros(() {
          request.validate();
          request.hasMovement;
        }),
        lessThan(2000),
        reason: 'Continuous jog request validation should complete within 2ms',
      );
    });

    test('Error creation should be fast', () {
      final stopwatch = Stopwatch()..start();

      for (int i = 0; i < 100; i++) {
        const error = JogError(
          type: .machineNotReady,
          message: 'Test error message',
        );
        expect(error.type, equals(JogErrorType.machineNotReady));
      }

      stopwatch.stop();

      expect(
        stopwatch.elapsedMilliseconds,
        lessThan(10),
        reason: '100 error creations should complete within 10ms',
      );
    });
  });
}
