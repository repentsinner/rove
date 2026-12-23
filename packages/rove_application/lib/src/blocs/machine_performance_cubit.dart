import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import 'link_keyed.dart';

final _log = Logger('MachinePerformanceCubit');

/// Cubit for managing machine performance data (buffers, feed/spindle, overrides, execution progress)
/// Focused single-responsibility component for performance monitoring
///
/// The data are facts of the link they were reported on ([LinkKeyed]):
/// they read [MachinePerformanceInitial] while the link is closed.
class MachinePerformanceCubit extends Cubit<MachinePerformanceState>
    with LinkKeyed<MachinePerformanceState> {
  final MachineMessageDistributor _messageDistributor;

  @override
  final ConnectionStateProvider link;

  StreamSubscription<SpindleUpdate>? _spindleSubscription;
  StreamSubscription<FeedUpdate>? _feedSubscription;
  StreamSubscription<BufferStatusUpdate>? _bufferStatusSubscription;
  StreamSubscription<OverrideUpdate>? _overrideSubscription;
  StreamSubscription<LineNumberUpdate>? _lineNumberSubscription;
  StreamSubscription<int?>? _interpreterReadLineSubscription;
  StreamSubscription<FirmwareWelcomeUpdate>? _restartSubscription;

  MachinePerformanceCubit(this._messageDistributor, {required this.link})
    : super(const MachinePerformanceInitial()) {
    followLink();
    _initializePerformanceStreams();
  }

  /// Initialize subscriptions to performance streams from message distributor
  void _initializePerformanceStreams() {
    // Subscribe to spindle updates
    _spindleSubscription = _messageDistributor.spindleUpdates.listen(
      (spindleUpdate) {
        _updateFromSpindleUpdate(spindleUpdate);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Spindle stream transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Spindle stream protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Spindle stream command rejected: ${error.message}');
          default:
            _log.severe('Spindle stream error: $error');
        }
      },
    );

    // Subscribe to feed updates
    _feedSubscription = _messageDistributor.feedUpdates.listen(
      (feedUpdate) {
        _updateFromFeedUpdate(feedUpdate);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Feed stream transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Feed stream protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Feed stream command rejected: ${error.message}');
          default:
            _log.severe('Feed stream error: $error');
        }
      },
    );

    // Subscribe to buffer status updates
    _bufferStatusSubscription = _messageDistributor.bufferStatusUpdates.listen(
      (bufferUpdate) {
        _updateFromBufferUpdate(bufferUpdate);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Buffer status transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Buffer status protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Buffer status command rejected: ${error.message}');
          default:
            _log.severe('Buffer status stream error: $error');
        }
      },
    );

    // Subscribe to override status updates
    _overrideSubscription = _messageDistributor.overrideUpdates.listen(
      (overrideUpdate) {
        updateOverrides(
          OverrideStatus(
            feedOverride: overrideUpdate.feedOverride,
            rapidsOverride: overrideUpdate.rapidsOverride,
            spindleOverride: overrideUpdate.spindleOverride,
          ),
        );
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Override stream transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Override stream protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Override stream command rejected: ${error.message}');
          default:
            _log.severe('Override stream error: $error');
        }
      },
    );

    // Subscribe to line number updates (Ln: field from realtime reports)
    _lineNumberSubscription = _messageDistributor.lineNumberUpdates.listen(
      (update) {
        updateExecutingLine(update);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Line number transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Line number protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Line number command rejected: ${error.message}');
          default:
            _log.severe('Line number stream error: $error');
        }
      },
    );

    // A restart empties the planner, so a line reported before it belongs
    // to no block the controller holds. Leaving grblHAL check mode is one,
    // after a validation the controller reported lines for.
    _restartSubscription = _messageDistributor.firmwareWelcomeUpdates.listen((
      _,
    ) {
      if (state case MachinePerformanceUpdated(lineNumber: _?)) {
        updateExecutingLine(MachinePerformanceUpdated._noLine);
      }
    });

    // Subscribe to interpreter read-frontier updates (LinuxCNC read_line).
    // grblHAL has no read-ahead frontier on the wire, so this stream never
    // emits there and the interpreter-line projection stays null.
    _interpreterReadLineSubscription = _messageDistributor
        .interpreterReadLineUpdates
        .listen(
          (interpreterLine) {
            updateInterpreterLine(interpreterLine);
          },
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Interpreter line transport failure: ${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Interpreter line protocol failure: ${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Interpreter line command rejected: ${error.message}',
                );
              default:
                _log.severe('Interpreter line stream error: $error');
            }
          },
        );
  }

  /// Update performance from spindle update. The actual speed is the
  /// speed the backend reports the spindle turning at.
  void _updateFromSpindleUpdate(SpindleUpdate spindleUpdate) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      // Create FeedSpindleStatus with updated spindle data
      final currentFeedSpindle = current.feedSpindleStatus;
      final updatedFeedSpindle = FeedSpindleStatus(
        feedRate: currentFeedSpindle?.feedRate ?? 0.0,
        programmedSpindleRpm: spindleUpdate.spindleState.targetSpeed,
        actualSpindleRpm: spindleUpdate.spindleState.speed,
      );
      emit(
        MachinePerformanceUpdated(
          bufferStatus: current.bufferStatus,
          feedSpindleStatus: updatedFeedSpindle,
          overrides: current.overrides,
          executingLine: current.executingLine,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      final feedSpindle = FeedSpindleStatus(
        feedRate: 0.0,
        programmedSpindleRpm: spindleUpdate.spindleState.targetSpeed,
        actualSpindleRpm: spindleUpdate.spindleState.speed,
      );
      emit(MachinePerformanceUpdated(feedSpindleStatus: feedSpindle));
    }
  }

  /// Update performance from feed update
  void _updateFromFeedUpdate(FeedUpdate feedUpdate) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      // Create FeedSpindleStatus with updated feed data
      final currentFeedSpindle = current.feedSpindleStatus;
      final updatedFeedSpindle = FeedSpindleStatus(
        feedRate: feedUpdate.feedState.rate,
        programmedSpindleRpm: currentFeedSpindle?.programmedSpindleRpm ?? 0.0,
        actualSpindleRpm: currentFeedSpindle?.actualSpindleRpm,
      );
      emit(
        MachinePerformanceUpdated(
          bufferStatus: current.bufferStatus,
          feedSpindleStatus: updatedFeedSpindle,
          overrides: current.overrides,
          executingLine: current.executingLine,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      final feedSpindle = FeedSpindleStatus(
        feedRate: feedUpdate.feedState.rate,
        programmedSpindleRpm: 0.0,
      );
      emit(MachinePerformanceUpdated(feedSpindleStatus: feedSpindle));
    }
  }

  /// Update performance from buffer status update
  void _updateFromBufferUpdate(BufferStatusUpdate bufferUpdate) {
    final currentState = state;
    final bufferStatus = BufferStatus(
      plannerBlocksAvailable: bufferUpdate.plannerBlocksAvailable,
      rxBytesAvailable: bufferUpdate.rxBytesAvailable,
    );

    if (currentState case final MachinePerformanceUpdated current) {
      emit(
        MachinePerformanceUpdated(
          bufferStatus: bufferStatus,
          feedSpindleStatus: current.feedSpindleStatus,
          overrides: current.overrides,
          executingLine: current.executingLine,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      emit(MachinePerformanceUpdated(bufferStatus: bufferStatus));
    }
  }

  /// Update buffer status only
  void updateBufferStatus(BufferStatus bufferStatus) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      emit(
        MachinePerformanceUpdated(
          bufferStatus: bufferStatus,
          feedSpindleStatus: current.feedSpindleStatus,
          overrides: current.overrides,
          executingLine: current.executingLine,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      emit(MachinePerformanceUpdated(bufferStatus: bufferStatus));
    }
  }

  /// Update feed and spindle status only
  void updateFeedSpindleStatus(FeedSpindleStatus feedSpindleStatus) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      emit(
        MachinePerformanceUpdated(
          bufferStatus: current.bufferStatus,
          feedSpindleStatus: feedSpindleStatus,
          overrides: current.overrides,
          executingLine: current.executingLine,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      emit(MachinePerformanceUpdated(feedSpindleStatus: feedSpindleStatus));
    }
  }

  /// Update override percentages only
  void updateOverrides(OverrideStatus overrides) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      emit(
        MachinePerformanceUpdated(
          bufferStatus: current.bufferStatus,
          feedSpindleStatus: current.feedSpindleStatus,
          overrides: overrides,
          executingLine: current.executingLine,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      emit(MachinePerformanceUpdated(overrides: overrides));
    }
  }

  /// Updates the executing/cut line only (grbl `Ln:`; LinuxCNC
  /// `motion_line`), with whether execution is held there. A [line] of no
  /// line number clears it: the controller reports no line executing.
  void updateExecutingLine(LineNumberUpdate line) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      emit(
        MachinePerformanceUpdated(
          bufferStatus: current.bufferStatus,
          feedSpindleStatus: current.feedSpindleStatus,
          overrides: current.overrides,
          executingLine: line,
          interpreterLine: current.interpreterLine,
        ),
      );
    } else {
      emit(MachinePerformanceUpdated(executingLine: line));
    }
  }

  /// Updates the interpreter read frontier only (LinuxCNC `read_line`). A
  /// null [interpreterLine] clears it: the controller reports none.
  void updateInterpreterLine(int? interpreterLine) {
    final currentState = state;
    if (currentState case final MachinePerformanceUpdated current) {
      emit(
        MachinePerformanceUpdated(
          bufferStatus: current.bufferStatus,
          feedSpindleStatus: current.feedSpindleStatus,
          overrides: current.overrides,
          executingLine: current.executingLine,
          interpreterLine: interpreterLine,
        ),
      );
    } else {
      emit(MachinePerformanceUpdated(interpreterLine: interpreterLine));
    }
  }

  @override
  Future<void> close() {
    _spindleSubscription?.cancel();
    _feedSubscription?.cancel();
    _bufferStatusSubscription?.cancel();
    _overrideSubscription?.cancel();
    _lineNumberSubscription?.cancel();
    _interpreterReadLineSubscription?.cancel();
    _restartSubscription?.cancel();

    return super.close();
  }
}

/// States for machine performance monitoring
@immutable
abstract class MachinePerformanceState extends Equatable {
  const MachinePerformanceState();

  @override
  List<Object?> get props => [];
}

class MachinePerformanceInitial extends MachinePerformanceState {
  const MachinePerformanceInitial();
}

class MachinePerformanceUpdated extends MachinePerformanceState {
  final BufferStatus? bufferStatus;
  final FeedSpindleStatus? feedSpindleStatus;
  final OverrideStatus? overrides;

  /// The executing line as the controller last reported it, with whether
  /// execution is held there. One value carries both, so the hold cannot
  /// outlive the line it was reported with.
  final LineNumberUpdate executingLine;

  /// 1-based executing/cut line — what motion is physically running.
  /// Sourced from `Ln:` (grbl) or `motion_line` (LinuxCNC). Null when no
  /// segment is executing.
  int? get lineNumber => executingLine.lineNumber;

  /// Whether execution is held with motion drained at [lineNumber], without
  /// the controller naming the held line (LinuxCNC at a program pause).
  /// The program counter then searches for the holding command
  /// (§spec:program-execution, held line).
  bool get lineHeld => executingLine.held;

  /// Whether the controller's optional-stop switch is on, so an `M1` holds
  /// at a [lineHeld] line.
  bool get optionalStop => executingLine.optionalStop;

  /// 1-based interpreter read frontier (LinuxCNC `read_line`) — the line the
  /// controller's interpreter has read, ahead of the cut by the read-ahead
  /// depth (§spec:linuxcnc-program-execution). Null on grblHAL, which has no
  /// read-ahead frontier on the wire.
  final int? interpreterLine;

  const MachinePerformanceUpdated({
    this.bufferStatus,
    this.feedSpindleStatus,
    this.overrides,
    this.executingLine = _noLine,
    this.interpreterLine,
  });

  @override
  List<Object?> get props => [
    bufferStatus,
    feedSpindleStatus,
    overrides,
    executingLine,
    interpreterLine,
  ];

  /// No line executing and no hold.
  static const LineNumberUpdate _noLine = LineNumberUpdate(lineNumber: null);
}
