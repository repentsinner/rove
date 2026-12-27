import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:fake_async/fake_async.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/outbound_line_record.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import 'test_backends.dart';
import 'test_mocks.dart';

/// Keeps the streaming service of the run in progress, then delegates.
class _FeedRecorder implements CommandStreamingServiceFactory {
  _FeedRecorder(this._delegate);

  final CommandStreamingServiceFactory _delegate;
  CommandStreamingService? feed;

  @override
  CommandStreamingService? create({
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) => feed = _delegate.create(
    bufferStatusStream: bufferStatusStream,
    plannerBlockCapacity: plannerBlockCapacity,
  );
}

/// The run stack from the link to the feed, built from the real components:
/// the lifecycle cubit, the machine-state cubit and its watchdog, the
/// execution bloc and use case, both program runners, the buffer-aware
/// streaming service, and the task repository.
///
/// The caller supplies the edges: the connection bloc, the message
/// distributor, the initialization service, the communication repository,
/// the sender, and the link's record of motion. It may also hand in the
/// controller projections the lifecycle reads: the fixture table and the
/// configuration. A scripted test hands in stand-ins ([ScriptedRun]); a
/// hardware test hands in the real ones.
class RealRunStack {
  RealRunStack({
    required ConnectionBloc connection,
    required MachineMessageDistributor distributor,
    required MachineInitializationService initialization,
    required CommunicationRepository communication,
    required CommandStreamingServiceFactory streamingFactory,
    required LinkMotionRecord motionRecord,
    required Stream<BufferStatusUpdate> bufferStatus,
    required MachinePerformanceCubit performance,
    required this.file,
    UserTasksRepositoryImpl? tasks,
    MachineConfigurationCubit? configuration,
    FixtureTableCubit? fixtureTable,
    DateTime Function()? clock,
    MessageDistributor? factSource,
    PreRunValidationGate? validationGate,
  }) : tasks = tasks ?? UserTasksRepositoryImpl(),
       jogActivity = JogActivity(motionRecord),
       selection = file {
    final files = MockFileRepository();
    when(() => files.getSelectedFile()).thenAnswer((_) async => selection);
    when(() => files.selectedFile).thenAnswer((_) => selection);
    // The stack holds the selection as a value and announces no change
    // of it.
    when(
      () => files.getSelectedFileStream(),
    ).thenAnswer((_) => const Stream.empty());
    // The start gate refuses a selection no verdict names. A test that
    // hands in no gate gets one whose verdict passes the stack's program.
    final gate =
        validationGate ??
        (PreRunValidationGate()
          ..state = PreRunValidationCompleted(
            program: file,
            report: ValidationReport.empty,
          ));
    final metadata = MockAlarmErrorMetadataCubit();
    when(() => metadata.state).thenReturn(const AlarmErrorMetadataInitial());
    final config = configuration ?? MockMachineConfigurationCubit();
    if (configuration == null) {
      when(() => config.state).thenReturn(const MachineConfigurationInitial());
    }

    watchdog = StatusReportWatchdog(
      readLinkGeneration: () => connection.openLinkGeneration,
      clock: clock,
    );
    machineState = MachineStateCubit(
      distributor,
      link: connection,
      watchdog: watchdog,
    );
    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initialization,
      userTasksRepository: this.tasks,
      communicationRepository: communication,
      configurationCubit: configuration,
      messageDistributor: factSource,
    );
    _feeds = _FeedRecorder(streamingFactory);
    _senderRunner = SenderPacedProgramRunner(
      communicationRepository: communication,
      streamingServiceFactory: _feeds,
      bufferStatus: bufferStatus,
      readLinkGeneration: () => connection.openLinkGeneration,
      linkMotion: motionRecord,
      controllerRestarts: distributor.firmwareWelcomeUpdates,
      transportStaleChanges: watchdog.staleSignalledChanges,
      readTransportStale: () => watchdog.staleSignalled,
      schedule: (delay, callback) => Timer(delay, callback).cancel,
    );
    coordinates = MachineCoordinatesCubit(distributor, link: connection);
    bloc = ProgramExecutionBloc(
      programExecutionUseCase: ProgramExecutionUseCase(
        communicationRepository: communication,
        fileRepository: files,
        runners: {
          ProgramPacing.sender: _senderRunner,
          ProgramPacing.controller: ControllerPacedProgramRunner(
            communicationRepository: communication,
            uploadClient: MockProgramUploadClient(),
            readLinkGeneration: () => connection.openLinkGeneration,
            loadedProgram: distributor.loadedProgramUpdates,
            interpreterReadLine: distributor.interpreterReadLineUpdates,
            executingLine: distributor.lineNumberUpdates,
            controllerErrors: distributor.errorUpdates,
            readSelectedProgram: () => files.selectedFile,
            schedule: (delay, callback) => Timer(delay, callback).cancel,
          ),
        },
      ),
      userTasksRepository: this.tasks,
      eventJournal: journal,
      machinePerformanceCubit: performance,
      systemLifecycleCubit: lifecycle,
      alarmErrorMetadataCubit: metadata,
      machineConfigurationCubit: config,
      jogActivity: jogActivity,
      watchdog: watchdog,
      completionTimeout: completionTimeout,
      preRunValidationGate: gate,
      machineCoordinatesCubit: coordinates,
    );
    lifecycle.factRefresh.watchExecution(bloc, jogActivity);
  }

  static const completionTimeout = Duration(seconds: 30);

  /// The program the stack runs.
  final GCodeFile file;

  /// The program the file repository holds selected: [file] until a test
  /// selects another, or none.
  GCodeFile? selection;

  /// The task list every component of the stack reports to.
  final UserTasksRepositoryImpl tasks;

  /// The journal the stack's reporters publish their events to.
  final EventJournal journal = EventJournal();

  /// Whether a jog is active, from the stack's record of the link. A test
  /// that builds a jogging bloc on the stack hands it this instance.
  final JogActivity jogActivity;
  late final StatusReportWatchdog watchdog;
  late final MachineStateCubit machineState;
  late final SystemLifecycleCubit lifecycle;

  /// The machine position the stack's runs start from.
  late final MachineCoordinatesCubit coordinates;
  late final ProgramExecutionBloc bloc;
  late final SenderPacedProgramRunner _senderRunner;
  late final _FeedRecorder _feeds;

  /// The streaming service of the last sender-paced run, or null when none
  /// has started.
  CommandStreamingService? get feed => _feeds.feed;

  /// Whether the Tasks panel would show [id]: a condition task the
  /// repository holds, or an event task the journal derives.
  bool hasTask(String id) => [
    ...tasks.getCurrentUserTasks(),
    ...attentionTasks(journal.state.entries),
  ].any((t) => t.id == id);

  Future<void> dispose() async {
    await bloc.close();
    await journal.close();
    await coordinates.close();
    await lifecycle.close();
    await machineState.close();
    watchdog.dispose();
    _senderRunner.dispose();
    tasks.dispose();
  }
}

/// A [RealRunStack] whose edges are scripted, driven under fake time.
///
/// The connection bloc emits the real connection states a test names, the
/// distributor carries the status reports a test sends, and the
/// communication repository records what was sent. Sent lines and the
/// controller's replies pass through the real message plane, so a line
/// waits there for room in the receive buffer, and a reply answers the
/// oldest line in flight, whoever sent it. Every step settles
/// the stack before it returns, so a test reads as a sequence of facts.
class ScriptedRun {
  ScriptedRun._(
    this._async, {
    required this.backend,
    required String program,
    MachineConfigurationCubit? configuration,
  }) {
    when(() => _connection.stream).thenAnswer((_) => _connectionStates.stream);
    when(() => _connection.state).thenReturn(const CncDisconnected());

    when(() => _distributor.statusUpdates).thenAnswer((_) => _status.stream);
    when(
      () => _distributor.loadedProgramUpdates,
    ).thenAnswer((_) => _loadedProgram.stream);
    when(
      () => _distributor.interpreterReadLineUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => _distributor.lineNumberUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(() => _distributor.errorUpdates).thenAnswer((_) => _errors.stream);
    when(
      () => _distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => _welcome.stream);
    when(
      () => _distributor.factsStaleUpdates,
    ).thenAnswer((_) => _factsStale.stream);
    when(
      () => _distributor.queryAnsweredUpdates,
    ).thenAnswer((_) => _queryAnswered.stream);
    when(
      () => _distributor.coordinateUpdates,
    ).thenAnswer((_) => _coordinates.stream);

    when(() => _initialization.isInitializationComplete).thenReturn(true);
    when(() => _initialization.isCommandGated).thenReturn(false);

    when(
      () => _communication.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((invocation) {
      final command = invocation.positionalArguments.first as MachineCommand;
      if (linkRefusesProgramLines &&
          invocation.namedArguments[#origin] == MessageOrigin.program) {
        return Future.value(false);
      }
      final wire = commandTranslatorOf(backend).translate(command);
      if (wire == null) {
        sent.add(command);

        return Future.value(true);
      }

      // Offer the line to the plane as the command seam does. The plane
      // sends it at once, or when the receive buffer has room.
      return _plane.outbound(
        wire,
        invocation.namedArguments[#origin] as MessageOrigin? ??
            MessageOrigin.system,
        send: () {
          sent.add(command);
          if (wire is TextWireCommand) _receive(wire.text);
        },
      );
    });
    when(
      () => _communication.getConnectionBackend(),
    ).thenAnswer((_) async => backend);
    when(
      () => _communication.controllerStartCount,
    ).thenAnswer((_) => _plane.controllerStartCount);
    when(
      _communication.getConnectionStateStream,
    ).thenAnswer((_) => _connectionStates.stream);

    when(() => _performance.stream).thenAnswer((_) => const Stream.empty());
    when(
      () => _performance.state,
    ).thenReturn(const MachinePerformanceInitial());

    stack = RealRunStack(
      connection: _connection,
      distributor: _distributor,
      initialization: _initialization,
      communication: _communication,
      streamingFactory: CharacterCountingStreamingServiceFactory(
        communicationRepository: _communication,
        lineRecord: _router,
      ),
      motionRecord: _router,
      bufferStatus: _bufferStatus.stream,
      performance: _performance,
      // The selection holds the bytes of the program a controller-paced
      // backend reports open ([reportLoadedProgram]).
      file: GCodeFile(
        filename: 'job.ngc',
        content: program,
        controllerPath: _loadedProgramPath,
      ),
      configuration: configuration,
      clock: () => _async.getClock(_epoch).now(),
      factSource: _distributor,
    );
    // The run settles to idle as it ends; how it ended is the state it
    // passed through, which [ended] reports.
    _endings = stack.bloc.stream.listen((state) {
      if (_endsRun(state)) _lastEnded = state;
    });
  }

  /// Runs [body] under fake time against a scripted stack for [backend]
  /// holding [program]. [configuration] is the controller's configuration
  /// as the stack reads it; it defaults to none reported.
  static void run(
    void Function(ScriptedRun run) body, {
    required ControllerBackend backend,
    required String program,
    MachineConfigurationCubit? configuration,
  }) {
    fakeAsync((async) {
      final run = ScriptedRun._(
        async,
        backend: backend,
        program: program,
        configuration: configuration,
      );
      try {
        body(run);
      } finally {
        unawaited(run._dispose());
        async.flushMicrotasks();
      }
    });
  }

  /// Registers the mocktail fallbacks the stand-ins need. Call from
  /// `setUpAll`.
  static void registerFallbacks() {
    registerFallbackValue(const FeedHoldCommand());
    registerFallbackValue(MessageOrigin.system);
  }

  static const _url = 'ws://controller.test';
  static const _loadedProgramPath = '/programs/job.ngc';
  static const _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";
  static const _ok = 'ok';

  /// Planner blocks a buffer report shows free; no test here depends on it.
  static const _plannerBlocks = 35;
  static const _capabilities = {
    MachineCapability.canRunProgram,
    MachineCapability.canJog,
  };
  static final _epoch = DateTime(2026);

  /// What a controller offers in [activity]: a run and a jog at rest, and
  /// the pause, the resume and the abort where it takes each
  /// (§spec:capability-provenance).
  static Set<MachineCapability> _capabilitiesIn(
    ActivityState activity,
    SafetyState safety,
  ) => switch (activity) {
    ActivityIdle() => safety is SafetyOk ? _capabilities : const {},
    ActivityExecuting() || ActivityWaiting() => const {
      MachineCapability.canPause,
      MachineCapability.canAbort,
    },
    ActivityHolding(phase: HoldPhase.complete) || ActivityToolChanging() =>
      const {MachineCapability.canResume, MachineCapability.canAbort},
    ActivityHolding() => const {MachineCapability.canAbort},
    _ => const {},
  };

  final FakeAsync _async;
  final ControllerBackend backend;
  late final RealRunStack stack;

  /// Every command that reached the controller, in order.
  final List<MachineCommand> sent = [];

  /// Whether the link refuses each line of the run from here on, as a
  /// send that fails does: the line never reaches the controller.
  bool linkRefusesProgramLines = false;

  /// Bytes of each line the controller holds unanswered, oldest first.
  final Queue<int> _heldLineBytes = Queue();
  int _heldBytes = 0;

  /// The most bytes of unanswered lines the controller has held at once.
  int peakHeldBytes = 0;

  /// The controller takes [line] off the wire into its receive buffer.
  void _receive(String line) {
    final bytes = GrblProtocolService.wireByteCount(line);
    _heldLineBytes.add(bytes);
    _heldBytes += bytes;
    peakHeldBytes = max(peakHeldBytes, _heldBytes);
  }

  final _connection = MockConnectionBloc();
  final _distributor = MockMachineMessageDistributor();
  final _initialization = MockMachineInitializationService();
  final _communication = MockCommunicationRepository();

  /// The communication repository the stack sends through. A component
  /// built on it shares the link, and the record, with the run.
  CommunicationRepository get communication => _communication;

  /// The real record of outbound lines and the plane that reads it.
  late final _router = GrblOriginRouter(
    openLinkGeneration: () => _connection.openLinkGeneration,
  );

  /// Reads what the controller sends, for a test that hands the stack raw
  /// status reports. Their alarm and error text is not read.
  late final _parser = GrblHalBackendParser(
    GrblMessageParser(GrblRealtimeReportParser()),
    _NoAlarmErrorMetadata(),
    link: _connection,
    pendantMode: () => _router.pendantMode,
  );
  late final _plane = SessionMessagePlane(
    sessions: backendSessions(link: () => _connection, router: _router),
  );
  final _performance = MockMachinePerformanceCubit();

  final _connectionStates = StreamController<CncConnectionState>.broadcast(
    sync: true,
  );
  final _status = StreamController<StatusUpdate>.broadcast(sync: true);
  final _loadedProgram = StreamController<LoadedProgramUpdate>.broadcast(
    sync: true,
  );
  final _welcome = StreamController<FirmwareWelcomeUpdate>.broadcast(
    sync: true,
  );
  final _errors = StreamController<ErrorUpdate>.broadcast(sync: true);
  final _bufferStatus = StreamController<BufferStatusUpdate>.broadcast(
    sync: true,
  );
  final _factsStale = StreamController<FactsStaleUpdate>.broadcast(sync: true);
  final _queryAnswered = StreamController<QueryAnsweredUpdate>.broadcast(
    sync: true,
  );
  final _coordinates = StreamController<CoordinateUpdate>.broadcast(sync: true);

  /// Hands what the backend parser read off [message] to the stack's
  /// listeners: the status, and what the message tells of cached facts.
  void _distribute(ControllerMessage message) {
    for (final update in _parser.parse(message)) {
      switch (update) {
        case StatusUpdate():
          _status.add(update);
        case FactsStaleUpdate():
          _factsStale.add(update);
        case QueryAnsweredUpdate():
          _queryAnswered.add(update);
        case CoordinateUpdate():
          _coordinates.add(update);
        default:
      }
    }
  }

  ProgramExecutionState get state => stack.bloc.state;

  StreamSubscription<ProgramExecutionState>? _endings;
  ProgramExecutionState? _lastEnded;

  /// How the run ended: the state it settled to idle from, or the state
  /// itself while it still holds the run, as an unconfirmed stop does.
  ProgramExecutionState get ended =>
      state is ProgramExecutionStopped ? state : _lastEnded ?? state;

  static bool _endsRun(ProgramExecutionState state) => switch (state) {
    ProgramExecutionCompleted() ||
    ProgramExecutionError() ||
    ProgramExecutionInterrupted() ||
    ProgramExecutionStopped(confirmed: true) => true,
    _ => false,
  };

  /// The program lines the sender has fed, in order.
  List<String> get fedLines => [
    for (final command in sent)
      if (command is SystemCommand) command.command,
  ];

  bool hasTask(String id) => stack.hasTask(id);

  void _setConnection(CncConnectionState next) {
    when(() => _connection.state).thenReturn(next);
    _connectionStates.add(next);
    _async.flushMicrotasks();
  }

  /// Opens the link and brings it to operational with the machine idle.
  ///
  /// The lifecycle sends its connect-time queries on becoming operational.
  /// The controller answers them here unless [answerQueries] is false,
  /// which leaves their replies on the way for a test that starts a run in
  /// the same instant.
  void connect({bool answerQueries = true}) {
    _setConnection(
      CncConnected(
        url: _url,
        machineStatus: MachineStatus.idle,
        backend: backend,
      ),
    );
    report(const ActivityIdle());
    if (answerQueries) {
      while (_heldLineBytes.isNotEmpty) {
        acknowledge();
      }
    }
  }

  /// Begins a connection attempt, which holds the phase at connecting.
  void beginConnecting() => _setConnection(const CncTcpConnecting(url: _url));

  /// Closes the link without a request, as a dropped transport does.
  void loseLink() => _setConnection(
    const CncDisconnected(reason: ConnectionBloc.linkLostReason),
  );

  /// Closes the link at the operator's request.
  void disconnect() => _setConnection(const CncDisconnected());

  /// Delivers a status report with the machine in [activity].
  void report(ActivityState activity, {SafetyState safety = const SafetyOk()}) {
    _status.add(
      StatusUpdate(
        status: MachineStatus.idle,
        safetyState: safety,
        activityState: activity,
        capabilities: _capabilitiesIn(activity, safety),
        // A homed machine, so a hold-jog has an envelope to run to.
        isHomed: true,
      ),
    );
    _async.flushMicrotasks();
  }

  /// Lets the transport go quiet until the watchdog signals it stale.
  void goStale() => elapse(stack.watchdog.stalenessThreshold);

  /// Acknowledges the oldest line the controller holds, whoever sent it.
  void acknowledge() {
    if (_heldLineBytes.isNotEmpty) _heldBytes -= _heldLineBytes.removeFirst();
    _distribute(_plane.inbound(_ok));
    _async.flushMicrotasks();
  }

  /// Refuses the oldest line the controller holds, whoever sent it, with
  /// `error:[code]`.
  void refuse(int code) {
    if (_heldLineBytes.isNotEmpty) _heldBytes -= _heldLineBytes.removeFirst();
    _distribute(_plane.inbound('error:$code'));
    _async.flushMicrotasks();
  }

  /// The controller sends [raw]. It passes the message plane and the
  /// grblHAL backend parser, and the status it reports reaches the stack,
  /// so a report that arrives damaged reaches it as the parser reads it.
  void controllerSends(String raw) {
    _distribute(_plane.inbound(raw));
    _async.flushMicrotasks();
  }

  /// The controller reports the machine idle with its planner empty, as
  /// often as the link's record takes to confirm the machine at rest
  /// ([LinkMotionRecord.restConfirmed]).
  void comeToRest() {
    const idleWithPlannerEmpty = '<Idle|MPos:0,0,0|Bf:$_plannerBlocks,1023>';
    controllerSends(idleWithPlannerEmpty);
    controllerSends(idleWithPlannerEmpty);
  }

  /// The controller sends [lines] in one chunk off the transport: each is
  /// read before anything the one before it set off has run.
  void controllerSendsTogether(List<String> lines) {
    for (final raw in lines) {
      if (raw == _ok && _heldLineBytes.isNotEmpty) {
        _heldBytes -= _heldLineBytes.removeFirst();
      }
      _distribute(_plane.inbound(raw));
    }
    _async.flushMicrotasks();
  }

  /// The controller reports [rxBytesAvailable] free bytes in its receive
  /// buffer. The message plane and the runner each learn the capacity
  /// from it, as they do from a status report on a live link.
  void reportBuffer({required int rxBytesAvailable}) {
    _plane.inbound('<Idle|MPos:0,0,0|Bf:$_plannerBlocks,$rxBytesAvailable>');
    _bufferStatus.add(
      BufferStatusUpdate(
        plannerBlocksAvailable: _plannerBlocks,
        rxBytesAvailable: rxBytesAvailable,
      ),
    );
    _async.flushMicrotasks();
  }

  /// Bytes of the unanswered lines the controller holds.
  int get heldBytes => _heldBytes;

  /// Sends [line] as a subsystem other than the run does: a query or a
  /// console command on the link the run feeds. Returns a reader of the
  /// result: null while the line waits for room, then whether it was sent.
  bool? Function() sendFromAnotherSubsystem(String line) {
    bool? result;
    unawaited(
      _communication
          .sendCommand(SystemCommand(line))
          .then((sent) => result = sent),
    );
    _async.flushMicrotasks();

    return () => result;
  }

  /// The controller restarts and prints its banner, as on power-up and
  /// after every reset.
  void reportWelcomeBanner() {
    restartController();
    deliverWelcomeBanner();
  }

  /// The controller restarts, and its banner passes the message plane,
  /// which is where a restart is first known. The banner event itself is
  /// still on its way to its listeners ([deliverWelcomeBanner]), because
  /// it travels apart from the status reports.
  void restartController() {
    _heldLineBytes.clear();
    _heldBytes = 0;
    _plane.inbound(_banner);
    _async.flushMicrotasks();
  }

  /// Delivers the banner event of the last restart to its listeners.
  void deliverWelcomeBanner() {
    _welcome.add(const FirmwareWelcomeUpdate(welcomeMessage: _banner));
    _async.flushMicrotasks();
  }

  /// Reports the program the controller has open, as a controller-paced
  /// backend does, in a snapshot that shows [activity].
  void reportLoadedProgram({ActivityState activity = const ActivityIdle()}) {
    _loadedProgram.add(
      LoadedProgramUpdate(path: _loadedProgramPath, activity: activity),
    );
    _async.flushMicrotasks();
  }

  /// Delivers an error the controller drained, as a controller-paced
  /// backend reports an interpreter fault.
  void reportControllerError(String description) {
    _errors.add(
      ErrorUpdate(errorCode: 0, name: 'error', description: description),
    );
    _async.flushMicrotasks();
  }

  /// Sends [event] to the execution bloc and lets it settle.
  void request(ProgramExecutionEvent event) {
    stack.bloc.add(event);
    _async.flushMicrotasks();
  }

  /// Lets [duration] pass with no report from the controller.
  void elapse(Duration duration) {
    _async.elapse(duration);
    _async.flushMicrotasks();
  }

  Future<void> _dispose() async {
    await _endings?.cancel();
    await stack.dispose();
    _parser.dispose();
    await _connectionStates.close();
    await _status.close();
    await _loadedProgram.close();
    await _welcome.close();
    await _errors.close();
    await _bufferStatus.close();
    await _factsStale.close();
    await _queryAnswered.close();
    await _coordinates.close();
  }
}

/// An alarm and error catalogue with no entries.
class _NoAlarmErrorMetadata extends Mock
    implements AlarmErrorMetadataRepository {
  @override
  Map<int, MachineError> get errorMetadata => const {};
}
