import 'dart:async';
import '../entities/user_task.dart';

/// Repository interface for managing user-facing CNC machine user tasks
///
/// This repository is specifically designed for user tasks that users need to
/// address during normal CNC machine operation (e.g., machine alarms, connection
/// issues, safety conditions, file problems). It is NOT intended for internal
/// application error handling, debugging, or technical exceptions.
///
/// This repository provides a single source of truth for all user-facing user tasks,
/// allowing components to report user tasks and UI components to read from
/// the same consistent source. Follows the repository pattern from DDD.
abstract class UserTasksRepository {
  /// Reports an event task: a failure or refusal that happened once
  /// (§spec:derived-state).
  ///
  /// The task stays until the operator dismisses it or its reporter
  /// clears it. A report with the id of an event task already held
  /// updates it. A report with the id of a condition task is ignored: a
  /// hand-over owns the ids it names, see [replaceConditionTasks].
  /// Do NOT use for internal app errors or technical exceptions.
  void reportUserTask(UserTask userTask);

  /// Replaces the condition tasks of [source] with [tasks], the full set
  /// whose conditions hold (§spec:derived-state).
  ///
  /// The one reporter of [source] derives the set from current facts and
  /// hands it over each time a fact changes. The repository adds, updates
  /// and removes to match, and applies the dismissal rule
  /// (§spec:user-tasks): an occurrence the operator dismissed stays hidden
  /// while the same occurrence is handed over, and shows again once it
  /// has been left out of a hand-over or its content has changed.
  ///
  /// [session] is a fact of the connection the set was derived under. A
  /// dismissal lasts only while the reporter hands over the same value,
  /// so a reporter whose conditions outlive a link passes whether the
  /// phase is operational, and its dismissed tasks show again when a
  /// later connection becomes operational. A reporter whose conditions
  /// all end with the link needs none.
  ///
  /// The event tasks of [source] are not touched. An id handed over is a
  /// condition task from then on: an event task already held under that
  /// id becomes the condition task, and a later [reportUserTask] with
  /// that id is ignored while the condition holds.
  void replaceConditionTasks(
    UserTaskSource source,
    Iterable<UserTask> tasks, {
    Object? session,
  });

  /// Hides the task with [userTaskId] at the operator's request.
  ///
  /// A condition task is hidden for this occurrence only: one id with one
  /// content. An event task is removed, because nothing derives it again.
  /// A task that is not [UserTask.dismissible] stays in view; its actions
  /// resolve it.
  void dismissUserTask(String userTaskId);

  /// Clears the event tasks of [source].
  ///
  /// A condition task leaves only when its reporter hands over a set
  /// without it.
  void clearUserTasksBySource(UserTaskSource source);

  /// Clears the event task with [userTaskId].
  ///
  /// A condition task leaves only when its reporter hands over a set
  /// without it.
  void clearUserTask(String userTaskId);

  /// Get a stream of all current user tasks
  ///
  /// UI components subscribe to this for reactive updates.
  /// Guarantees consistent data across all subscribers.
  Stream<List<UserTask>> getUserTasksStream();

  /// Get current user tasks synchronously
  ///
  /// Useful for immediate queries (e.g., task counts for status bar)
  List<UserTask> getCurrentUserTasks();

  /// Check if there are any user tasks currently
  bool get hasUserTasks;

  /// Get count of tasks by severity
  Map<String, int> get userTaskCounts;

  /// Dispose of resources
  void dispose();
}
