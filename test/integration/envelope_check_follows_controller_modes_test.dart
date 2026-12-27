import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show GCodeProcessor;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_mocks.dart';

/// X travel of the machine: X runs from -[_xTravel] to 0.
const _xTravel = 50.0;

/// The work origin's X, mid-travel.
const _originX = -15.0;

const _millimetresPerInch = 25.4;

/// Tolerance for a position scaled from inches, in millimetres.
const _tolerance = 1e-9;

final _operational = SystemLifecycleState(
  SystemLifecycleOperational(
    capabilities: const {MachineCapability.canRunProgram},
  ),
);

final _configuration = MachineConfiguration(
  settings: {
    130: const ConfigurationEntry(index: 130, value: '$_xTravel'),
    131: const ConfigurationEntry(index: 131, value: '300.0'),
    132: const ConfigurationEntry(index: 132, value: '100.0'),
  },
);

/// Programs that set neither distance mode nor units, so they run in the
/// controller's. Between them they tell each pairing of modes apart.
const _programs = {
  'two X-20 moves': [-20.0, -20.0],
  'two X-1 moves': [-1.0, -1.0],
};

String _text(List<double> words) => words.map((w) => 'G1 X$w F100').join('\n');

/// Work X of each move when [words] run in [distance] and [units] from the
/// work origin.
List<double> _expectedXs(
  List<double> words,
  DistanceMode distance,
  UnitMode units,
) {
  final scale = units == .inches ? _millimetresPerInch : 1.0;
  var x = 0.0;
  return [
    for (final word in words)
      x = distance == .incremental ? x + word * scale : word * scale,
  ];
}

/// File lines that leave the X travel when [words] run in [distance] and
/// [units] from [_originX].
List<int> _expectedLines(
  List<double> words,
  DistanceMode distance,
  UnitMode units,
) {
  final xs = _expectedXs(words, distance, units);
  return [
    for (var i = 0; i < xs.length; i++)
      if (_originX + xs[i] < -_xTravel || _originX + xs[i] > 0) i + 1,
  ];
}

/// The pre-run envelope check resolves a program that sets no distance mode
/// or units in the controller's reported modal state, and in the power-on
/// modes the implicit-state warning names while that state is unknown
/// (§spec:implicit-state-analysis, §spec:derived-state). The scene draws
/// the parse the processor last completed, so that parse resolves in the
/// same modes the check reads (§spec:work-envelope-protection). The
/// processor, the
/// validation cubit, the configuration cubit, the envelope checker, and the
/// task repository are the real components.
void main() {
  late GCodeProcessor processor;
  late MockSystemLifecycleCubit lifecycle;
  late MockMachineCoordinatesCubit coordinates;
  late MockProgramRunBloc execution;
  late MockMessageDistributor distributor;
  late ControllerFactCache factCache;
  late MachineConfigurationCubit configuration;
  late UserTasksRepositoryImpl tasks;
  late PreRunValidationCubit cubit;

  late StreamController<CodesUpdate> codes;
  late StreamController<FactsStaleUpdate> staleFacts;

  /// The parse of each completed processing, which the scene draws.
  late List<GCodePath> drawn;

  late StreamController<ProgramRunState> executionStates;
  late ProgramRunState executionState;

  Future<void> setExecution(ProgramRunState state) async {
    executionState = state;
    executionStates.add(state);
    await pumpEventQueue();
  }

  /// Whether the parser faults on a parse that starts in G91.
  late bool faultsInIncremental;

  /// Holds each parse that starts in G91 until it completes, or null while
  /// every parse ends at once.
  Completer<void>? incrementalParse;

  /// What the start gate reads.
  late PreRunValidationGate gate;

  setUp(() {
    faultsInIncremental = false;
    incrementalParse = null;
    gate = PreRunValidationGate();
    processor = GCodeProcessor(
      parse: (content, distance, units) async {
        if (distance == .incremental) await incrementalParse?.future;
        if (faultsInIncremental && distance == .incremental) {
          throw StateError('parser fault');
        }
        return GCodeParser(
          startDistanceMode: distance,
          startUnits: units,
        ).parseString(content);
      },
    );
    drawn = [];
    processor.events.listen((event) {
      if (event case GCodeProcessingCompleted(:final parsedData)) {
        drawn.add(parsedData);
      }
    });
    lifecycle = MockSystemLifecycleCubit();
    coordinates = MockMachineCoordinatesCubit();
    execution = MockProgramRunBloc();
    distributor = MockMessageDistributor();
    tasks = UserTasksRepositoryImpl();
    codes = StreamController.broadcast(sync: true);
    staleFacts = StreamController.broadcast(sync: true);

    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    when(() => lifecycle.state).thenReturn(_operational);

    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());
    when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(_originX, -100, -10),
        workCoordinateOffsets: Point.xyz(_originX, -100, -10),
      ),
    );

    executionStates = StreamController.broadcast(sync: true);
    executionState = const ProgramRunInitial();
    when(() => execution.stream).thenAnswer((_) => executionStates.stream);
    when(() => execution.state).thenAnswer((_) => executionState);

    when(() => distributor.codesUpdates).thenAnswer((_) => codes.stream);
    when(
      () => distributor.factsStaleUpdates,
    ).thenAnswer((_) => staleFacts.stream);
    when(() => distributor.toolUpdates).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.fixtureOffsetUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.tloOffsetUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.machineUnitsUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => const Stream.empty());
    // The controller's modal state reaches validation through the one
    // cache that owns it, as in the app.
    factCache = ControllerFactCache(
      link: FakeConnectionStateProvider.opened(),
      distributor: distributor,
      systemLifecycleCubit: lifecycle,
      communication: MockCommunicationRepository(),
    );

    final machineDistributor = MockMachineMessageDistributor();
    when(
      () => machineDistributor.configurationUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => machineDistributor.configurationSettingUpdates,
    ).thenAnswer((_) => const Stream.empty());
    configuration = MachineConfigurationCubit(
      machineDistributor,
      link: FakeConnectionStateProvider.opened(),
    )..updateConfiguration(_configuration);

    cubit = PreRunValidationCubit(
      gCodeProcessingService: processor,
      systemLifecycleCubit: lifecycle,
      machineConfigCubit: configuration,
      machineCoordinatesCubit: coordinates,
      programRunBloc: execution,
      envelopeChecker: EnvelopeViolationChecker(),
      userTasksRepository: tasks,
      factCache: factCache,
      preRunValidationGate: gate,
    );
  });

  tearDown(() async {
    await cubit.close();
    factCache.dispose();
    await configuration.close();
    await codes.close();
    await staleFacts.close();
    await executionStates.close();
    processor.dispose();
    tasks.dispose();
  });

  Future<void> load(String content) async {
    await processor.processFile(
      GCodeFile(filename: 'job.ngc', content: content),
    );
    await pumpEventQueue();
  }

  Future<void> reportCodes(List<String> gCodes) async {
    codes.add(CodesUpdate(activeCodes: ActiveCodes(gCodes: gCodes)));
    await pumpEventQueue();
  }

  List<int> violatingLines() {
    final state = cubit.state as PreRunValidationCompleted;
    return [
      for (final error in state.report.errors)
        if (error.stage == ValidationStage.envelope) error.lineIndex + 1,
    ];
  }

  /// Work X of each move the scene draws, which is also the processor's
  /// current parse.
  List<double> drawnXs() {
    expect(identical(drawn.last, processor.currentParsedData), isTrue);
    return drawn.last.motionCommands.map((c) => c.position.x).toList();
  }

  /// Checks that the check and the scene both read [words] in [distance]
  /// and [units].
  void expectResolvedIn(
    List<double> words,
    DistanceMode distance,
    UnitMode units, {
    int preambleLines = 0,
  }) {
    expect(violatingLines(), [
      for (final line in _expectedLines(words, distance, units))
        line + preambleLines,
    ]);
    expect(
      drawnXs(),
      _expectedXs(
        words,
        distance,
        units,
      ).map((x) => closeTo(x, _tolerance)).toList(),
    );
  }

  for (final MapEntry(key: name, value: words) in _programs.entries) {
    group('$name with no mode words', () {
      for (final distance in DistanceMode.values) {
        for (final units in UnitMode.values) {
          final modes = [
            distance == .incremental ? 'G91' : 'G90',
            units == .inches ? 'G20' : 'G21',
          ];

          test('is checked in the controller\'s ${modes.join(' ')}', () async {
            await load(_text(words));
            await reportCodes(modes);

            expectResolvedIn(words, distance, units);
          });

          test('reported before the program loads, ${modes.join(' ')} '
              'holds', () async {
            await reportCodes(modes);
            await load(_text(words));

            expectResolvedIn(words, distance, units);
          });
        }
      }

      test(
        'is checked in G90 G21 while the controller modes are unknown',
        () async {
          await load(_text(words));

          expectResolvedIn(words, .absolute, .millimeters);
          expect(drawn, hasLength(1));
          expect(
            tasks.getCurrentUserTasks().map((t) => t.id),
            contains(UserTaskIds.validationImplicitState),
          );
        },
      );

      test('returns to G90 G21 when the modal state goes stale', () async {
        await load(_text(words));
        await reportCodes(['G91', 'G20']);

        staleFacts.add(const FactsStaleUpdate(parserState: true));
        await pumpEventQueue();

        expectResolvedIn(words, .absolute, .millimeters);
      });
    });
  }

  group('during a run', () {
    const words = [-20.0, -20.0];

    Future<void> startRun() => setExecution(
      ProgramRunStarting(
        programFile: processor.currentFile!,
        startTime: DateTime(2026),
      ),
    );

    test('the verdict holds the start modes it resolved', () async {
      await load(_text(words));
      await reportCodes(['G91', 'G21']);
      final parses = drawn.length;
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      await startRun();
      // The run moves the machine, and the controller then reports the
      // modal state the program left, not the one it started in.
      staleFacts.add(const FactsStaleUpdate(parserState: true));
      await pumpEventQueue();
      await reportCodes(['G90', 'G20']);
      await sub.cancel();

      expect(states.whereType<PreRunValidationRunning>(), isEmpty);
      expect(drawn, hasLength(parses));
      expectResolvedIn(words, .incremental, .millimeters);
      final verdict = cubit.state as PreRunValidationCompleted;
      expect(verdict.startDistanceMode, DistanceMode.incremental);
      expect(verdict.startUnits, UnitMode.millimeters);
    });

    test('the hold ends with the run', () async {
      await load(_text(words));
      await reportCodes(['G91', 'G21']);
      await startRun();
      staleFacts.add(const FactsStaleUpdate(parserState: true));
      await pumpEventQueue();

      await setExecution(const ProgramRunIdle());

      expectResolvedIn(words, .absolute, .millimeters);
      final verdict = cubit.state as PreRunValidationCompleted;
      expect(verdict.startDistanceMode, DistanceMode.absolute);
    });
  });

  group('while the program is parsed in the controller modes', () {
    const words = [-20.0, -20.0];

    Future<void> endParse() async {
      incrementalParse!.complete();
      await pumpEventQueue();
    }

    test('no start is offered for a verdict in the modes before', () async {
      await load(_text(words));
      await reportCodes(['G90', 'G21']);
      expect(gate.validatedProgram, same(processor.currentFile));

      incrementalParse = Completer();
      await reportCodes(['G91', 'G21']);

      expect(gate.validatedProgram, isNull);
      expect(cubit.state, isA<PreRunValidationRunning>());

      await endParse();

      expect(gate.validatedProgram, same(processor.currentFile));
      expectResolvedIn(words, .incremental, .millimeters);
    });

    test('no start is offered for a program with no verdict yet', () async {
      incrementalParse = Completer();
      await reportCodes(['G91', 'G21']);
      await load(_text(words));

      expect(gate.validatedProgram, isNull);

      await endParse();

      expect(gate.validatedProgram, same(processor.currentFile));
      expectResolvedIn(words, .incremental, .millimeters);
    });

    test('modes that return are checked again', () async {
      await load(_text(words));
      await reportCodes(['G90', 'G21']);
      incrementalParse = Completer();
      await reportCodes(['G91', 'G21']);

      await reportCodes(['G90', 'G21']);

      expect(gate.validatedProgram, same(processor.currentFile));
      expectResolvedIn(words, .absolute, .millimeters);

      final parses = drawn.length;
      await endParse();

      expect(drawn, hasLength(parses));
      expectResolvedIn(words, .absolute, .millimeters);
    });

    test('a lost envelope leaves the program unchecked, not stuck', () async {
      incrementalParse = Completer();
      await reportCodes(['G91', 'G21']);
      await load(_text(words));

      configuration.emit(const MachineConfigurationInitial());
      await pumpEventQueue();
      await endParse();

      expect(cubit.state, isA<PreRunValidationIdle>());
      expect(cubit.state.program, same(processor.currentFile));
    });
  });

  test('a parse that faults in the controller modes is unreadable', () async {
    faultsInIncremental = true;
    await load(_text(const [-1.0, -1.0]));

    await reportCodes(['G91', 'G21']);

    expect(cubit.state, isA<PreRunValidationUnreadable>());
    expect(processor.isProcessing, isFalse);
    expect(processor.currentParsedData, isNull);
  });

  test('a program that sets its own modes ignores the controller\'s', () async {
    const words = [-20.0, -20.0];
    await load('G90 G21\n${_text(words)}');
    await reportCodes(['G91', 'G20']);

    expectResolvedIn(words, .absolute, .millimeters, preambleLines: 1);
    // The processor's parse on load stays the one parse.
    expect(drawn, hasLength(1));
  });
}
