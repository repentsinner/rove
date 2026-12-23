import 'package:rove_application/src/services/timer_factory.dart';
import 'package:test/test.dart';

void main() {
  group('TestTimerFactory', () {
    late TestTimerFactory timerFactory;

    setUp(() {
      timerFactory = TestTimerFactory();
    });

    /// @spec §spec:spec-traceability — Deterministic timer abstraction for BLoC testing
    test('one-shot timer fires after elapse', () {
      var fired = false;
      timerFactory.create(const Duration(seconds: 5), () => fired = true);

      timerFactory.elapse(const Duration(seconds: 4));
      expect(fired, isFalse);

      timerFactory.elapse(const Duration(seconds: 1));
      expect(fired, isTrue);
    });

    test('cancelled timer does not fire', () {
      var fired = false;
      final timer = timerFactory.create(
        const Duration(seconds: 5),
        () => fired = true,
      );
      timer.cancel();

      timerFactory.elapse(const Duration(seconds: 10));
      expect(fired, isFalse);
    });

    test('periodic timer fires multiple times', () {
      var count = 0;
      timerFactory.createPeriodic(const Duration(seconds: 1), (_) => count++);

      timerFactory.elapse(const Duration(seconds: 3));
      expect(count, 3);
    });

    test('periodic timer stops after cancel', () {
      var count = 0;
      final timer = timerFactory.createPeriodic(
        const Duration(seconds: 1),
        (_) => count++,
      );

      timerFactory.elapse(const Duration(seconds: 2));
      expect(count, 2);

      timer.cancel();
      timerFactory.elapse(const Duration(seconds: 3));
      expect(count, 2);
    });

    test('multiple timers fire in deadline order', () {
      final order = <int>[];
      timerFactory.create(const Duration(seconds: 3), () => order.add(3));
      timerFactory.create(const Duration(seconds: 1), () => order.add(1));
      timerFactory.create(const Duration(seconds: 2), () => order.add(2));

      timerFactory.elapse(const Duration(seconds: 5));
      expect(order, [1, 2, 3]);
    });

    test('timer.isActive reflects state', () {
      final timer = timerFactory.create(const Duration(seconds: 5), () {});
      expect(timer.isActive, isTrue);

      timerFactory.elapse(const Duration(seconds: 5));
      expect(timer.isActive, isFalse);
    });
  });

  group('DefaultTimerFactory', () {
    test('creates real timers', () {
      const factory = DefaultTimerFactory();
      final timer = factory.create(const Duration(hours: 1), () {});
      expect(timer.isActive, isTrue);
      timer.cancel();
      expect(timer.isActive, isFalse);
    });
  });
}
