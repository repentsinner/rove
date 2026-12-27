import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_domain/testing.dart';
import 'package:test/test.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class _MockProgramUploadClient extends Mock implements ProgramUploadClient {}

/// A wait the runner scheduled, which the test ends by hand.
class _HeldWait {
  _HeldWait(this._callback);

  final void Function() _callback;
  bool isActive = true;

  /// The delay passes, unless the runner cancelled the wait first.
  void fire() {
    if (!isActive) return;
    isActive = false;
    _callback();
  }

  void cancel() => isActive = false;
}

/// @spec §spec:execution-pacing — the status of a controller-paced run is
/// a projection of what the controller reports, not of what was asked of
/// it.
/// @spec §spec:linuxcnc-program-execution — a run is complete only when
/// the interpreter read the program to its end.
void main() {
  const uploadedPath = '/programs/part.nc';
  const foreignPath = '/nc_files/other.nc';
  const idle = ActivityIdle();
  const executing = ActivityExecuting(context: ExecutionContext.program);
  const holding = ActivityHolding(phase: HoldPhase.complete);
  const alarm = SafetyAlarm(code: 9);
  const eStop = SafetyEStop(recovery: EStopRecovery.reset);
  const off = SafetySleep();

  // Three lines of code, then the blank a final newline leaves.
  final file = GCodeFile(filename: 'part.nc', content: 'G0 X1\nG1 X2\nM2\n');
  const lastLine = 3;

  late _MockCommunicationRepository repository;
  late FakeConnectionStateProvider link;
  late StreamController<LoadedProgramUpdate> loadedProgram;
  late StreamController<int?> readLine;
  late StreamController<LineNumberUpdate> executingLine;
  late StreamController<ErrorUpdate> errors;
  late GCodeFile? selected;
  late List<_HeldWait> timers;
  late List<RunStatus> seen;
  late ControllerPacedProgramRunner runner;

  /// The controller sends a snapshot: the program it has open with the
  /// activity it shows, which the caller then carries to the runner. With
  /// no [activity] the snapshot shows the machine idle, and the caller
  /// carries nothing yet.
  void reports({String path = uploadedPath, ActivityState? activity}) {
    loadedProgram.add(
      LoadedProgramUpdate(path: path, activity: activity ?? idle),
    );
    if (activity != null) runner.observeActivity(activity);
  }

  /// The controller drains an error, as its interpreter does at a fault.
  void drainsError([String description = 'no tool']) => errors.add(
    ErrorUpdate(errorCode: 0, name: 'error', description: description),
  );

  /// The controller reports the line its motion is on, or none.
  void executes(int? line) =>
      executingLine.add(LineNumberUpdate(lineNumber: line));

  /// The line the run in progress has read up to, as the abort a drained
  /// error begins reports it.
  int? readFrontier() {
    drainsError();
    return (runner.status as RunAborting).faultLineIndex;
  }

  /// Starts [file] and has the controller report it executing.
  Future<void> running() async {
    await runner.start(file);
    reports(activity: executing);
  }

  void reconnect() => link
    ..emit(const CncDisconnected())
    ..emit(
      const CncConnected(
        url: 'ws://other.test',
        machineStatus: MachineStatus.idle,
        backend: ControllerBackend.grblHal,
      ),
    );

  setUpAll(() => registerFallbackValue(const ProgramRunCommand()));

  setUp(() {
    repository = _MockCommunicationRepository();
    when(() => repository.sendCommand(any())).thenAnswer((_) async => true);
    final uploadClient = _MockProgramUploadClient();
    when(() => uploadClient.upload(any(), any())).thenAnswer(
      (_) async => UploadedProgram(
        controllerPath: uploadedPath,
        sha256: '',
        size: file.content.length,
      ),
    );
    link = FakeConnectionStateProvider.opened();
    loadedProgram = StreamController.broadcast(sync: true);
    readLine = StreamController.broadcast(sync: true);
    executingLine = StreamController.broadcast(sync: true);
    errors = StreamController.broadcast(sync: true);
    selected = null;
    timers = [];
    seen = [];
    runner = ControllerPacedProgramRunner(
      communicationRepository: repository,
      uploadClient: uploadClient,
      readLinkGeneration: () => link.openLinkGeneration,
      loadedProgram: loadedProgram.stream,
      interpreterReadLine: readLine.stream,
      executingLine: executingLine.stream,
      controllerErrors: errors.stream,
      readSelectedProgram: () => selected,
      schedule: (delay, callback) {
        final wait = _HeldWait(callback);
        timers.add(wait);
        return wait.cancel;
      },
    );
    runner.statusChanges.listen(seen.add);
  });

  tearDown(() async {
    runner.dispose();
    await loadedProgram.close();
    await readLine.close();
    await executingLine.close();
    await errors.close();
    await link.close();
  });

  group('start confirmation', () {
    test('an accepted start is starting, not running', () async {
      await runner.start(file);

      expect(runner.status, const RunStarting());
    });

    test('idle reports leave the start waiting', () async {
      await runner.start(file);

      reports(activity: idle);

      expect(runner.status, const RunStarting());
    });

    test('the interpreter executing confirms the start', () async {
      await runner.start(file);

      reports(activity: executing);

      expect(runner.status, const RunRunning());
      expect(runner.plan!.program, same(file));
    });

    test('a confirmed start keeps the plan the start made, and plans the '
        'program once', () async {
      final started = (await runner.start(file)).value;

      reports(activity: executing);

      expect(runner.plan, same(started));
    });

    test('a start the controller holds at once is paused', () async {
      await runner.start(file);

      reports(activity: holding);

      expect(runner.status, const RunPaused());
    });

    test('a window that closes on an idle interpreter refuses the '
        'start', () async {
      await runner.start(file);
      reports(activity: idle);

      timers.single.fire();

      expect(runner.status, isA<RunStartRefused>());
      expect(
        (runner.status as RunStartRefused).message,
        contains('did not begin the program'),
      );
    });

    test('a confirmed start closes its window', () async {
      await running();

      timers.single.fire();

      expect(runner.status, const RunRunning());
      expect(timers.single.isActive, isFalse);
    });

    test('a snapshot that shows the program executing confirms the start '
        'and closes its window, before the caller carries its '
        'activity', () async {
      await runner.start(file);

      loadedProgram.add(
        const LoadedProgramUpdate(path: uploadedPath, activity: executing),
      );

      expect(runner.status, const RunRunning());
      expect(timers.single.isActive, isFalse);
    });

    test('a stop closes the window of a start not yet confirmed', () async {
      await runner.start(file);

      await runner.stop();
      timers.single.fire();

      expect(runner.status, const RunNotRunning());
    });

    test('a program closing under a start not yet confirmed ends '
        'nothing', () async {
      await runner.start(file);
      reports(activity: idle);

      reports(path: '');

      expect(runner.status, const RunStarting());
    });

    test('a failed start leaves no run', () async {
      when(() => repository.sendCommand(any())).thenAnswer((_) async => false);

      final result = await runner.start(file);

      expect(result.isFailure, isTrue);
      expect(runner.status, const RunNotRunning());
      expect(timers, isEmpty);
    });
  });

  // The close is read once the events queued by dispose have run, not
  // awaited: a stream left open would hold the test to its timeout.
  test('a disposed runner closes its status stream', () async {
    var closed = false;
    runner.statusChanges.listen(null, onDone: () => closed = true);

    runner.dispose();
    await pumpEventQueue();

    expect(closed, isTrue);
  });

  group('a run found in progress', () {
    test('is taken up as running with no start', () {
      selected = file.copyWith(controllerPath: foreignPath);

      reports(path: foreignPath, activity: executing);

      expect(runner.status, const RunRunning());
      expect(runner.plan!.program, same(selected));
      verifyNever(() => repository.sendCommand(any()));
    });

    test('is taken up as paused when the controller holds it', () {
      reports(path: foreignPath, activity: holding);

      expect(runner.status, const RunPaused());
    });

    // The activity alone is not a run: the snapshot that first shows the
    // program open is judged on the activity it shows with it.
    test('is taken up when the snapshot that first shows its program '
        'shows it executing', () {
      runner.observeActivity(executing);
      expect(runner.status, const RunNotRunning());

      loadedProgram.add(
        const LoadedProgramUpdate(path: foreignPath, activity: executing),
      );

      expect(runner.status, const RunRunning());
    });

    test('is not taken up from a program reported while the controller '
        'shows no activity', () {
      reports(path: foreignPath);

      expect(runner.status, const RunNotRunning());
    });

    test('shows a name and no lines when the app holds no bytes for '
        'it', () {
      // The selection was fetched from another path.
      selected = file.copyWith(controllerPath: '/nc_files/unrelated.nc');

      reports(path: foreignPath, activity: executing);

      final plan = runner.plan!;
      expect(plan.program.filename, 'other.nc');
      expect(plan.programLines, isEmpty);
      expect(plan.totalCommands, 0);
    });

    test('holds its plan from the snapshot that shows it, before the '
        'caller carries the activity', () {
      loadedProgram.add(
        const LoadedProgramUpdate(path: foreignPath, activity: executing),
      );

      expect(runner.status, const RunRunning());
      expect(runner.plan!.program.filename, 'other.nc');
    });

    test('takes its lines once the app holds its bytes, on the next '
        'report', () {
      reports(path: foreignPath, activity: executing);
      seen.clear();

      selected = file.copyWith(controllerPath: foreignPath);
      reports(path: foreignPath, activity: executing);

      expect(runner.plan!.program, same(selected));
      expect(runner.plan!.programLines, hasLength(4));
      // The status stands, and is emitted for the plan that changed.
      expect(seen, [const RunRunning()]);
    });

    test('keeps one plan while nothing it was derived from changes', () {
      reports(path: foreignPath, activity: executing);
      final plan = runner.plan;

      reports(path: foreignPath, activity: executing);

      expect(runner.plan, same(plan));
    });

    test('is not taken up with no program open', () {
      runner.observeActivity(executing);

      expect(runner.status, const RunNotRunning());
    });

    test('is not taken up once the controller reports its program '
        'closed', () {
      reports(path: foreignPath);
      reports(path: '');

      runner.observeActivity(executing);

      expect(runner.status, const RunNotRunning());
    });

    test('is not taken up from a program reported with no link open', () {
      link.emit(const CncDisconnected());
      reports(path: foreignPath);
      link.emit(
        const CncConnected(
          url: 'ws://other.test',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );

      runner.observeActivity(executing);

      expect(runner.status, const RunNotRunning());
    });

    test('is not taken up from an MDI command', () {
      reports(
        path: foreignPath,
        activity: const ActivityExecuting(context: ExecutionContext.mdi),
      );

      expect(runner.status, const RunNotRunning());
    });

    test('is not taken up from the program a closed link reported', () {
      reports(path: foreignPath);
      reconnect();

      runner.observeActivity(executing);

      expect(runner.status, const RunNotRunning());
    });

    test('seeds no read frontier from a report of no line', () {
      readLine
        ..add(2)
        ..add(0);

      reports(path: foreignPath, activity: executing);

      expect(readFrontier(), isNull);
    });

    test('seeds no read frontier from a line below the first', () {
      readLine.add(-1);

      reports(path: foreignPath, activity: executing);

      expect(readFrontier(), isNull);
    });

    test('seeds its read frontier from the line last reported', () {
      readLine.add(2);

      reports(path: foreignPath, activity: executing);

      expect(readFrontier(), 1);
    });
  });

  group('a run in progress', () {
    test('follows a hold and a release the controller reports', () async {
      await running();

      runner.observeActivity(holding);
      expect(runner.status, const RunPaused());

      runner.observeActivity(executing);
      expect(runner.status, const RunRunning());
    });

    test('ends as stopped when its program closes on an open link', () async {
      await running();

      reports(path: '');

      expect(runner.status, const RunStopped());
    });

    test('is not taken up again while a stop is in flight', () async {
      await running();

      await runner.stop();
      reports(activity: executing);
      expect(runner.status, const RunNotRunning());

      // At rest the stop is over, and a later run is a run again.
      reports(activity: idle);
      reports(activity: executing);
      expect(runner.status, const RunRunning());
    });

    test('is not ended by a closed link reporting no program', () async {
      await running();
      link.emit(const CncDisconnected());

      reports(path: '');

      // A closed link is the caller's to judge.
      expect(runner.status, const RunRunning());
    });

    // The controller goes on reporting its open program after an e-stop,
    // with the machine at rest. The last activity of a machine in order
    // was the program executing.
    test('is not taken up again from its program once an e-stop ended it '
        'and the machine rests', () async {
      await running();

      runner
        ..observeMachine(safety: eStop, activity: idle)
        ..runEnded();
      reports();

      expect(runner.status, const RunNotRunning());
    });

    // A snapshot's program report reaches the runner before the caller
    // carries the same snapshot's activity to it. The report is judged
    // against the activity the snapshot itself shows, so the activity of
    // the report before, which showed the program still executing, cannot
    // take up the run the e-stop ended.
    test('is not taken up again from the snapshot after the e-stop that '
        'ended it, once that snapshot shows the machine at rest', () async {
      await running();
      runner
        ..observeMachine(safety: eStop, activity: executing)
        ..runEnded();
      seen.clear();

      reports(activity: idle);

      expect(seen, isNot(contains(const RunRunning())));
      expect(runner.status, isNot(const RunRunning()));
    });

    // The program report is judged against the activity of its own
    // snapshot, whatever the safety state that snapshot came with.
    test('is taken up from its program when a halted machine reports it '
        'executing', () {
      runner.observeMachine(safety: alarm, activity: executing);
      expect(runner.status, const RunNotRunning());

      loadedProgram.add(
        const LoadedProgramUpdate(path: foreignPath, activity: executing),
      );

      expect(runner.status, const RunRunning());
    });

    test('keeps the furthest line the controller read', () async {
      await running();

      readLine
        ..add(3)
        ..add(2)
        ..add(0);

      expect(readFrontier(), 2);
    });
  });

  group('the end of a run', () {
    test('idle after the last line was read completes it', () async {
      await running();
      readLine.add(lastLine);

      reports(activity: idle);

      expect(runner.status, const RunCompleted());
    });

    test('idle short of the last line is an abort at the line '
        'read', () async {
      await running();
      readLine.add(2);

      reports(activity: idle);

      expect(runner.status, const RunAborted(faultLineIndex: 1));
    });

    test('idle with no line read is an abort', () async {
      await running();

      reports(activity: idle);

      expect(runner.status, const RunAborted());
    });

    test('idle ends a run with no bytes as complete', () {
      reports(path: foreignPath, activity: executing);

      reports(path: foreignPath, activity: idle);

      expect(runner.status, const RunCompleted());
    });

    test('a drained error aborts the run while its motion drains', () async {
      await running();
      readLine.add(2);

      errors.add(
        const ErrorUpdate(errorCode: 0, name: 'error', description: 'no tool'),
      );

      expect(
        runner.status,
        const RunAborting(faultLineIndex: 1, controllerMessage: 'no tool'),
      );
    });

    test('an aborting run ends at rest with its fault', () async {
      await running();
      readLine.add(2);
      errors.add(
        const ErrorUpdate(errorCode: 0, name: 'error', description: 'no tool'),
      );

      reports(activity: executing);
      expect(runner.status, isA<RunAborting>());

      reports(activity: idle);
      expect(
        runner.status,
        const RunAborted(faultLineIndex: 1, controllerMessage: 'no tool'),
      );
    });

    // Only a program the interpreter is reading can fault it.
    test('a drained error under a held run aborts nothing', () async {
      await running();
      runner.observeActivity(holding);

      drainsError();

      expect(runner.status, const RunPaused());
    });

    test('a drained error at a tool change aborts nothing', () async {
      await running();
      runner.observeActivity(const ActivityToolChanging());

      drainsError();

      expect(runner.status, const RunToolChange());
    });

    test('a second drained error keeps the fault the abort began '
        'on', () async {
      await running();
      readLine.add(2);
      drainsError();
      readLine.add(3);

      drainsError('later');

      expect(
        runner.status,
        const RunAborting(faultLineIndex: 1, controllerMessage: 'no tool'),
      );
    });

    test('a drained error with no run aborts nothing', () {
      drainsError();

      expect(runner.status, const RunNotRunning());
      expect(seen, isEmpty);
    });

    test('a start the controller confirmed is not refused when its window '
        'would have closed', () async {
      await runner.start(file);
      final window = timers.single;
      reports(activity: executing);

      // The window is closed, and its callback is no longer due. Were it
      // to run all the same, the run it finds is not waiting on it.
      window
        ..isActive = true
        ..fire();

      expect(runner.status, const RunRunning());
    });

    // The program is judged against its last line on every report, and
    // the line is found once for each plan.
    test('a run that takes the bytes of its program is judged against '
        'their last line', () {
      // Shown first with no bytes, when any idle would complete it.
      reports(path: foreignPath, activity: executing);
      selected = file.copyWith(controllerPath: foreignPath);
      reports(path: foreignPath, activity: executing);
      readLine.add(2);

      reports(path: foreignPath, activity: idle);

      expect(runner.status, const RunAborted(faultLineIndex: 1));
    });

    /// @spec §spec:simulator-journeys — LinuxCNC reads a short file to its
    /// end, and reports that it has no program end, before a status shows
    /// the interpreter executing.
    group('an error drained before the start is confirmed', () {
      test('aborts the run once the interpreter is seen executing', () async {
        await runner.start(file);
        drainsError('no program end');
        readLine.add(lastLine);

        reports(activity: executing);
        expect(
          runner.status,
          const RunAborting(
            faultLineIndex: lastLine - 1,
            controllerMessage: 'no program end',
          ),
        );

        reports(activity: idle);
        expect(
          runner.status,
          const RunAborted(
            faultLineIndex: lastLine - 1,
            controllerMessage: 'no program end',
          ),
        );
      });

      test('keeps the first of several', () async {
        await runner.start(file);
        drainsError('first');
        drainsError('second');

        reports(activity: executing);

        expect(runner.status, const RunAborting(controllerMessage: 'first'));
      });

      test('is why a start that never begins is refused', () async {
        await runner.start(file);
        drainsError('no program end');

        timers.single.fire();

        expect(runner.status, const RunStartRefused('no program end'));
      });

      test('aborts a run taken up in the next snapshot', () {
        reports(activity: idle);
        drainsError('no program end');

        reports(activity: executing);

        expect(
          runner.status,
          const RunAborting(controllerMessage: 'no program end'),
        );
      });

      test('is no fault of a run that begins later', () {
        drainsError();
        reports(activity: idle);

        reports(activity: executing);

        expect(runner.status, const RunRunning());
      });

      test('is no fault of a run on the next link', () {
        drainsError();
        reconnect();

        reports(activity: executing);

        expect(runner.status, const RunRunning());
      });

      test('is not held against a later start', () async {
        await runner.start(file);
        drainsError('no program end');
        timers.single.fire();
        runner.runEnded();

        await running();

        expect(runner.status, const RunRunning());
      });

      test('does not abort a run the controller holds at once', () async {
        await runner.start(file);
        drainsError();

        reports(activity: holding);

        expect(runner.status, const RunPaused());
      });
    });

    /// @spec §spec:simulator-journeys — LinuxCNC keeps the line of the last
    /// move at the end of a program, and drops it on an abort.
    group('idle after the last line was read', () {
      test('stops the run when the controller dropped its line', () async {
        await running();
        executes(2);
        readLine.add(lastLine);
        executes(null);

        reports(activity: idle);

        expect(runner.status, const RunStopped());
      });

      test('completes the run when its line stands', () async {
        await running();
        executes(2);
        readLine.add(lastLine);

        reports(activity: idle);

        expect(runner.status, const RunCompleted());
      });

      test('completes a run that moved nothing', () async {
        await running();
        executes(null);
        readLine.add(lastLine);

        reports(activity: idle);

        expect(runner.status, const RunCompleted());
      });

      test('completes a run that moved nothing after one that moved, whose '
          'line the controller drops as the run begins', () async {
        await runner.start(file);
        executes(2);
        executes(null);
        reports(activity: executing);
        executes(null);
        readLine.add(lastLine);

        reports(activity: idle);

        expect(runner.status, const RunCompleted());
      });

      test('judges a run by its own line, not the last run\'s', () async {
        await running();
        executes(2);
        readLine.add(lastLine);
        reports(activity: idle);
        runner.runEnded();

        await running();
        executes(null);
        readLine.add(lastLine);
        reports(activity: idle);

        expect(runner.status, const RunCompleted());
      });

      test('completes a run whose line came back', () async {
        await running();
        executes(2);
        executes(null);
        executes(3);
        readLine.add(lastLine);

        reports(activity: idle);

        expect(runner.status, const RunCompleted());
      });
    });

    test('a drained error with no run running aborts nothing', () async {
      await runner.start(file);

      errors.add(
        const ErrorUpdate(errorCode: 0, name: 'error', description: 'no tool'),
      );

      expect(runner.status, const RunStarting());
    });

    test('a completed run has no plan', () async {
      await running();
      readLine.add(lastLine);
      reports(activity: idle);

      expect(runner.plan, isNull);
    });

    test('a run after a completed one starts with no frontier', () async {
      await running();
      readLine.add(lastLine);
      reports(activity: idle);
      runner.runEnded();
      readLine.add(0);

      await running();

      expect(readFrontier(), isNull);
    });
  });

  /// @spec §spec:jogging — a controller-paced run holds no line in the
  /// receive buffer, so it excludes no jog. Its controller refuses one
  /// while it runs.
  test('a run excludes no jog in any phase', () async {
    await runner.start(file);
    expect(runner.status, const RunStarting());
    expect(runner.excludesJog, isFalse);

    reports(activity: executing);
    expect(runner.excludesJog, isFalse);

    runner.observeActivity(holding);
    expect(runner.excludesJog, isFalse);

    runner.observeActivity(const ActivityToolChanging());
    expect(runner.excludesJog, isFalse);
  });

  /// @spec §spec:derived-state — a controller-paced run clears when its
  /// link closes, and is derived again from the controller on connect.
  group('a closed link', () {
    test('clears a running run', () async {
      await running();

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
      expect(runner.plan, isNull);
    });

    test('clears a paused run', () async {
      await running();
      runner.observeActivity(holding);

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
    });

    test('clears a start not yet confirmed, and closes its '
        'window', () async {
      await runner.start(file);

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
      expect(timers.single.isActive, isFalse);
    });

    test('clears an abort that is draining', () async {
      await running();
      drainsError();

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
    });

    test('clears the outcome of a run that had ended', () async {
      await running();
      reports(activity: idle);
      expect(runner.status, isA<RunAborted>());

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
    });

    test('with no run changes nothing', () {
      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
      expect(seen, isEmpty);
    });

    test('leaves a run to be taken up again on the next link', () async {
      await running();
      runner.linkClosed();
      reconnect();

      reports(activity: executing);

      expect(runner.status, const RunRunning());
    });
  });

  /// @spec §spec:program-execution — a halt of the machine ends the run.
  /// @spec §spec:linuxcnc-program-execution — an e-stop under a program
  /// the controller was running ends it as an abort, with the line read.
  group('a halt of the machine', () {
    test('an alarm ends a running run as failed, with its code', () async {
      await running();

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
      expect(runner.plan, isNull);
    });

    test('an alarm ends a paused run as failed', () async {
      await running();
      runner.observeActivity(holding);

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
    });

    test('an alarm ends a run at a tool change as failed', () async {
      await running();
      runner.observeActivity(const ActivityToolChanging());

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
    });

    test('an alarm leaves a start not yet confirmed waiting', () async {
      await runner.start(file);

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunStarting());
      expect(timers.single.isActive, isTrue);
    });

    test('an e-stop ends a start not yet confirmed as failed, and closes '
        'its window', () async {
      await runner.start(file);

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.eStop));
      expect(timers.single.isActive, isFalse);
    });

    test('an e-stop ends a running run as an abort at the line '
        'read', () async {
      await running();
      readLine.add(2);

      runner.observeMachine(safety: eStop, activity: idle);

      expect(
        runner.status,
        const RunAborted(faultLineIndex: 1, haltedBy: MachineHalt.eStop),
      );
    });

    // The idle of an e-stopped machine reads as the program finishing.
    test('an e-stop after the last line was read is an abort, not a '
        'completed run', () async {
      await running();
      readLine.add(lastLine);

      runner.observeMachine(safety: eStop, activity: idle);

      expect(
        runner.status,
        const RunAborted(
          faultLineIndex: lastLine - 1,
          haltedBy: MachineHalt.eStop,
        ),
      );
    });

    test('an e-stop ends a paused run as an abort, with no line '
        'read', () async {
      await running();
      readLine.add(2);
      runner.observeActivity(holding);

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.status, const RunAborted(haltedBy: MachineHalt.eStop));
    });

    test('an e-stop ends a run at a tool change as an abort, with no line '
        'read', () async {
      await running();
      readLine.add(2);
      runner.observeActivity(const ActivityToolChanging());

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.status, const RunAborted(haltedBy: MachineHalt.eStop));
    });

    test('an e-stop ends an abort that is draining, with the fault it '
        'began on', () async {
      await running();
      readLine.add(2);
      drainsError();

      runner.observeMachine(safety: eStop, activity: executing);

      expect(
        runner.status,
        const RunAborted(faultLineIndex: 1, controllerMessage: 'no tool'),
      );
    });

    test('an alarm leaves an abort that is draining to finish at '
        'rest', () async {
      await running();
      drainsError();

      runner.observeMachine(safety: alarm, activity: executing);
      expect(runner.status, isA<RunAborting>());

      // The idle of a machine in alarm is not the drain's end.
      runner.observeMachine(safety: alarm, activity: idle);
      expect(runner.status, isA<RunAborting>());

      runner.observeActivity(idle);
      expect(runner.status, isA<RunAborted>());
    });

    test('a halt with no run changes nothing', () {
      runner
        ..observeMachine(safety: alarm, activity: idle)
        ..observeMachine(safety: eStop, activity: idle)
        ..observeMachine(safety: off, activity: idle);

      expect(runner.status, const RunNotRunning());
      expect(seen, isEmpty);
      expect(timers, isEmpty);
    });

    test('the idle of a halted machine does not release a stop in '
        'flight', () async {
      await running();
      await runner.stop();

      runner.observeMachine(safety: alarm, activity: idle);
      reports(activity: executing);

      expect(runner.status, const RunNotRunning());
    });

    group('the machine turning off', () {
      /// The wait the machine off opened, apart from the start's window.
      _HeldWait settleWait() => timers.last;

      test('leaves the run in progress while an e-stop may follow', () async {
        await running();
        final before = timers.length;

        runner.observeMachine(safety: off, activity: idle);

        expect(runner.status, const RunRunning());
        expect(timers, hasLength(before + 1));
        expect(settleWait().isActive, isTrue);
      });

      test('ends the run as an abort once the wait is over', () async {
        await running();
        readLine.add(2);
        runner.observeMachine(safety: off, activity: idle);

        settleWait().fire();

        expect(
          runner.status,
          const RunAborted(faultLineIndex: 1, haltedBy: MachineHalt.machineOff),
        );
      });

      test('ends the run on the e-stop that follows it', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.observeMachine(safety: eStop, activity: idle);

        expect(runner.status, const RunAborted(haltedBy: MachineHalt.eStop));
        expect(settleWait().isActive, isFalse);
      });

      test('ends nothing when the machine comes back on in time', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.observeActivity(executing);

        expect(settleWait().isActive, isFalse);
        expect(runner.status, const RunRunning());
      });

      test('a disposed runner closes the wait', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.dispose();

        expect(settleWait().isActive, isFalse);
      });

      // The wait belongs to the run it was opened under.
      test('its wait does not outlast a closed link', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.linkClosed();

        expect(settleWait().isActive, isFalse);
      });

      test('its wait does not outlast a run that ended, nor reach the run '
          'taken up next', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);
        final opened = settleWait();

        runner.runEnded();
        expect(opened.isActive, isFalse);

        reports(activity: executing);
        expect(runner.status, const RunRunning());
        opened.fire();
        expect(runner.status, const RunRunning());
      });
    });
  });
}
