import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../../utils/recorded_sessions.dart';
import '../../utils/scripted_app.dart';

/// Tasks that may stand while the link is closed: the link's own event
/// tasks, guidance that asks for a link, a profile, or a program, findings
/// read off the program alone, and the event tasks of operations the
/// operator attempted. Every other task describes the controller, so it
/// derives from a controller fact (§spec:derived-state).
const Set<String> _tasksWithoutALink = {
  UserTaskIds.communicationDisconnected,
  UserTaskIds.communicationConnectionError,
  UserTaskIds.sessionNeedsConnection,
  UserTaskIds.sessionNeedsProfile,
  UserTaskIds.sessionNeedsActiveProfile,
  UserTaskIds.sessionNeedsFile,
  UserTaskIds.sessionNeedsFileSelection,
  UserTaskIds.validationParserError,
  UserTaskIds.validationRefusedCharacters,
  UserTaskIds.validationProgramUnreadable,
  UserTaskIds.validationImplicitState,
  UserTaskIds.programLintG92Usage,
  UserTaskIds.fileManagerInvalidGcode,
  UserTaskIds.fileManagerFileSelectionFailed,
  UserTaskIds.fileManagerOperationFailed,
  UserTaskIds.profileOperationFailed,
  UserTaskIds.programExecutionStartFailed,
  UserTaskIds.programExecutionPauseFailed,
  UserTaskIds.programExecutionResumeFailed,
  UserTaskIds.programExecutionStopFailed,
  UserTaskIds.programExecutionAborted,
  UserTaskIds.joggingDiscreteOperationFailed,
  UserTaskIds.joggingContinuousOperationFailed,
  UserTaskIds.joggingHomingFailed,
};

/// Whether the operator could route to a destination, read as the
/// workpiece setup sidebar reads it.
bool _routeAvailable(ScriptedApp app) {
  final routes = app.getIt<RouteManagementCubit>().state;
  return routes is RouteManagementLoaded &&
      routes.destinations.isNotEmpty &&
      routes.driveRefusal == null;
}

/// Whether the operator could start the selected program, read as the
/// run-job sidebar reads it.
bool _runAvailable(ScriptedApp app) =>
    app.getIt<RunJobPanelCubit>().state.canStart;

bool _homeAvailable(ScriptedApp app) =>
    HomingBloc.canHome(app.lifecycle.state, app.getIt<HomingBloc>().state);

/// Whether [state] is a run in progress.
bool _runInProgress(ProgramExecutionState state) => switch (state) {
  ProgramExecutionStarting() ||
  ProgramExecutionRunning() ||
  ProgramExecutionPaused() ||
  ProgramExecutionToolChange() ||
  ProgramExecutionAborting() ||
  ProgramExecutionStopping() => true,
  _ => false,
};

/// What the link carried when it closed.
typedef _Cut = ({ProgramExecutionState runBefore, ProgramPacing pacing});

/// The link-boundary invariants (§spec:derived-state), each a named
/// predicate over the app as the UI reads it after [_Cut]. A predicate
/// returns null when it holds, and what it saw when it does not.
final Map<String, String? Function(ScriptedApp app, _Cut cut)>
_closedLinkInvariants = {
  'the phase is disconnected': (app, _) {
    final phase = app.lifecycle.state.lifecycle.phase;
    return phase == SystemPhase.disconnected ? null : 'phase $phase';
  },
  'no task derives from a controller fact': (app, _) {
    final derived = [
      for (final task in app.tasks.getCurrentUserTasks())
        if (!_tasksWithoutALink.contains(task.id)) task.id,
    ];
    return derived.isEmpty ? null : 'tasks $derived';
  },
  'no stale-transport task stands': (app, _) =>
      app.tasks.getCurrentUserTasks().any(
        (task) => task.id == UserTaskIds.transportStale,
      )
      ? 'a stale-transport task'
      : null,
  'no controller fact shows as live': (app, _) {
    final status = app.getIt<StatusBarViewCubit>().state;
    final dro = app.getIt<DROViewCubit>().state;
    final live = [
      if (status.isOperational) 'status bar operational',
      if (status.safetyState != null) 'safety ${status.safetyState}',
      if (status.activityState != null) 'activity ${status.activityState}',
      if (status.isHomed != null) 'homed ${status.isHomed}',
      if (dro.isOperational) 'DRO operational',
      if (dro.machinePosition != null) 'position ${dro.machinePosition}',
      if (dro.feedOverride != null) 'feed override ${dro.feedOverride}',
      if (dro.spindleOverride != null)
        'spindle override ${dro.spindleOverride}',
      if (app.lifecycle.state.lifecycle.capabilities.isNotEmpty)
        'capabilities ${app.lifecycle.state.lifecycle.capabilities}',
    ];
    return live.isEmpty ? null : live.join(', ');
  },
  'no run shows as running': (app, _) => _runInProgress(app.execution.state)
      ? '${app.execution.state.runtimeType}'
      : null,
  // The sender that fed a run has no controller left to feed, and a
  // controller-paced run is derived again on connect.
  'a run the link carried ends as its pacing specifies': (app, cut) {
    if (!_runInProgress(cut.runBefore)) return null;
    final ended = app.execution.state;
    // An interrupted run is an outcome the journal holds; the run's state
    // returns to where a first connection finds it (§spec:derived-state).
    final interrupted = app.getIt<EventJournal>().state.entries.any(
      (entry) =>
          entry.event.subject == runOutcomeSubject &&
          entry.event.attention?.title == 'Run Interrupted',
    );
    return switch (cut.pacing) {
      ProgramPacing.sender when ended is! ProgramExecutionInitial =>
        'a sender-paced run ended as ${ended.runtimeType}',
      ProgramPacing.sender when !interrupted =>
        'a sender-paced run ended with no interrupted outcome',
      ProgramPacing.controller when ended is! ProgramExecutionInitial =>
        'a controller-paced run ended as ${ended.runtimeType}',
      _ => null,
    };
  },
  'no run, jog, home, or route is offered': (app, _) {
    final offered = [
      if (_runAvailable(app)) 'run',
      if (app.jogging.jogAvailable) 'jog',
      if (_homeAvailable(app)) 'home',
      if (_routeAvailable(app)) 'route',
    ];
    return offered.isEmpty ? null : 'offered ${offered.join(', ')}';
  },
  'no cached controller fact survives': (app, _) {
    final facts = app.getIt<ControllerFactCache>();
    final cached = [
      if (app.getIt<MachineConfigurationCubit>().currentConfiguration != null)
        'settings',
      if (app.getIt<FixtureTableCubit>().state.slots.isNotEmpty)
        'fixture offsets',
      if (app.getIt<MachineCoordinatesCubit>().state
          is MachineCoordinatesUpdated)
        'coordinates',
      if (facts.modalState != null) 'modal state',
      if (facts.g92Offset != null) 'G92 offset',
      if (facts.toolLengthOffset != null) 'tool length offset',
      if (facts.toolNumber != null) 'tool',
    ];
    return cached.isEmpty ? null : 'cached ${cached.join(', ')}';
  },
  'no refresh is owed': (app, _) =>
      app.lifecycle.factRefresh.offsetsFresh ? null : 'offsets owed',
};

/// Invariants no state of a recorded run breaks with the link open: the
/// recordings hold no quiet spell long enough to go stale. The staleness
/// suites under faults check that predicate's condition.
const Set<String> _unbrokenWhileTheRecordingPlays = {
  'no stale-transport task stands',
};

/// The derived state the UI reads, by name. Reconnect equivalence compares
/// these between a reconnected app and a freshly started one.
///
/// Operator-owned state that is specified to survive the link is left out:
/// the jog settings (step and feed), the profile, and the selected program.
/// So is the status bar's report rate and its level, which the performance
/// monitor measures against the wall clock over a sliding window: whether a
/// rate shows after an opening depends on how fast the test machine runs,
/// not on anything the controller reported.
Map<String, Object?> _projection(ScriptedApp app) => {
  'lifecycle': app.lifecycle.state,
  'tasks': [
    for (final task
        in app.tasks.getCurrentUserTasks().toList()
          ..sort((a, b) => a.id.compareTo(b.id)))
      '${task.id} ${task.type.name}: ${task.title} — ${task.description} '
          '${task.payload?.props} ${[for (final a in task.actions) a.props]}',
  ].join('\n'),
  'run offered': _runAvailable(app),
  'jog offered': app.jogging.jogAvailable,
  'home offered': _homeAvailable(app),
  'route offered': _routeAvailable(app),
  'execution': app.execution.state,
  'validation': app.getIt<PreRunValidationCubit>().state,
  'homing': app.getIt<HomingBloc>().state,
  'status bar': _reportedStatusBar(app.getIt<StatusBarViewCubit>().state),
  'DRO': app.getIt<DROViewCubit>().state,
  'safety': app.getIt<MachineSafetyCubit>().state,
  'settings': app.getIt<MachineConfigurationCubit>().state,
  'fixture offsets': app.getIt<FixtureTableCubit>().state,
  'coordinates': app.getIt<MachineCoordinatesCubit>().state,
  'modal state': app.getIt<ControllerFactCache>().modalState,
  'G92 offset': app.getIt<ControllerFactCache>().g92Offset,
  'tool length offset': app.getIt<ControllerFactCache>().toolLengthOffset,
  'tool': app.getIt<ControllerFactCache>().toolNumber,
  'offsets fresh': app.lifecycle.factRefresh.offsetsFresh,
};

/// The status bar's fields that come from the controller and the link,
/// without the measured report rate, as text so two readings compare by
/// value.
String _reportedStatusBar(StatusBarViewState state) => [
  state.phase,
  state.connectionErrorReason,
  state.deviceInfo,
  state.isOperational,
  state.safetyState,
  state.activityState,
  state.isHomed,
  state.pluginNames,
  state.plannerBlocksAvailable,
  state.rxBytesAvailable,
].join(', ');

/// @spec §spec:derived-state — a recorded session replays through the
/// whole application with only the link scripted. The link closes after
/// each recorded message in turn, and the message arrives once more with
/// the link closed, as a frame in flight does. Every link-boundary
/// invariant holds at that step, and a reconnect shows the state a fresh
/// connection shows.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final session in recordedSessions) {
    group('the ${session.name} session', () {
      late Map<String, Object?> fresh;
      late List<String> freshOpening;
      late Directory documents;

      setUpAll(() async {
        documents = Directory.systemTemp.createTempSync('rove-replay');
        final bench = await SessionBench.start(session, documents);
        try {
          freshOpening = await bench.open();
          await bench.selectProgram();
          fresh = _projection(bench.app);
        } finally {
          await bench.dispose();
        }
      });

      tearDownAll(() => documents.deleteSync(recursive: true));

      // The replay is a run, so a cut during it closes a link that carries
      // a run. With the link open, each invariant's predicate sees the
      // state it rules out at some step, so none holds vacuously.
      test('runs the recorded program to completion, with every invariant '
          'meaningful while the link is open', () async {
        final bench = await SessionBench.start(session, documents);
        try {
          await bench.open();
          await bench.selectProgram();
          final states = <Type>{};
          final watching = bench.app.execution.stream.listen(
            (state) => states.add(state.runtimeType),
          );
          final seen = <String>{};
          await bench.playThrough(
            bench.messages.length - 1,
            afterEach: (app, _) => seen.addAll([
              for (final MapEntry(key: name, value: holds)
                  in _closedLinkInvariants.entries)
                if (holds(app, (
                      runBefore: app.execution.state,
                      pacing: session.pacing,
                    )) !=
                    null)
                  name,
            ]),
          );
          await watching.cancel();
          expect(states, contains(ProgramExecutionRunning));
          // The run completed and returned to idle; the completion is an
          // outcome the journal holds (§spec:derived-state).
          expect(states, contains(ProgramExecutionCompleted));
          expect(bench.app.execution.state, isA<ProgramExecutionIdle>());
          expect(
            seen,
            _closedLinkInvariants.keys.toSet().difference(
              _unbrokenWhileTheRecordingPlays,
            ),
          );
        } finally {
          await bench.dispose();
        }
      });

      final steps = session.messageCount;
      for (var step = 0; step < steps; step++) {
        test('closing the link after message ${step + 1} of $steps', () async {
          final bench = await SessionBench.start(session, documents);
          try {
            await bench.open();
            await bench.selectProgram();
            await bench.playThrough(step);

            final cut = (
              runBefore: bench.app.execution.state,
              pacing: session.pacing,
            );
            bench.app.socket.cut();
            await bench.app.settle();
            // A holder that takes this frame holds a fact of a closed
            // link, and nothing on the disconnect path empties it again.
            bench.app.deliverLate(bench.messages[step].raw);
            await bench.app.settle();
            final broken = {
              for (final MapEntry(key: name, value: holds)
                  in _closedLinkInvariants.entries)
                name: ?holds(bench.app, cut),
            };
            expect(
              broken,
              isEmpty,
              reason:
                  'link-boundary invariants broken after message '
                  '${step + 1} and its late copy: ${jsonEncode(broken)}',
            );

            final opening = await bench.open();
            expect(
              opening,
              freshOpening,
              reason:
                  'the reconnect after message ${step + 1} wrote '
                  'other lines than a fresh connection',
            );
            final reconnected = _projection(bench.app);
            final differ = [
              for (final name in fresh.keys)
                if (reconnected[name] != fresh[name])
                  '$name: ${reconnected[name]} (fresh: ${fresh[name]})',
            ];
            expect(
              differ,
              isEmpty,
              reason:
                  'the reconnect after message ${step + 1} shows '
                  'other state than a fresh connection',
            );
          } finally {
            await bench.dispose();
          }
        });
      }
    });
  }

  /// @spec §spec:backend-detection — the next link gets a session of its
  /// own and reads no state a disposed session held, whichever backend
  /// held the link before. One app connects to one recorded controller,
  /// loses that link under its run, and connects to the other: it shows
  /// what an app started on the other shows, and runs its program as that
  /// app does.
  for (final first in recordedSessions) {
    for (final second in recordedSessions.where((other) => other != first)) {
      group('the ${second.name} session after the ${first.name} session, in '
          'one app', () {
        late Directory documents;

        setUp(() {
          documents = Directory.systemTemp.createTempSync('rove-replay');
        });

        tearDown(() => documents.deleteSync(recursive: true));

        /// Opens [session] in an app of its own and returns what that app
        /// shows, the lines it wrote until its program stood selected,
        /// and the lines its run wrote.
        Future<({Map<String, Object?> shown, List<String> opening, _Run run})>
        alone(RecordedSession session) async {
          final bench = await SessionBench.start(session, documents);
          try {
            final opening = await _openAndSelect(bench);
            final shown = _projection(bench.app);

            return (
              shown: shown,
              opening: opening,
              run: await _playToTheEnd(bench),
            );
          } finally {
            await bench.dispose();
          }
        }

        test('shows what a fresh app shows, and runs the program as a '
            'fresh app does', () async {
          final fresh = await alone(second);

          final before = await SessionBench.start(first, documents);
          try {
            await before.open();
            final firstBackend =
                (before.app.connection.state as CncConnected).backend;
            await before.selectProgram();
            // Far enough for the run to be under way when the link goes.
            await before.playThrough(before.messages.length ~/ 2);
            expect(
              _runInProgress(before.app.execution.state),
              isTrue,
              reason: 'the first link is cut under a run',
            );
            before.app.socket.cut();
            await before.app.settle();

            final after = before.followedBy(second);
            final opening = await _openAndSelect(after);
            expect(
              after.app.connection.state,
              isA<CncConnected>().having(
                (state) => state.backend,
                'backend',
                isNot(firstBackend),
              ),
            );
            // The program selected on the first link is the operator's
            // and outlives the link, so the app asks the new controller
            // to validate it until the operator selects another. A fresh
            // app has no such selection, and that request is left out of
            // the comparison.
            expect([
              for (final line in opening)
                if (!(line.contains('"type":"validate"') &&
                    line.contains(first.program)))
                  line,
            ], fresh.opening);
            final shown = _projection(after.app);
            final differ = [
              for (final name in fresh.shown.keys)
                if (shown[name] != fresh.shown[name])
                  '$name: ${shown[name]} (fresh: ${fresh.shown[name]})',
            ];
            expect(
              differ,
              isEmpty,
              reason:
                  'the app that held a ${first.name} link shows other '
                  'state than a fresh one',
            );

            final run = await _playToTheEnd(after);
            expect(run.states, fresh.run.states);
            expect(run.ended, fresh.run.ended);
            expect(run.written, fresh.run.written);
          } finally {
            await before.dispose();
          }
        });
      });
    }
  }
}

/// Connects [bench]'s app to its controller, has its recorded program
/// selected, and waits until the app has written all it writes for that.
/// Returns the lines it wrote, polls left out.
///
/// The wait is on what the app shows and writes, not on time: a program
/// selected on an earlier link stands until this link's is selected, and
/// the app validates each selection on the controller.
Future<List<String>> _openAndSelect(SessionBench bench) async {
  final app = bench.app;
  final from = app.socket.written.length;
  List<String> written() => [
    for (final frame in app.socket.written.skip(from))
      if (!bench.session.isPoll(frame)) _withoutCounters(frame),
  ];

  await bench.open();
  final program = bench.session.program.split('/').last;
  bool selected(ScriptedApp app) =>
      app.files.state.selectedFile?.filename == program;
  // A sender-paced controller's program is the operator's to select. A
  // controller-paced one's is derived from the program it reports open.
  if (!selected(app) && bench.session.pacing == ProgramPacing.sender) {
    await app.selectProgram(bench.session.program);
  }
  await app.waitFor(selected, 'the recorded program to be selected');

  var lines = written().length;
  for (var quietTurns = 0; quietTurns < _quietTurns;) {
    await app.settle();
    final now = written().length;
    quietTurns = now == lines ? quietTurns + 1 : 0;
    lines = now;
  }

  return written();
}

/// How many turns in a row the app writes nothing before a step takes it
/// to have finished writing.
const int _quietTurns = 5;

/// What a recorded run did in an app: the execution states it passed
/// through, the state it ended in, and the lines the app wrote, polls left
/// out.
typedef _Run = ({List<Type> states, Type ended, List<String> written});

/// Plays the rest of [bench]'s recording, the operator starting the
/// program where the recording marks the start.
Future<_Run> _playToTheEnd(SessionBench bench) async {
  final states = <Type>[];
  final watching = bench.app.execution.stream.listen((state) {
    if (states.lastOrNull != state.runtimeType) states.add(state.runtimeType);
  });
  final from = bench.app.socket.written.length;
  await bench.playThrough(bench.messages.length - 1);
  await watching.cancel();

  return (
    states: states,
    ended: bench.app.execution.state.runtimeType,
    written: [
      for (final frame in bench.app.socket.written.skip(from))
        if (!bench.session.isPoll(frame)) _withoutCounters(frame),
    ],
  );
}

/// [frame] without the numbers a bridge request counts up across
/// connections: a command's serial and a validation's request.
String _withoutCounters(String frame) => frame
    .replaceAll(RegExp(r'"serial":\s*\d+'), '"serial"')
    .replaceAll(RegExp(r'"request_id":\s*"\d+"'), '"request_id"');
