import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:logging/logging.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('UserTasksCubit');

/// The Tasks panel's view model (§spec:user-tasks).
///
/// It combines two owners: the condition tasks the repository holds, and
/// the event tasks the event journal derives (§spec:event-journal). It holds
/// no copy of either, and recomputes from both whenever either changes.
class UserTasksCubit extends Cubit<List<UserTask>> {
  final UserTasksRepository _userTasksRepository;
  final EventJournal _journal;
  StreamSubscription<List<UserTask>>? _userTasksSubscription;
  StreamSubscription<EventJournalState>? _journalSubscription;

  UserTasksCubit(this._userTasksRepository, this._journal) : super([]) {
    _journalSubscription = _journal.stream.listen(
      (journal) => _show(_userTasksRepository.getCurrentUserTasks(), journal),
    );
    _initializeUserTasksStream();
  }

  void _show(List<UserTask> conditions, EventJournalState journal) {
    if (isClosed) return;
    emit(
      [...conditions, ...attentionTasks(journal.entries)]
        ..sort(compareUserTasks),
    );
  }

  /// Initialize the stream subscription to UserTasksRepository
  void _initializeUserTasksStream() {
    _userTasksSubscription?.cancel(); // Cancel any existing subscription

    _userTasksSubscription = _userTasksRepository.getUserTasksStream().listen(
      (userTasks) => _show(userTasks, _journal.state),
      onError: (Object error, StackTrace stackTrace) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'User tasks transport failure: '
              '${error.message}',
              error.cause,
              stackTrace,
            );
          case ProtocolFailure():
            _log.severe(
              'User tasks protocol failure: '
              '${error.message}',
              error.cause,
              stackTrace,
            );
          case CommandRejection():
            _log.severe(
              'User tasks command rejected: '
              '${error.message}',
              null,
              stackTrace,
            );
          default:
            _log.severe('User tasks stream error', error, stackTrace);
        }
        if (!isClosed) {
          emit([]); // Emit empty list on error to prevent UI issues
        }
      },
    );
  }

  /// Dismisses the task with [taskId] at the operator's request. An event
  /// task is acknowledged in the journal; for a condition task, the
  /// repository owns what a dismissal means (§spec:user-tasks).
  void dismissTask(String taskId) {
    if (_journal.holdsTask(taskId)) {
      _journal.acknowledge(taskId);
    } else {
      _userTasksRepository.dismissUserTask(taskId);
    }
  }

  /// Force refresh of problems (useful for debugging or manual refresh)
  void refresh() {
    // Just re-initialize the stream - the repository will emit current state
    _initializeUserTasksStream();
  }

  @override
  Future<void> close() {
    _userTasksSubscription?.cancel();
    _journalSubscription?.cancel();

    return super.close();
  }

  @override
  String toString() => 'UserTasksCubit{tasks: ${state.length}}';
}
