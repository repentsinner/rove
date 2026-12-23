import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show DistanceMode, UnitMode;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';

import '../utils/real_run_stack.dart';
import '../utils/test_backends.dart';
import '../utils/test_mocks.dart';

const _program = 'G0 X1\nG1 X2 F100\nM2\n';

/// A LinuxCNC machine the controller reports with no program open and an
/// MDI `G4` dwell in progress: the interpreter waits in MDI mode.
lcnc.StatusSnapshot _mdiDwellWithNoProgram() => LinuxCncScenarios.idle()
  ..stat.taskMode = lcnc.LinuxCncTaskMode.mdi.value
  ..stat.interpState = lcnc.LinuxCncInterpState.waiting.value
  ..stat.execState = lcnc.LinuxCncExecState.waitingForDelay.value;

/// What the app shows of a LinuxCNC controller follows what the controller
/// reports (§spec:execution-pacing, §spec:linuxcnc-program-execution). The
/// backend parser, the message plane, the message distributor, the
/// performance cubit, and the run stack ([RealRunStack]) are the real
/// components. The link and the command seam are stand-ins.
/// How the last run ended, as the journal holds it.
OperatorEvent _outcome(RealRunStack stack) => stack.journal.state.entries
    .lastWhere((entry) => entry.event.subject == runOutcomeSubject)
    .event;

void main() {
  late MockCommunicationRepository communication;
  late SessionMessagePlane plane;
  late MachineMessageDistributor distributor;
  late MachinePerformanceCubit performance;
  late MockConnectionBloc connection;
  late StreamController<CncConnectionState> connectionStates;
  late RealRunStack stack;

  setUpAll(ScriptedRun.registerFallbacks);

  setUp(() {
    communication = MockCommunicationRepository();
    when(
      () => communication.messageStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => communication.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((_) async => true);
    when(
      () => communication.getConnectionBackend(),
    ).thenAnswer((_) async => ControllerBackend.linuxCnc);
    when(() => communication.controllerStartCount).thenReturn(0);

    distributor = MachineMessageDistributor(
      LinuxCncBackendParser(link: FakeConnectionStateProvider.opened()),
      communication,
      PerformanceMonitoringBloc(link: FakeConnectionStateProvider.opened()),
    );

    connection = MockConnectionBloc();
    connectionStates = StreamController.broadcast(sync: true);
    when(() => connection.stream).thenAnswer((_) => connectionStates.stream);
    when(() => connection.state).thenReturn(const CncDisconnected());
    performance = MachinePerformanceCubit(distributor, link: connection);
    when(
      communication.getConnectionStateStream,
    ).thenAnswer((_) => connectionStates.stream);

    final initialization = MockMachineInitializationService();
    when(() => initialization.isInitializationComplete).thenReturn(true);
    when(() => initialization.isCommandGated).thenReturn(false);

    final router = GrblOriginRouter(
      openLinkGeneration: () => connection.openLinkGeneration,
    );
    // The repository reads the units from its plane, which sees every
    // frame the controller sends.
    plane = SessionMessagePlane(
      sessions: backendSessions(link: () => connection, router: router),
    );
    when(
      () => communication.machineUnitsReported,
    ).thenAnswer((_) => plane.machineUnitsReported);
    stack = RealRunStack(
      connection: connection,
      distributor: distributor,
      initialization: initialization,
      communication: communication,
      streamingFactory: CharacterCountingStreamingServiceFactory(
        communicationRepository: communication,
        lineRecord: router,
      ),
      motionRecord: router,
      bufferStatus: const Stream.empty(),
      performance: performance,
      file: GCodeFile(
        filename: 'panel.ngc',
        content: _program,
        controllerPath: LinuxCncScenarios.running().stat.file,
      ),
      clock: stillClock,
    );
  });

  tearDown(() async {
    await stack.dispose();
    await performance.close();
    distributor.dispose();
    await connectionStates.close();
  });

  Future<void> connect() async {
    const connected = CncConnected(
      url: 'ws://controller.test',
      machineStatus: MachineStatus.idle,
      backend: ControllerBackend.linuxCnc,
    );
    when(() => connection.state).thenReturn(connected);
    connectionStates.add(connected);
    await pumpEventQueue();
  }

  Future<void> report(lcnc.StatusSnapshot snapshot) async {
    distributor.processRawMessage(
      plane.inbound(jsonEncode(snapshot.toProto3Json())),
    );
    await pumpEventQueue();
  }

  group('the G92 and tool length offsets', () {
    late MachineConfigurationCubit configuration;
    late FixtureTableCubit fixtureTable;
    late MachineSetupTaskReporter reporter;
    late ControllerFactCache factCache;

    setUp(() {
      final profiles = MockProfileManagementBloc();
      when(() => profiles.stream).thenAnswer((_) => const Stream.empty());
      when(() => profiles.state).thenReturn(const ProfileManagementEmpty());
      configuration = MachineConfigurationCubit(distributor, link: connection);
      fixtureTable = FixtureTableCubit(
        distributor,
        MockCommunicationRepository(),
        link: connection,
      );
      factCache = ControllerFactCache(
        link: connection,
        distributor: distributor,
        systemLifecycleCubit: stack.lifecycle,
        communication: communication,
      );
      reporter = MachineSetupTaskReporter(
        factCache: factCache,
        userTasksRepository: stack.tasks,
        systemLifecycleCubit: stack.lifecycle,
        configurationCubit: configuration,
        profileManagementBloc: profiles,
        fixtureTableCubit: fixtureTable,
      );
    });

    tearDown(() async {
      reporter.dispose();
      factCache.dispose();
      await fixtureTable.close();
      await configuration.close();
    });

    test('raise the G92 task while the controller holds an offset', () async {
      await connect();
      await report(
        LinuxCncScenarios.idle()..stat.g92Offset.setAll(0, const [1.0, 0, 0]),
      );
      expect(stack.hasTask(UserTaskIds.sanityG92Offset), isTrue);

      await report(LinuxCncScenarios.idle());

      expect(stack.hasTask(UserTaskIds.sanityG92Offset), isFalse);
    });

    test('a controller that reports no units raises a task until it '
        'does', () async {
      await connect();
      await report(LinuxCncScenarios.idle()..stat.linearUnits = 0);
      expect(stack.hasTask(UserTaskIds.sanityMachineUnitsUnknown), isTrue);

      await report(LinuxCncScenarios.idle());

      expect(stack.hasTask(UserTaskIds.sanityMachineUnitsUnknown), isFalse);
    });

    test('reach the app as the controller reports them', () async {
      final toolLengths = <double>[];
      final subscription = distributor.tloOffsetUpdates.listen(
        (update) => toolLengths.add(update.offset),
      );
      addTearDown(subscription.cancel);

      // idle() carries a tool offset of Z -42.6.
      await report(LinuxCncScenarios.idle());

      expect(toolLengths, [-42.6]);
    });
  });

  group('a run of a program the app does not hold', () {
    test('is shown without the selected program', () async {
      // The selection is panel.ngc; a pendant opens and starts another
      // program, which is outside the root, failed to fetch, or is still
      // fetching.
      await connect();
      await report(
        LinuxCncScenarios.running()..stat.file = '/home/cnc/nc_files/other.ngc',
      );

      final state = stack.bloc.state;
      expect(state, isA<ProgramExecutionRunning>());
      final running = state as ProgramExecutionRunning;
      expect(running.programFile.filename, 'other.ngc');
      expect(running.programFile.content, isEmpty);
      // The cursor is the controller's line, not a line of panel.ngc.
      expect(running.currentLineIndex, 123);
    });

    test('ends at Idle without a judgment of its last line', () async {
      await connect();
      await report(
        LinuxCncScenarios.running()..stat.file = '/home/cnc/nc_files/other.ngc',
      );

      expect(stack.bloc.state, isA<ProgramExecutionRunning>());

      await report(
        LinuxCncScenarios.idle()..stat.file = '/home/cnc/nc_files/other.ngc',
      );

      expect(stack.bloc.state, isA<ProgramExecutionIdle>());
      expect(_outcome(stack).summary, startsWith('Completed'));
    });

    const openPath = '/home/cnc/nc_files/other.ngc';

    /// The open program as the Explorer selects it once its fetch lands.
    GCodeFile fetched() => GCodeFile(
      filename: 'other.ngc',
      content: _program,
      controllerPath: openPath,
    );

    /// The open program held at a feed hold.
    lcnc.StatusSnapshot held() => LinuxCncScenarios.running()
      ..stat.file = openPath
      ..stat.interpState = lcnc.LinuxCncInterpState.paused.value;

    /// @spec §spec:execution-pacing — the projection follows the program
    /// held for the open path
    test('takes the program once the selection holds it', () async {
      // A reconnect shows the run on its first report, before the open
      // program is fetched.
      await connect();
      await report(LinuxCncScenarios.running()..stat.file = openPath);
      final shownFirst = stack.bloc.state as ProgramExecutionRunning;
      expect(shownFirst.programLines, isEmpty);

      final program = fetched();
      stack.selection = program;
      await report(LinuxCncScenarios.running()..stat.file = openPath);

      final running = stack.bloc.state as ProgramExecutionRunning;
      expect(running.programFile, same(program));
      expect(running.programLines, _program.split('\n'));
      expect(running.totalCommands, greaterThan(0));
      expect(running.startTime, shownFirst.startTime);
      expect(running.currentLineIndex, shownFirst.currentLineIndex);
    });

    test('takes the program while the run is held', () async {
      await connect();
      await report(held());
      expect(stack.bloc.state, isA<ProgramExecutionPaused>());

      final program = fetched();
      stack.selection = program;
      await report(held());

      final paused = stack.bloc.state as ProgramExecutionPaused;
      expect(paused.programFile, same(program));
      expect(paused.programLines, _program.split('\n'));
    });

    /// @spec §spec:linuxcnc-program-execution — an Idle reached before the
    /// interpreter read the whole program is an abort
    test('a run that stops short of its last line does not read as '
        'completed', () async {
      await connect();
      await report(
        LinuxCncScenarios.running()
          ..stat.file = openPath
          ..stat.motionLine = 1
          ..stat.readLine = 1,
      );

      // The fetch lands between the last report of the run and the Idle
      // that ends it.
      stack.selection = fetched();
      await report(LinuxCncScenarios.idle()..stat.file = openPath);

      expect(stack.bloc.state, isA<ProgramExecutionIdle>());
      expect(_outcome(stack).summary, startsWith('Failed'));
    });

    test('shows no lines of a selection made for another program', () async {
      await connect();
      stack.selection = fetched();
      await report(LinuxCncScenarios.running()..stat.file = openPath);
      expect(
        (stack.bloc.state as ProgramExecutionRunning).programLines,
        isNotEmpty,
      );

      // The operator picks another program while this one runs.
      stack.selection = stack.file;
      await report(LinuxCncScenarios.running()..stat.file = openPath);

      final running = stack.bloc.state as ProgramExecutionRunning;
      expect(running.programFile.filename, 'other.ngc');
      expect(running.programLines, isEmpty);
    });
  });

  // @spec §spec:execution-pacing — the controller owns a run it paces, so
  // a program it closes under the run ends that run.
  group('a program the controller closes', () {
    test('ends the run it paced, and stands behind no MDI motion', () async {
      await connect();
      await report(LinuxCncScenarios.running());
      expect(stack.bloc.state, isA<ProgramExecutionRunning>());

      await report(_mdiDwellWithNoProgram());

      expect(stack.bloc.state, isNot(isA<ProgramExecutionRunning>()));
      expect(_outcome(stack).summary, startsWith('Stopped'));
    });
  });

  // @spec §spec:machine-state-abstraction, §spec:jogging — a jog the
  // controller reports moves the machine, whoever sent it. The app's own
  // jog record sees a LinuxCNC jog only while its command is sent, so the
  // controller's report alone holds the start and the verdict off.
  group('a jog the controller reports', () {
    test('shows the machine jogging and off rest, refuses a start and '
        'offers another jog', () async {
      await connect();
      await report(LinuxCncScenarios.jogging());

      final lifecycle = stack.lifecycle.state.lifecycle;
      expect(lifecycle.activityState, isA<ActivityJogging>());
      expect(lifecycle.isAtRest, isFalse);
      expect(stack.bloc.startRefusal, StartRefusal.machineNotReady);
      expect(lifecycle.capabilities, contains(MachineCapability.canJog));
    });

    test('returns the machine to rest when the jog ends', () async {
      await connect();
      await report(LinuxCncScenarios.jogging());

      await report(LinuxCncScenarios.idle());

      final lifecycle = stack.lifecycle.state.lifecycle;
      expect(lifecycle.activityState, isA<ActivityIdle>());
      expect(lifecycle.isAtRest, isTrue);
      expect(stack.bloc.startRefusal, isNull);
    });
  });

  group('the executing line and read frontier', () {
    test('a run read to its end completes at an Idle that reports no '
        'line', () async {
      // The interpreter has read the program's last line (M2).
      final lastLine = _program.trimRight().split('\n').length;
      await connect();
      await report(
        LinuxCncScenarios.running()
          ..stat.motionLine = lastLine
          ..stat.readLine = lastLine,
      );
      expect(stack.bloc.state, isA<ProgramExecutionRunning>());

      // At Idle LinuxCNC reports motion_line and read_line 0, and keeps the
      // program open.
      await report(
        LinuxCncScenarios.idle()
          ..stat.file = LinuxCncScenarios.running().stat.file,
      );

      expect(stack.bloc.state, isA<ProgramExecutionIdle>());
      expect(_outcome(stack).summary, startsWith('Completed'));
    });

    test('clear when the controller reports none', () async {
      await connect();
      await report(LinuxCncScenarios.running());
      expect(
        performance.state,
        isA<MachinePerformanceUpdated>()
            .having((s) => s.lineNumber, 'lineNumber', 124)
            .having((s) => s.interpreterLine, 'interpreterLine', 131),
      );

      await report(LinuxCncScenarios.idle());

      expect(
        performance.state,
        isA<MachinePerformanceUpdated>()
            .having((s) => s.lineNumber, 'lineNumber', isNull)
            .having((s) => s.interpreterLine, 'interpreterLine', isNull),
      );
    });
  });

  group('the modal state (§spec:derived-state)', () {
    /// Two X-1 moves that set neither distance mode nor units, so they run
    /// in the controller's.
    const assumesModes = 'G1 X-1 F100\nG1 X-1 F100\n';

    late MachineConfigurationCubit configuration;
    late ControllerFactCache factCache;
    late GCodeProcessor processor;
    late PreRunValidationCubit validation;

    setUp(() {
      configuration = MachineConfigurationCubit(distributor, link: connection);
      factCache = ControllerFactCache(
        link: connection,
        distributor: distributor,
        systemLifecycleCubit: stack.lifecycle,
        communication: communication,
      );
      processor = GCodeProcessor();
      validation = PreRunValidationCubit(
        gCodeProcessingService: processor,
        systemLifecycleCubit: stack.lifecycle,
        machineConfigCubit: configuration,
        machineCoordinatesCubit: stack.coordinates,
        programExecutionBloc: stack.bloc,
        envelopeChecker: EnvelopeViolationChecker(),
        userTasksRepository: stack.tasks,
        factCache: factCache,
      );
    });

    tearDown(() async {
      await validation.close();
      processor.dispose();
      factCache.dispose();
      await configuration.close();
    });

    Future<void> load(String content) async {
      await processor.processFile(
        GCodeFile(filename: 'job.ngc', content: content),
      );
      await pumpEventQueue();
    }

    /// The idle snapshot with the units and distance mode groups set:
    /// slot 5 holds the units (200 is G20) and slot 6 the distance mode
    /// (910 is G91).
    lcnc.StatusSnapshot inIncrementalInches() => LinuxCncScenarios.idle()
      ..stat.gcodes[5] = 200
      ..stat.gcodes[6] = 910;

    test('follows each snapshot the controller reports', () async {
      await connect();
      await report(LinuxCncScenarios.idle());
      expect(factCache.modalState?.hasCode('G21'), isTrue);

      await report(inIncrementalInches());

      expect(factCache.modalState?.hasCode('G20'), isTrue);
      expect(factCache.modalState?.hasCode('G91'), isTrue);
    });

    test('holds the modes a motion left from the first snapshot at '
        'rest', () async {
      // The cache discards a modal state on motion. LinuxCNC reports the
      // modal state with every snapshot and answers no parser-state query,
      // so the first snapshot at rest refills it with the modes the motion
      // left.
      await connect();
      await report(LinuxCncScenarios.idle());
      await report(LinuxCncScenarios.running());

      await report(inIncrementalInches());

      expect(stack.lifecycle.state.lifecycle.isAtRest, isTrue);
      expect(factCache.modalState?.hasCode('G20'), isTrue);
    });

    test('starts a program that assumes its modes in the '
        'controller\'s', () async {
      await connect();
      await load(assumesModes);

      await report(inIncrementalInches());

      final verdict = validation.state as PreRunValidationCompleted;
      expect(verdict.startDistanceMode, DistanceMode.incremental);
      expect(verdict.startUnits, UnitMode.inches);
    });

    test('raises a conflict while the controller holds other modes, and '
        'drops it once it holds the assumed ones', () async {
      await connect();
      await load(assumesModes);

      await report(inIncrementalInches());
      expect(
        stack.hasTask(UserTaskIds.validationImplicitStateConflict),
        isTrue,
      );

      await report(LinuxCncScenarios.idle());

      expect(
        stack.hasTask(UserTaskIds.validationImplicitStateConflict),
        isFalse,
      );
      final verdict = validation.state as PreRunValidationCompleted;
      expect(verdict.startDistanceMode, DistanceMode.absolute);
      expect(verdict.startUnits, UnitMode.millimeters);
    });
  });
}
