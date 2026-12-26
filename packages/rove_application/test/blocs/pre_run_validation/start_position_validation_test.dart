import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/sender_paced_link.dart';

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class _MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

/// The link's record of jog motion, set by the test.
class _MotionRecord implements LinkMotionRecord {
  final _changes = StreamController<bool>.broadcast(sync: true);
  bool _inMotion = false;

  set inMotion(bool value) {
    _inMotion = value;
    _changes.add(value);
  }

  @override
  bool get jogInMotion => _inMotion;

  @override
  Stream<bool> get jogInMotionChanges => _changes.stream;

  @override
  int get unansweredRunLines => 0;

  @override
  Stream<void> get runLinesAnswered => const Stream.empty();

  @override
  bool get restConfirmed => false;

  @override
  Stream<void> get restConfirmations => const Stream.empty();
}

/// The real checker, counting the checks it makes.
class _CountingChecker extends EnvelopeViolationChecker {
  int checks = 0;

  @override
  EnvelopeViolationReport check({
    required GCodePath path,
    required WorkEnvelope envelope,
    required Point wco,
    Point? startPosition,
  }) {
    checks++;
    return super.check(
      path: path,
      envelope: envelope,
      wco: wco,
      startPosition: startPosition,
    );
  }
}

/// A controller-level validation that holds the controller where no motion
/// executes, as check mode does, and gives its verdict when the test says.
/// It validates nothing until [enabled].
class _HeldValidator implements ControllerProgramValidator {
  bool enabled = false;
  int started = 0;
  Completer<List<ValidationError>>? _verdict;

  @override
  ValidationStage get stage => ValidationStage.parser;

  @override
  bool get holdsMachine => true;

  @override
  bool canValidate(GCodeFile file) => enabled;

  @override
  Future<List<ValidationError>> validate(GCodeFile file) {
    started++;
    return (_verdict = Completer()).future;
  }

  void answer(List<ValidationError> errors) => _verdict!.complete(errors);

  @override
  Future<void> cancel() async {}
}

/// A square drawn in G91 from wherever the tool starts: it reaches 5 mm
/// toward the X max edge of the travel.
const _square = 'G91\nG1 X5 F600\nG1 Y5\nG1 X-5\nG1 Y-5\nG90\n';

/// The file lines of the square's moves that leave the travel from a start
/// 2 mm inside the X max edge.
const _squarePastEdge = [1, 2];

/// The same toolpath in absolute words, which no start position moves.
const _absolute = 'G90\nG1 X-10 Y-10 Z-5 F600\nG1 X-20\n';

final Point _nearMaxEdge = Point.xyz(-2, -150, -10);
final Point _midTravel = Point.xyz(-150, -150, -10);

/// Travel of 300 x 300 x 100 mm, so the envelope reaches from -300 to 0 on
/// X and Y.
final _configuration = MachineConfiguration(
  settings: {
    130: const ConfigurationEntry(index: 130, value: '300.0'),
    131: const ConfigurationEntry(index: 131, value: '300.0'),
    132: const ConfigurationEntry(index: 132, value: '100.0'),
  },
);

final _atRest = SystemLifecycleState(
  SystemLifecycleOperational(
    capabilities: const {MachineCapability.canRunProgram},
  ),
);

final _jogging = SystemLifecycleState(
  SystemLifecycleOperational(activityState: const ActivityJogging()),
);

final _checking = SystemLifecycleState(
  SystemLifecycleOperational(activityState: const ActivityChecking()),
);

final _running = SystemLifecycleState(
  SystemLifecycleOperational(
    activityState: const ActivityExecuting(context: ExecutionContext.program),
  ),
);

/// The start gate refuses a start unless the machine is at rest and the
/// verdict's start position is the machine position
/// (§spec:pre-run-validation). A real [GCodeProcessor], checker, cubit and
/// gate; the owners of the controller facts are stubs.
void main() {
  late GCodeProcessor processor;
  late _MotionRecord motion;
  late _CountingChecker checker;
  late PreRunValidationGate gate;
  late PreRunValidationCubit cubit;
  late _HeldValidator controllerValidator;
  late StreamController<SystemLifecycleState> lifecycle;
  late StreamController<MachineCoordinatesState> coordinates;
  late StreamController<ProgramExecutionState> execution;
  late SystemLifecycleState lifecycleState;
  late MachineCoordinatesState coordinateState;
  late ProgramExecutionState executionState;
  Point? runStart;

  setUp(() {
    processor = GCodeProcessor();
    motion = _MotionRecord();
    checker = _CountingChecker();
    gate = PreRunValidationGate();
    lifecycle = StreamController.broadcast();
    coordinates = StreamController.broadcast();
    execution = StreamController.broadcast();
    lifecycleState = _atRest;
    coordinateState = MachineCoordinatesUpdated(
      workPosition: null,
      machinePosition: _midTravel,
      workCoordinateOffsets: Point.xyz(-100, -100, -20),
    );
    executionState = const ProgramExecutionInitial();
    runStart = null;
    controllerValidator = _HeldValidator();

    final lifecycleCubit = _MockSystemLifecycleCubit();
    final configurationCubit = _MockMachineConfigurationCubit();
    final coordinatesCubit = _MockMachineCoordinatesCubit();
    final executionBloc = _MockProgramExecutionBloc();
    when(() => lifecycleCubit.stream).thenAnswer((_) => lifecycle.stream);
    when(() => lifecycleCubit.state).thenAnswer((_) => lifecycleState);
    when(
      () => configurationCubit.stream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => configurationCubit.state,
    ).thenReturn(MachineConfigurationUpdated(configuration: _configuration));
    when(() => coordinatesCubit.stream).thenAnswer((_) => coordinates.stream);
    when(() => coordinatesCubit.state).thenAnswer((_) => coordinateState);
    when(() => executionBloc.stream).thenAnswer((_) => execution.stream);
    when(() => executionBloc.state).thenAnswer((_) => executionState);
    when(() => executionBloc.runStartPosition).thenAnswer((_) => runStart);

    cubit = PreRunValidationCubit(
      gCodeProcessingService: processor,
      systemLifecycleCubit: lifecycleCubit,
      machineConfigCubit: configurationCubit,
      machineCoordinatesCubit: coordinatesCubit,
      programExecutionBloc: executionBloc,
      envelopeChecker: checker,
      preRunValidationGate: gate,
      jogActivity: JogActivity(motion),
      controllerValidators: {ProgramPacing.sender: controllerValidator},
      communicationRepository: SenderPacedLink(),
    );
  });

  tearDown(() async {
    await cubit.close();
    processor.dispose();
    await lifecycle.close();
    await coordinates.close();
    await execution.close();
  });

  Future<GCodeFile> load(String content) async {
    final program = GCodeFile(filename: 'job.ngc', content: content);
    await processor.processFile(program);
    await Future<void>.delayed(Duration.zero);
    return program;
  }

  Future<void> moveTo(Point position, {required SystemLifecycleState state}) {
    final changed = state != lifecycleState;
    lifecycleState = state;
    coordinateState = MachineCoordinatesUpdated(
      workPosition: null,
      machinePosition: position,
      workCoordinateOffsets: Point.xyz(-100, -100, -20),
    );
    coordinates.add(coordinateState);
    if (changed) lifecycle.add(lifecycleState);
    return Future<void>.delayed(Duration.zero);
  }

  List<int> envelopeLines() => switch (cubit.state) {
    PreRunValidationCompleted(:final report) =>
      report.errors
          .where((e) => e.stage == ValidationStage.envelope)
          .map((e) => e.lineIndex)
          .toList(),
    _ => const [],
  };

  group('a G91 square', () {
    test('checked from a start near the max edge is refused', () async {
      await moveTo(_nearMaxEdge, state: _atRest);
      final program = await load(_square);

      expect(envelopeLines(), _squarePastEdge);
      expect(gate.validatedProgram, program);
      expect(gate.state.startBlocked, isTrue);
    });

    test('checked from mid-travel passes', () async {
      final program = await load(_square);

      expect(envelopeLines(), isEmpty);
      expect(gate.validatedProgram, program);
      expect(gate.state.startBlocked, isFalse);
    });

    test(
      'is refused while the machine jogs, and checked again at rest',
      () async {
        final program = await load(_square);
        final checked = checker.checks;

        await moveTo(Point.xyz(-100, -150, -10), state: _jogging);
        await moveTo(_nearMaxEdge, state: _jogging);
        expect(gate.validatedProgram, isNull, reason: 'the verdict is stale');
        expect(checker.checks, checked, reason: 'no check runs while it moves');

        await moveTo(_nearMaxEdge, state: _atRest);
        expect(checker.checks, greaterThan(checked));
        expect(gate.validatedProgram, program);
        expect(envelopeLines(), _squarePastEdge);
      },
    );

    test('is refused while the machine moves through the checked '
        'position', () async {
      await load(_square);

      await moveTo(_midTravel, state: _jogging);

      expect(gate.validatedProgram, isNull);
    });

    test('is refused from the moment a jog is sent, before a status report '
        'shows it', () async {
      final program = await load(_square);
      final checked = checker.checks;

      // The jog line is on the wire. The controller has not yet reported
      // the jog, so the lifecycle still shows the machine idle.
      motion.inMotion = true;
      await Future<void>.delayed(Duration.zero);
      expect(gate.validatedProgram, isNull, reason: 'a jog is active');

      await moveTo(_nearMaxEdge, state: _atRest);
      expect(gate.validatedProgram, isNull);
      expect(checker.checks, checked, reason: 'no check runs during a jog');

      motion.inMotion = false;
      await Future<void>.delayed(Duration.zero);
      expect(checker.checks, greaterThan(checked));
      expect(gate.validatedProgram, program);
      expect(envelopeLines(), _squarePastEdge);
    });

    test('holds its start position during a run', () async {
      final program = await load(_square);
      final checked = checker.checks;

      // The run's owner gives the position the run started from.
      runStart = _midTravel;
      executionState = ProgramExecutionStarting(
        programFile: program,
        startTime: DateTime.utc(2026),
      );
      execution.add(executionState);
      await moveTo(Point.xyz(-145, -150, -10), state: _running);
      await moveTo(_nearMaxEdge, state: _running);

      expect(checker.checks, checked);
      expect(gate.validatedProgram, program);
      expect(envelopeLines(), isEmpty);
    });

    /// @spec §spec:pre-run-validation — a controller-level validation that
    /// moves nothing keeps the start it began from
    test(
      'keeps its check-mode verdict, though check mode is not rest',
      () async {
        controllerValidator.enabled = true;
        final program = await load(_square);
        expect(controllerValidator.started, 1);

        await moveTo(_midTravel, state: _checking);
        controllerValidator.answer(const [
          ValidationError(
            lineIndex: 1,
            commandText: 'G1 X5 F600',
            errorCode: 20,
            severity: ValidationSeverity.blocking,
            stage: ValidationStage.parser,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        // Leaving check mode resets the controller, which is at rest after.
        await moveTo(_midTravel, state: _atRest);

        expect(cubit.state, isA<PreRunValidationCompleted>());
        final report = (cubit.state as PreRunValidationCompleted).report;
        expect(report.errors.map((e) => e.stage), [ValidationStage.parser]);
        expect(gate.validatedProgram, program);
        expect(gate.state.startBlocked, isTrue);
        expect(controllerValidator.started, 1, reason: 'the verdict stands');
      },
    );

    /// @spec §spec:program-execution — a run started while a validation
    /// holds the controller would run into it, and leaving check mode
    /// resets the controller under the run
    test('names no program to the start gate while it holds the machine, '
        'and names it once it settles', () async {
      controllerValidator.enabled = true;
      final program = await load(_square);
      expect(controllerValidator.started, 1);
      expect(cubit.state, isA<PreRunValidationRunning>());

      expect(gate.validatedProgram, isNull);

      controllerValidator.answer(const []);
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, isA<PreRunValidationCompleted>());
      expect(gate.validatedProgram, program);
    });

    /// @spec §spec:derived-state — validation reads the run's start from
    /// the run's owner, and keeps no copy of its own
    test('reads no start of its own for a run whose start is unknown, as '
        'one found running on reconnect', () async {
      final program = await load(_square);
      final checked = checker.checks;

      executionState = ProgramExecutionRunning(
        programFile: program,
        totalCommands: 6,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime.utc(2026),
        lastUpdate: DateTime.utc(2026),
      );
      execution.add(executionState);
      await moveTo(Point.xyz(-145, -150, -10), state: _running);

      expect(checker.checks, checked, reason: 'no check runs while it moves');
      expect(gate.validatedProgram, isNull, reason: 'no start is known');
    });
  });

  group('an all-absolute program', () {
    test('is not checked again when the machine jogs', () async {
      final program = await load(_absolute);
      final checked = checker.checks;

      await moveTo(_nearMaxEdge, state: _jogging);
      expect(gate.validatedProgram, program);
      await moveTo(_nearMaxEdge, state: _atRest);

      expect(checker.checks, checked);
      expect(gate.validatedProgram, program);
    });
  });
}
