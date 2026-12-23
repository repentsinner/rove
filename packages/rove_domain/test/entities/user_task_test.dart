import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  group('UserTask.createdAt', () {
    test('copyWith preserves createdAt when not overridden', () {
      final timestamp = DateTime(2024, 1, 15, 10, 30);
      final task = UserTask(
        id: 'test_task',
        type: .error,
        source: .machineState,
        title: 'Test',
        description: 'Test description',
        createdAt: timestamp,
        defaultAction: dismissAction,
      );

      final copied = task.copyWith(title: 'Updated');

      expect(copied.createdAt, equals(timestamp));
      expect(copied.title, equals('Updated'));
    });

    test('copyWith allows overriding createdAt', () {
      final original = DateTime(2024, 1, 15, 10, 30);
      final updated = DateTime(2024, 6, 1, 12);
      final task = UserTask(
        id: 'test_task',
        type: .error,
        source: .machineState,
        title: 'Test',
        description: 'Test description',
        createdAt: original,
        defaultAction: dismissAction,
      );

      final copied = task.copyWith(createdAt: updated);

      expect(copied.createdAt, equals(updated));
    });

    test('createdAt takes no part in equality', () {
      final t1 = DateTime(2024, 1, 15, 10, 30);
      final t2 = DateTime(2024, 6, 1, 12);

      final task1 = UserTask(
        id: 'test_task',
        type: .error,
        source: .machineState,
        title: 'Test',
        description: 'Test description',
        createdAt: t1,
        defaultAction: dismissAction,
      );
      final task2 = UserTask(
        id: 'test_task',
        type: .error,
        source: .machineState,
        title: 'Test',
        description: 'Test description',
        createdAt: t2,
        defaultAction: dismissAction,
      );

      // The same task derived again equals the one the repository stamped.
      expect(task1, equals(task2));
    });

    test('defaults to null when not provided', () {
      final task = UserTask(
        id: 'test_task',
        type: .error,
        source: .machineState,
        title: 'Test',
        description: 'Test description',
        defaultAction: dismissAction,
      );

      expect(task.createdAt, isNull);
    });
  });
}
