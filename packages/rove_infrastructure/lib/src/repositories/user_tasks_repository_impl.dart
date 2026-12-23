import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('UserTasksRepositoryImpl');

/// One task the repository holds, in view or dismissed.
class _HeldTask {
  _HeldTask(this.task, {this.conditionSource});

  /// The task, stamped with its creation time.
  final UserTask task;

  /// The source whose hand-over holds this task. Null for an event task.
  final UserTaskSource? conditionSource;

  /// Whether the operator dismissed this occurrence. Only a condition
  /// task is held while dismissed; a dismissed event task is removed.
  bool dismissed = false;

  bool get isCondition => conditionSource != null;
}

/// Implementation of UserTasksRepository
///
/// Manages user task state and provides consistent streams to UI components.
/// Thread-safe and handles deduplication, lifecycle, and ordering.
class UserTasksRepositoryImpl implements UserTasksRepository {
  /// Every task held, by id. In memory only: a restart shows every
  /// condition that holds (§spec:user-tasks).
  final Map<String, _HeldTask> _held = {};

  /// The session each source last handed over.
  final Map<UserTaskSource, Object?> _sessions = {};

  final StreamController<List<UserTask>> _streamController =
      StreamController<List<UserTask>>.broadcast();

  bool _disposed = false;

  UserTasksRepositoryImpl();

  Iterable<UserTask> get _inView =>
      _held.values.where((held) => !held.dismissed).map((held) => held.task);

  /// Returns [task] stamped for holding. A task already held under the
  /// id keeps its creation time, so an update does not reorder the list.
  static UserTask _stamped(UserTask task, _HeldTask? held) => task.copyWith(
    createdAt: held?.task.createdAt ?? task.createdAt ?? DateTime.now(),
  );

  @override
  void reportUserTask(UserTask userTask) {
    if (_disposed) return;

    final held = _held[userTask.id];
    if (held != null) {
      if (held.isCondition) {
        _log.fine('Event report ignored for condition task: ${userTask.id}');
        return;
      }
      if (held.task == userTask) return;
    }
    _held[userTask.id] = _HeldTask(_stamped(userTask, held));
    _notifyListeners();
  }

  @override
  void replaceConditionTasks(
    UserTaskSource source,
    Iterable<UserTask> tasks, {
    Object? session,
  }) {
    if (_disposed) return;

    // A dismissal lasts while the reporter hands over the same session.
    final sameSession = _sessions[source] == session;
    _sessions[source] = session;

    var changed = false;
    final handedOver = <String>{};
    for (final task in tasks) {
      handedOver.add(task.id);
      final held = _held[task.id];
      if (held != null && held.conditionSource == source && held.task == task) {
        // The same occurrence: nothing to do unless its dismissal ends.
        if (held.dismissed && !sameSession) {
          held.dismissed = false;
          changed = true;
        }
        continue;
      }
      // A first hand-over, or different content, which is a different
      // occurrence and so carries no dismissal.
      _held[task.id] = _HeldTask(_stamped(task, held), conditionSource: source);
      changed = true;
    }

    // A condition that ended takes its dismissal with it, so the task
    // shows when the condition holds again.
    _held.removeWhere((id, held) {
      if (held.conditionSource != source || handedOver.contains(id)) {
        return false;
      }
      if (!held.dismissed) changed = true;
      return true;
    });

    if (changed) _notifyListeners();
  }

  @override
  void dismissUserTask(String userTaskId) {
    if (_disposed) return;

    final held = _held[userTaskId];
    if (held == null || held.dismissed || !held.task.dismissible) return;

    if (held.isCondition) {
      held.dismissed = true;
    } else {
      _held.remove(userTaskId);
    }
    _notifyListeners();
  }

  @override
  void clearUserTasksBySource(UserTaskSource source) {
    if (_disposed) return;

    final count = _held.length;
    _held.removeWhere(
      (id, held) => !held.isCondition && held.task.source == source,
    );
    if (_held.length != count) _notifyListeners();
  }

  @override
  void clearUserTask(String userTaskId) {
    if (_disposed) return;

    final held = _held[userTaskId];
    if (held == null || held.isCondition) return;
    _held.remove(userTaskId);
    _notifyListeners();
  }

  @override
  Stream<List<UserTask>> getUserTasksStream() {
    if (_disposed) {
      return Stream.error('UserTasksRepository has been disposed');
    }

    // Emit current state immediately, then future changes (StartWith pattern)
    final currentUserTasks = getCurrentUserTasks();

    return Stream<List<UserTask>>.multi((controller) {
      // Emit current state immediately
      controller.add(currentUserTasks);

      // Then subscribe to future changes
      _streamController.stream.listen(
        (userTasks) => controller.add(userTasks),
        onError: (Object error) => controller.addError(error),
        onDone: () => controller.close(),
      );
    });
  }

  @override
  List<UserTask> getCurrentUserTasks() {
    if (_disposed) return [];

    return _inView.toList()..sort(compareUserTasks);
  }

  @override
  bool get hasUserTasks => !_disposed && _inView.isNotEmpty;

  @override
  Map<String, int> get userTaskCounts {
    if (_disposed) {
      return {'errors': 0, 'warnings': 0, 'guidance': 0};
    }

    final userTasks = _inView.toList();
    return {
      'errors': userTasks.where((p) => p.type == .error).length,
      'warnings': userTasks.where((p) => p.type == .warning).length,
      'guidance': userTasks.where((p) => p.type == .guidance).length,
    };
  }

  /// Notify all listeners of problem changes
  void _notifyListeners() {
    if (_disposed) return;

    _streamController.add(getCurrentUserTasks());
  }

  @override
  void dispose() {
    if (_disposed) return;

    _disposed = true;
    _held.clear();
    _sessions.clear();
    _streamController.close();
  }
}
