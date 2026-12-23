import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/continuous_jog_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/movement_repository_impl.dart';

import '../../utils/real_run_stack.dart';
import '../../utils/test_mocks.dart';

/// A program that stops for a tool change with lines after the change
/// already fed, so the controller holds them unread.
const _program = 'G1 X1 F500\nM6 T2\nG1 X2\nG1 X3';

/// Lines of [_program] up to and including the tool change. The controller
/// answers these before it stops reading.
const _answeredBeforeToolChange = 2;

/// A program whose last line is the tool change, so the controller holds
/// nothing of it once that line is answered.
const _programEndingAtToolChange = 'G1 X1 F500\nM6 T2';

const _travel = 300.0;
const _maxRate = 1000.0;

/// The `$341` value Rove reads as a manual tool change, the one mode in
/// which an operator would jog while the controller waits for the tool.
const _manualToolChange = '1';

const _executing = ActivityExecuting(context: ExecutionContext.program);

class _MockContinuousJogUseCase extends Mock implements ContinuousJogUseCase {}

MachineConfigurationCubit _manualToolChangeConfiguration() {
  final configuration = MockMachineConfigurationCubit();
  // A fixed configuration: its state never changes, so it emits nothing.
  when(() => configuration.stream).thenAnswer((_) => const Stream.empty());
  when(() => configuration.state).thenReturn(
    MachineConfigurationUpdated(
      configuration: MachineConfiguration(
        settings: {
          341: const ConfigurationEntry(index: 341, value: _manualToolChange),
          for (final axis in [0, 1, 2]) ...{
            110 + axis: ConfigurationEntry(
              index: 110 + axis,
              value: '$_maxRate',
            ),
            130 + axis: ConfigurationEntry(
              index: 130 + axis,
              value: '$_travel',
            ),
          },
        },
      ),
      definition: MachineDefinition(
        axisMaxRates: {Axis.x: _maxRate, Axis.y: _maxRate, Axis.z: _maxRate},
      ),
    ),
  );

  return configuration;
}

/// The jog controls follow the run that shares their link
/// (§spec:jogging, §spec:program-execution). grblHAL discards its whole
/// receive buffer at a jog cancel and acknowledges none of it, so a jog
/// cancel sent while a sender-paced run has lines in that buffer loses
/// program lines. The jogging bloc, the hold-jog use case, the movement
/// repository, the run stack, and the message plane are the real
/// components (see [ScriptedRun]).
void main() {
  setUpAll(() {
    ScriptedRun.registerFallbacks();
    registerFallbackValue(
      WorkEnvelope(
        bounds: BoundingBox.fromCoordinates(
          minX: -_travel,
          maxX: 0,
          minY: -_travel,
          maxY: 0,
          minZ: -_travel,
          maxZ: 0,
        ),
      ),
    );
  });

  JoggingBloc joggingOn(ScriptedRun run, MachineConfigurationCubit config) {
    final movement = MovementRepositoryImpl(run.communication);
    final coordinates = MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(-150, -150, -40),
        machinePosition: Point.xyz(-150, -150, -40),
      ),
    );
    return JoggingBloc(
      discreteJogUseCase: DiscreteJogUseCase(movementRepository: movement),
      continuousJogUseCase: _MockContinuousJogUseCase(),
      holdJogUseCase: HoldJogUseCase(movementRepository: movement),
      systemLifecycleCubit: run.stack.lifecycle,
      configurationCubit: config,
      machineCoordinatesCubit: coordinates,
      eventJournal: run.stack.journal,
      programExecutionBloc: run.stack.bloc,
      jogActivity: run.stack.jogActivity,
    );
  }

  const holdX = HoldJogStarted(
    axis: Axis.x,
    direction: JogDirection.negative,
    percent: 0.5,
  );

  Iterable<MachineCommand> jogTraffic(ScriptedRun run) => run.sent.where(
    (command) => command is ContinuousJogCommand || command is JogCancelCommand,
  );

  /// Connects with the jogging bloc ready, and hands [body] the run, the
  /// bloc, and the controller configuration.
  void onIdleMachine(void Function(ScriptedRun run, JoggingBloc jogging) body) {
    final config = _manualToolChangeConfiguration();
    ScriptedRun.run(
      backend: ControllerBackend.grblHal,
      program: _program,
      configuration: config,
      (run) {
        final jogging = joggingOn(run, config);
        run.connect();
        run.elapse(Duration.zero);
        body(run, jogging);
        unawaited(jogging.close());
      },
    );
  }

  /// @spec §spec:jogging — a jog does not start while a sender-paced run
  /// exists, from the moment its start passes the gate
  test('a hold jog requested while the start awaits its program is refused, '
      'and the run feeds', () {
    onIdleMachine((run, jogging) {
      run.stack.bloc.add(const ProgramExecutionStartRequested());
      jogging.add(holdX);
      run.elapse(Duration.zero);

      expect(run.state, isA<ProgramExecutionRunning>());
      expect(jogTraffic(run), isEmpty);
      expect(run.fedLines, isNotEmpty);
    });
  });

  test('a hold jog requested just after the run shows running, with no line '
      'answered and the machine still reported idle, is refused', () {
    onIdleMachine((run, jogging) {
      run.request(const ProgramExecutionStartRequested());
      expect(run.state, isA<ProgramExecutionRunning>());

      jogging.add(holdX);
      run.elapse(Duration.zero);

      expect(run.sent.whereType<ContinuousJogCommand>(), isEmpty);
      expect(
        run.hasTask(UserTaskIds.joggingDiscreteOperationFailed),
        isTrue,
        reason: 'a refused jog is reported',
      );
    });
  });

  /// @spec §spec:jogging — a jog is active until the controller shows the
  /// machine at rest after it
  test('a discrete jog keeps a start refused after its line is answered, '
      'until a report shows the machine at rest', () {
    onIdleMachine((run, jogging) {
      jogging.add(
        JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(-1)),
      );
      run.elapse(Duration.zero);
      expect(run.sent.whereType<DiscreteJogCommand>(), hasLength(1));
      expect(jogging.state, isA<JoggingActive>());

      // Answered, and no report since: the controller last said idle.
      run.acknowledge();
      run.request(const ProgramExecutionStartRequested());
      expect(run.state, isNot(isA<ProgramExecutionRunning>()));
      expect(run.fedLines, isEmpty);

      run
        ..controllerSends('<Jog|MPos:-1,0,0|Bf:35,128>')
        ..controllerSends('<Idle|MPos:-1,0,0|Bf:35,128>');
      expect(jogging.state, isA<JoggingReady>());
      run.request(const ProgramExecutionStartRequested());
      expect(run.state, isA<ProgramExecutionRunning>());
    });
  });

  /// Runs [program] to its tool change with the first [answered] lines
  /// answered, holds a jog and lets go, and hands [check] the run and the
  /// jogging bloc.
  void holdJogAtToolChange({
    required String program,
    required int answered,
    required void Function(ScriptedRun run, JoggingBloc jogging) check,
  }) {
    final config = _manualToolChangeConfiguration();
    ScriptedRun.run(
      backend: ControllerBackend.grblHal,
      program: program,
      configuration: config,
      (run) {
        final jogging = joggingOn(run, config);
        run.connect();
        run
          ..elapse(Duration.zero)
          ..request(const ProgramExecutionStartRequested())
          ..report(_executing);
        expect(run.fedLines, hasLength(program.split('\n').length));
        for (var i = 0; i < answered; i++) {
          run.acknowledge();
        }
        run.report(const ActivityToolChanging());
        expect(run.state, isA<ProgramExecutionToolChange>());

        jogging.add(holdX);
        run.elapse(Duration.zero);
        jogging.add(const JoggingStopRequested());
        run.elapse(Duration.zero);

        check(run, jogging);
        unawaited(jogging.close());
      },
    );
  }

  /// @spec §spec:jogging — a program does not start while a jog is active
  test('a start requested while a hold jog moves the machine is refused, '
      'and the release still cancels the jog', () {
    final config = _manualToolChangeConfiguration();
    ScriptedRun.run(
      backend: ControllerBackend.grblHal,
      program: _program,
      configuration: config,
      (run) {
        final jogging = joggingOn(run, config);
        run.connect();
        run.elapse(Duration.zero);

        jogging.add(holdX);
        run.elapse(Duration.zero);
        expect(jogging.state, isA<JoggingActive>());

        // No report has shown the jog yet: the controller last said idle.
        run.request(const ProgramExecutionStartRequested());
        expect(run.state, isNot(isA<ProgramExecutionRunning>()));
        expect(run.fedLines, isEmpty);

        jogging.add(const JoggingStopRequested());
        run.elapse(Duration.zero);
        expect(run.sent.last, isA<JogCancelCommand>());
        unawaited(jogging.close());
      },
    );
  });

  /// @spec §spec:jogging — a run that ended in error leaves its lines in
  /// the buffer, and a jog cancel would discard them
  test('a release after an alarm ended the run sends no cancel while the '
      "run's lines wait in the receive buffer", () {
    final config = _manualToolChangeConfiguration();
    ScriptedRun.run(
      backend: ControllerBackend.grblHal,
      program: _program,
      configuration: config,
      (run) {
        final jogging = joggingOn(run, config);
        run.connect();
        run
          ..elapse(Duration.zero)
          ..request(const ProgramExecutionStartRequested())
          ..report(_executing);
        expect(run.stack.bloc.runExcludesJog, isTrue);

        run.report(_executing, safety: const SafetyAlarm(code: 2));
        expect(run.ended, isA<ProgramExecutionError>());
        expect(run.heldBytes, greaterThan(0));
        // The run is over, so the record's count alone withholds the
        // cancel (§spec:derived-state).
        expect(run.stack.bloc.runExcludesJog, isFalse);

        jogging.add(const JoggingStopRequested());
        run.elapse(Duration.zero);

        expect(jogTraffic(run), isEmpty);
        unawaited(jogging.close());
      },
    );
  });

  test('a hold jog and its release at a tool change send nothing while the '
      'run has lines in the receive buffer', () {
    holdJogAtToolChange(
      program: _program,
      answered: _answeredBeforeToolChange,
      check: (run, jogging) {
        expect(run.heldBytes, greaterThan(0));
        expect(jogTraffic(run), isEmpty);
        expect(jogging.state, isNot(isA<JoggingActive>()));
      },
    );
  });

  test('a hold jog at a tool change sends no jog line with the receive '
      'buffer empty, because the controller reads none until the change '
      'ends', () {
    holdJogAtToolChange(
      program: _programEndingAtToolChange,
      answered: _programEndingAtToolChange.split('\n').length,
      check: (run, jogging) {
        expect(run.heldBytes, 0);
        expect(run.sent.whereType<ContinuousJogCommand>(), isEmpty);
        expect(jogging.state, isNot(isA<JoggingActive>()));
      },
    );
  });
}
