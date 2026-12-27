import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

final _began = DateTime(2026);
final _now = DateTime(2026, 1, 1, 0, 1);
const _elapsed = Duration(minutes: 1);

const _error = StreamingError(
  lineIndex: 0,
  commandText: 'G0 X1',
  errorCode: 20,
);

final _shown = GCodeFile(filename: 'shown.nc', content: 'G0 X1\nM0\nG1 X2');
final _other = GCodeFile(filename: 'other.nc', content: 'G0 Y1');

const _lines = ['G0 X1', 'M0', 'G1 X2'];
const _motions = {0: 0, 1: 0, 2: 1};

ProgramRunPlan _plan(GCodeFile program) => ProgramRunPlan(
  program: program,
  totalCommands: 3,
  progress: const Stream.empty(),
  programLines: _lines,
  commandToMotionIndex: _motions,
  totalMotionCommands: 2,
  reportedLines: const ReportedLines.ofFile(),
);

ProgramExecutionRunning _running({bool streamingComplete = false}) =>
    ProgramExecutionRunning(
      programFile: _shown,
      totalCommands: 3,
      commandsSent: 2,
      commandsAcknowledged: 1,
      startTime: _began,
      lastUpdate: _began,
      streamingErrors: const [_error],
      currentLineIndex: 1,
      programLines: _lines,
      streamingComplete: streamingComplete,
      commandToMotionIndex: _motions,
      totalMotionCommands: 2,
    );

final _paused = ProgramExecutionPaused(
  programFile: _shown,
  totalCommands: 3,
  commandsSent: 2,
  commandsAcknowledged: 1,
  startTime: _began,
  streamingErrors: const [_error],
  currentLineIndex: 1,
  programLines: _lines,
  commandToMotionIndex: _motions,
  totalMotionCommands: 2,
);

final _toolChange = ProgramExecutionToolChange(
  programFile: _shown,
  totalCommands: 3,
  commandsSent: 2,
  commandsAcknowledged: 1,
  startTime: _began,
  streamingErrors: const [_error],
  currentLineIndex: 1,
  programLines: _lines,
  commandToMotionIndex: _motions,
  totalMotionCommands: 2,
);

final _aborting = ProgramExecutionAborting(
  programFile: _shown,
  startTime: _began,
  currentLineIndex: 1,
  readFrontierLineIndex: 2,
  controllerMessage: 'fault',
  streamingErrors: const [_error],
  programLines: _lines,
  commandToMotionIndex: _motions,
  totalMotionCommands: 2,
);

/// One state of each shape.
final Map<String, ProgramExecutionState> _states = {
  'initial': const ProgramExecutionInitial(),
  'idle': const ProgramExecutionIdle(),
  'starting': ProgramExecutionStarting(programFile: _shown, startTime: _began),
  'running': _running(),
  'paused': _paused,
  'toolChange': _toolChange,
  'aborting': _aborting,
  'stopping': ProgramExecutionStopping(programFile: _shown, stopTime: _began),
  'stopped': ProgramExecutionStopped(
    programFile: _shown,
    elapsedTime: _elapsed,
  ),
  'completed': ProgramExecutionCompleted(
    programFile: _shown,
    totalCommands: 3,
    startTime: _began,
    completionTime: _now,
    executionDuration: _elapsed,
  ),
  'error': ProgramExecutionError(programFile: _shown, startTime: _began),
  'interrupted': ProgramExecutionInterrupted(
    programFile: _shown,
    elapsedTime: _elapsed,
  ),
};

/// One status of each shape, two where a field decides what follows.
const Map<String, RunStatus> _statuses = {
  'notRunning': RunNotRunning(),
  'starting': RunStarting(),
  'running': RunRunning(),
  'finishing': RunRunning(finishing: true),
  'paused': RunPaused(),
  'toolChange': RunToolChange(),
  'aborting': RunAborting(faultLineIndex: 2, controllerMessage: 'fault'),
  'completed': RunCompleted(),
  'stopped': RunStopped(),
  'aborted': RunAborted(faultLineIndex: 2, controllerMessage: 'fault'),
  'abortedOnHalt': RunAborted(faultLineIndex: 2, haltedBy: MachineHalt.eStop),
  'failed': RunFailed(MachineHalt.alarm, alarmCode: 1),
  'interrupted': RunInterrupted(),
  'startRefused': RunStartRefused('refused'),
};

String _nameOf(ProgramExecutionState state) => switch (state) {
  ProgramExecutionInitial() => 'initial',
  ProgramExecutionIdle() => 'idle',
  ProgramExecutionStarting() => 'starting',
  ProgramExecutionRunning(:final streamingComplete) =>
    streamingComplete ? 'finishing' : 'running',
  ProgramExecutionPaused() => 'paused',
  ProgramExecutionToolChange() => 'toolChange',
  ProgramExecutionAborting() => 'aborting',
  ProgramExecutionStopping() => 'stopping',
  ProgramExecutionStopped() => 'stopped',
  ProgramExecutionCompleted() => 'completed',
  ProgramExecutionError() => 'error',
  ProgramExecutionInterrupted() => 'interrupted',
};

/// A status that ends a run no state shows any more.
const _answered = 'answered';
const _nothing = '';

/// What follows each state on each status, as the states shown in turn. A
/// pair left out shows nothing.
const Map<String, Map<String, String>> _expected = {
  'running': {
    'initial': 'running',
    'idle': 'running',
    'starting': 'running',
    'paused': 'running',
    'toolChange': 'running',
  },
  'finishing': {
    'initial': 'running finishing',
    'idle': 'running finishing',
    'starting': 'running finishing',
    'running': 'finishing',
    'paused': 'running finishing',
    'toolChange': 'running finishing',
  },
  'paused': {
    'initial': 'paused',
    'idle': 'paused',
    'starting': 'paused',
    'running': 'paused',
  },
  'toolChange': {
    'starting': 'running toolChange',
    'running': 'toolChange',
    'paused': 'running toolChange',
  },
  'aborting': {
    'starting': 'running aborting',
    'running': 'aborting',
    'paused': 'running aborting',
    'toolChange': 'running aborting',
  },
  'completed': {
    'starting': 'running completed',
    'running': 'completed',
    'paused': 'running completed',
    'toolChange': 'running completed',
    ..._noRun,
  },
  'stopped': {
    'starting': 'stopping stopped',
    'running': 'stopping stopped',
    'paused': 'stopping stopped',
    'toolChange': 'stopping stopped',
    'aborting': 'stopping stopped',
    ..._noRun,
  },
  'aborted': {
    'starting': 'running error',
    'running': 'error',
    'paused': 'running error',
    'toolChange': 'running error',
    'aborting': 'error',
    ..._noRun,
  },
  'abortedOnHalt': _errorFromAnyRun,
  'failed': _errorFromAnyRun,
  'startRefused': {'starting': 'idle', ..._noRun},
};

const Map<String, String> _errorFromAnyRun = {
  'starting': 'error',
  'running': 'error',
  'paused': 'error',
  'toolChange': 'error',
  'aborting': 'error',
  ..._noRun,
};

/// The states that show no run in progress, each answering the outcome of
/// a run the app ended itself.
const Map<String, String> _noRun = {
  'initial': _answered,
  'idle': _answered,
  'stopping': _answered,
  'stopped': _answered,
  'completed': _answered,
  'error': _answered,
  'interrupted': _answered,
};

RunStateTransition _follow(
  ProgramExecutionState state,
  RunStatus status, {
  GCodeFile? started,
  GCodeFile? runner,
  bool startPending = false,
  LineNumberUpdate reportedLine = const LineNumberUpdate(lineNumber: null),
  DateTime? at,
}) => runStateTransition(
  state,
  status,
  startedPlan: started == null ? null : _plan(started),
  runnerPlan: runner == null ? null : _plan(runner),
  startPending: startPending,
  reportedLine: reportedLine,
  now: _now,
  at: at,
);

void main() {
  group('every status on every state', () {
    for (final MapEntry(key: statusName, value: status) in _statuses.entries) {
      for (final MapEntry(key: stateName, value: state) in _states.entries) {
        final expected = _expected[statusName]?[stateName] ?? _nothing;

        test('$statusName on $stateName shows "$expected"', () {
          final transition = _follow(
            state,
            status,
            started: _shown,
            runner: _shown,
          );

          expect(
            transition.answersEndedRun
                ? _answered
                : transition.states.map(_nameOf).join(' '),
            expected,
          );
        });

        test('$statusName on $stateName shows only legal steps', () {
          var current = state;
          for (final next in _follow(
            state,
            status,
            started: _shown,
            runner: _shown,
          ).states) {
            expect(
              ProgramExecutionBloc.isValidTransition(current, next),
              isTrue,
              reason: '${_nameOf(current)} to ${_nameOf(next)}',
            );
            current = next;
          }
        });
      }
    }
  });

  group('a run first shown under way', () {
    test('takes the plan of the start that began it', () {
      final transition = _follow(
        _states['starting']!,
        const RunRunning(),
        started: _shown,
        at: _began,
      );

      expect(transition.states, [
        ProgramExecutionRunning(
          programFile: _shown,
          totalCommands: 3,
          commandsSent: 0,
          commandsAcknowledged: 0,
          startTime: _began,
          lastUpdate: _began,
        ),
      ]);
      final shown = transition.states.single as ProgramExecutionRunning;
      expect(shown.programLines, _lines);
      expect(shown.commandToMotionIndex, _motions);
      expect(shown.totalMotionCommands, 2);
    });

    test('is not shown while a start has returned no plan', () {
      for (final status in const [
        RunRunning(finishing: true),
        RunPaused(),
        RunToolChange(),
        RunCompleted(),
      ]) {
        expect(
          _follow(_states['starting']!, status, runner: _shown).states,
          isEmpty,
        );
      }
    });

    test('takes the runner plan with no start, and none without one', () {
      final taken = _follow(
        const ProgramExecutionIdle(),
        const RunRunning(),
        runner: _shown,
      );

      expect(
        (taken.states.single as ProgramExecutionRunning).programFile,
        same(_shown),
      );
      expect(
        _follow(const ProgramExecutionIdle(), const RunRunning()).states,
        isEmpty,
      );
    });

    test('waits for a start past the gate to show its own run', () {
      expect(
        _follow(
          const ProgramExecutionIdle(),
          const RunRunning(),
          runner: _shown,
          startPending: true,
        ).states,
        isEmpty,
      );
    });

    test('starts on the reported line when it was already going', () {
      int? cursor(LineNumberUpdate line, {DateTime? at}) =>
          (_follow(
                    const ProgramExecutionIdle(),
                    const RunRunning(),
                    runner: _shown,
                    reportedLine: line,
                    at: at,
                  ).states.single
                  as ProgramExecutionRunning)
              .currentLineIndex;

      expect(cursor(const LineNumberUpdate(lineNumber: 3)), 2);
      // Held with motion drained: the pause after the line that moved.
      expect(cursor(const LineNumberUpdate(lineNumber: 1, held: true)), 1);
      expect(cursor(const LineNumberUpdate(lineNumber: null)), isNull);
      // The run begins now, so no reported line is its own.
      expect(cursor(const LineNumberUpdate(lineNumber: 3), at: _now), isNull);
    });

    test('began now when no one knows when', () {
      final run =
          _follow(
                const ProgramExecutionIdle(),
                const RunRunning(),
                runner: _shown,
              ).states.single
              as ProgramExecutionRunning;

      expect(run.startTime, _now);
      expect(run.lastUpdate, _now);
    });
  });

  group('a run already shown', () {
    test('keeps its progress through a pause and a resume', () {
      final paused =
          _follow(_running(), const RunPaused()).states.single
              as ProgramExecutionPaused;

      expect(paused, _paused);
      expect(
        paused.streamingErrors,
        same(
          _follow(
            paused,
            const RunRunning(),
          ).states.cast<ProgramExecutionRunning>().single.streamingErrors,
        ),
      );
      expect(
        _follow(_paused, const RunRunning()).states.single,
        _running().copyWith(lastUpdate: _now),
      );
      expect(
        _follow(_toolChange, const RunRunning()).states.single,
        _running().copyWith(lastUpdate: _now),
      );
    });

    test('takes the program its runner now holds, and keeps its place', () {
      final running =
          _follow(_running(), const RunRunning(), runner: _other).states.single
              as ProgramExecutionRunning;
      final paused =
          _follow(_paused, const RunPaused(), runner: _other).states.single
              as ProgramExecutionPaused;

      expect(running.programFile, same(_other));
      expect(running.startTime, _began);
      expect(running.currentLineIndex, 1);
      expect(running.lastUpdate, _now);
      expect(paused.programFile, same(_other));
      expect(paused.startTime, _began);
      expect(paused.currentLineIndex, 1);
    });

    test('shows its feed finished once', () {
      expect(
        _follow(
          _running(streamingComplete: true),
          const RunRunning(finishing: true),
        ).states,
        isEmpty,
      );
      expect(
        _follow(_running(), const RunRunning(finishing: true)).states.single,
        _running().copyWith(streamingComplete: true, lastUpdate: _now),
      );
    });

    test('enters a tool change with its progress', () {
      expect(
        _follow(_running(), const RunToolChange()).states.single,
        _toolChange,
      );
    });
  });

  group('a run that ends', () {
    test('completes over the time since it began', () {
      expect(
        _follow(_running(), const RunCompleted()).states.single,
        ProgramExecutionCompleted(
          programFile: _shown,
          totalCommands: 3,
          streamingErrors: const [_error],
          startTime: _began,
          completionTime: _now,
          executionDuration: _elapsed,
        ),
      );
    });

    test('stops from outside where it had reached', () {
      expect(_follow(_running(), const RunStopped()).states, [
        ProgramExecutionStopping(programFile: _shown, stopTime: _now),
        ProgramExecutionStopped(
          programFile: _shown,
          elapsedTime: _elapsed,
          lineReached: 1,
          errorCount: 1,
        ),
      ]);
    });

    test('carries the fault into the drain', () {
      final aborting =
          _follow(
                _running(),
                const RunAborting(
                  faultLineIndex: 2,
                  controllerMessage: 'fault',
                ),
              ).states.single
              as ProgramExecutionAborting;

      expect(aborting, _aborting);
      expect(aborting.programLines, _lines);
      expect(aborting.commandToMotionIndex, _motions);
      expect(aborting.totalMotionCommands, 2);
    });

    test('counts an abort among its errors, at rest or after the drain', () {
      final ended = ProgramExecutionError(
        programFile: _shown,
        lineReached: 1,
        errorCount: 2,
        startTime: _began,
      );

      expect(_follow(_running(), const RunAborted()).states.single, ended);
      expect(_follow(_aborting, const RunAborted()).states.single, ended);
    });

    test('names the halt that aborted it', () {
      ProgramExecutionState abortedBy(MachineHalt halt) =>
          _follow(_running(), RunAborted(haltedBy: halt)).states.single;

      expect(
        abortedBy(MachineHalt.eStop),
        ProgramExecutionError(
          programFile: _shown,
          eStopped: true,
          lineReached: 1,
          errorCount: 2,
          startTime: _began,
        ),
      );
      expect(
        abortedBy(MachineHalt.machineOff),
        ProgramExecutionError(
          programFile: _shown,
          machineOff: true,
          lineReached: 1,
          errorCount: 2,
          startTime: _began,
        ),
      );
    });

    test('names the halt that failed it', () {
      ProgramExecutionError failedBy(MachineHalt halt, {int? alarmCode}) =>
          _follow(
                _running(),
                RunFailed(halt, alarmCode: alarmCode),
              ).states.single
              as ProgramExecutionError;

      expect(
        failedBy(MachineHalt.alarm, alarmCode: 9),
        ProgramExecutionError(
          programFile: _shown,
          alarmCode: 9,
          lineReached: 1,
          errorCount: 1,
          startTime: _began,
        ),
      );
      expect(failedBy(MachineHalt.eStop).eStopped, isTrue);
      expect(failedBy(MachineHalt.eStop).machineOff, isFalse);
      expect(failedBy(MachineHalt.machineOff).machineOff, isTrue);
      expect(failedBy(MachineHalt.machineOff).eStopped, isFalse);
    });
  });
}
