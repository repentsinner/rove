import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/blocs/machine_state_cubit.dart';
import 'package:rove_application/src/services/machine_initialization_service.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../support/in_memory_profile_repository.dart';

class MockConnectionBloc extends Mock implements ConnectionBloc {
  final _controller = StreamController<CncConnectionState>.broadcast();
  CncConnectionState _state = const CncDisconnected();
  int _linkGeneration = 0;

  @override
  Stream<CncConnectionState> get stream => _controller.stream;

  @override
  Stream<CncConnectionState> get connectionStateStream => _controller.stream;

  @override
  CncConnectionState get connectionState => _state;

  @override
  int get linkGeneration => _linkGeneration;

  void emitState(CncConnectionState newState) {
    if (newState.linkOpen && !_state.linkOpen) _linkGeneration++;
    _state = newState;
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockMachineStateCubit extends Mock implements MachineStateCubit {
  final _controller = StreamController<MachineStateState>.broadcast();
  final StatusReportWatchdog _watchdog = StatusReportWatchdog(
    readLinkGeneration: _openLink,
  );

  @override
  Stream<MachineStateState> get stream => _controller.stream;

  @override
  StatusReportWatchdog get watchdog => _watchdog;

  void emitState(MachineStateState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async {
    _watchdog.dispose();
    await _controller.close();
  }
}

class MockMachineStateCubitWithWatchdog extends Mock
    implements MachineStateCubit {
  final StatusReportWatchdog _watchdog;
  final _controller = StreamController<MachineStateState>.broadcast();

  MockMachineStateCubitWithWatchdog(this._watchdog);

  @override
  Stream<MachineStateState> get stream => _controller.stream;

  @override
  StatusReportWatchdog get watchdog => _watchdog;

  @override
  void startWatchdog() => _watchdog.start();

  @override
  void stopWatchdog() => _watchdog.stop();

  void emitState(MachineStateState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async {
    _watchdog.dispose();
    await _controller.close();
  }
}

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class MockMachineInitializationService extends Mock
    implements MachineInitializationService {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class FakeUserTask extends Fake implements UserTask {}

/// One link, open for the whole test.
int? _openLink() => 1;

void main() {
  late MockConnectionBloc mockConnectionBloc;
  late MockMachineStateCubit mockMachineStateCubit;
  late MockMachineInitializationService mockInitService;
  late MockUserTasksRepository mockUserTasksRepo;
  late SystemLifecycleCubit cubit;

  setUpAll(() {
    registerFallbackValue(FakeUserTask());
    registerFallbackValue(<UserTask>[]);
    registerFallbackValue(const ParserStateRequestCommand());
    registerFallbackValue(MessageOrigin.system);
  });

  setUp(() {
    mockConnectionBloc = MockConnectionBloc();
    mockMachineStateCubit = MockMachineStateCubit();
    mockInitService = MockMachineInitializationService();
    mockUserTasksRepo = MockUserTasksRepository();

    // Default initial states
    when(() => mockConnectionBloc.state).thenReturn(const CncDisconnected());
    when(
      () => mockMachineStateCubit.state,
    ).thenReturn(const MachineStateInitial());
    when(() => mockInitService.isInitializationComplete).thenReturn(false);
    when(() => mockInitService.isCommandGated).thenReturn(false);

    cubit = SystemLifecycleCubit(
      connectionBloc: mockConnectionBloc,
      machineStateCubit: mockMachineStateCubit,
      machineInitializationService: mockInitService,
      userTasksRepository: mockUserTasksRepo,
    )..startInitServiceLifecycle();
  });

  /// Tells the lifecycle that the initialization progressed, as the
  /// service does when the backend reports a change.
  void reportInitializationProgress() {
    final listener =
        verify(() => mockInitService.onProgress = captureAny()).captured.last
            as void Function();
    listener();
  }

  tearDown(() async {
    await cubit.close();
    await mockConnectionBloc.dispose();
    await mockMachineStateCubit.dispose();
  });

  group('initial state', () {
    test('starts disconnected', () {
      expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);
    });
  });

  group('phase transitions from connection status', () {
    test('Disconnected → disconnected', () async {
      mockConnectionBloc.emitState(const CncDisconnected(reason: 'lost'));
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);
    });

    test('TcpConnecting → connecting', () async {
      mockConnectionBloc.emitState(const CncTcpConnecting(url: 'ws://test'));
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.connecting);
    });

    test('Connected + init not complete → initializing', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.initializing);
    });

    test('Connected + init complete → operational', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.lifecycle.activityState, isA<ActivityIdle>());
    });
  });

  group('machine state updates while operational', () {
    setUp(() async {
      // Get to operational state
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    });

    test('status change updates lifecycle', () async {
      mockMachineStateCubit.emitState(
        const MachineStateUpdated(
          status: .running,
          activityState: ActivityExecuting(context: ExecutionContext.program),
          capabilities: {
            MachineCapability.canPause,
            MachineCapability.canAbort,
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.lifecycle.activityState, isA<ActivityExecuting>());
    });

    test('operational state carries lastKnown safety/activity', () async {
      // The Status panel's Core Machine Status row reads the top-level
      // lastKnownSafetyState / lastKnownActivityState fields, not the
      // operational variant. Operational must populate them or the panel
      // falls back to "Connect to machine for state information" while
      // connected (regression seen first on the LinuxCNC backend).
      mockMachineStateCubit.emitState(
        const MachineStateUpdated(
          status: .alarm,
          safetyState: SafetyAlarm(),
          activityState: ActivityExecuting(context: ExecutionContext.program),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lastKnownSafetyState, isA<SafetyAlarm>());
      expect(cubit.state.lastKnownActivityState, isA<ActivityExecuting>());
    });

    test('alarm status preserves operational phase', () async {
      mockMachineStateCubit.emitState(
        const MachineStateUpdated(
          status: .alarm,
          safetyState: SafetyAlarm(),
          capabilities: {
            MachineCapability.canClearAlarm,
            MachineCapability.canHome,
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.lifecycle.safetyState, isA<SafetyAlarm>());
      expect(cubit.state.lifecycle.isOperational, isTrue);
    });

    test(
      'machine state initial while connected does not leave operational',
      () async {
        // MachineStateCubit emits initial on clear() — but we're still connected
        mockMachineStateCubit.emitState(const MachineStateInitial());
        await Future<void>.delayed(Duration.zero);

        // Should stay operational (connection is authoritative for phase)
        // The lifecycle shouldn't regress to initializing from a machine
        // state clear — that's driven by connection status
        expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      },
    );
  });

  group('disconnect from operational', () {
    test('returns to disconnected on disconnect', () async {
      // Get to operational
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.operational);

      // Disconnect
      mockConnectionBloc.emitState(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);
    });
  });

  group('readiness timeout', () {
    test(
      'transitions to operational after timeout even if init incomplete',
      () async {
        when(() => mockInitService.isInitializationComplete).thenReturn(false);

        mockConnectionBloc.emitState(
          const CncConnected(
            url: 'ws://test',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.lifecycle.phase, SystemPhase.initializing);

        // Wait for timeout (3 seconds) + buffer
        await Future<void>.delayed(const Duration(seconds: 4));

        expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      },
    );
  });

  group('initialization owed', () {
    const alarmed = MachineStateUpdated(status: .alarm);

    test('a reported machine state is operational while the queries '
        'wait', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);
      when(() => mockInitService.isCommandGated).thenReturn(true);
      when(() => mockMachineStateCubit.state).thenReturn(alarmed);

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .alarm,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.initializationOwed, isTrue);
      expect(cubit.state.initializationCommandGated, isTrue);
    });

    test('the first machine state report ends initializing', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .running,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.initializing);
      expect(cubit.state.initializationOwed, isTrue);

      mockMachineStateCubit.emitState(
        const MachineStateUpdated(status: .running),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.initializationOwed, isTrue);
    });

    test('completion clears what is owed without a phase change', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);
      when(() => mockInitService.isCommandGated).thenReturn(true);
      when(() => mockMachineStateCubit.state).thenReturn(alarmed);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .alarm,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.operational);

      when(() => mockInitService.isCommandGated).thenReturn(false);
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      reportInitializationProgress();

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.initializationOwed, isFalse);
      expect(cubit.state.initializationCommandGated, isFalse);
    });

    test('running a program and jogging are withheld while owed and '
        'granted on completion', () async {
      const idle = MachineStateUpdated(
        status: .idle,
        capabilities: {
          MachineCapability.canRunProgram,
          MachineCapability.canJog,
          MachineCapability.canMdi,
        },
      );
      when(() => mockInitService.isInitializationComplete).thenReturn(false);
      when(() => mockMachineStateCubit.state).thenReturn(idle);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.capabilities, {MachineCapability.canMdi});
      expect(cubit.state.withheldCapabilities, {
        MachineCapability.canRunProgram,
        MachineCapability.canJog,
      });

      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      reportInitializationProgress();

      expect(cubit.state.lifecycle.capabilities, idle.capabilities);
      expect(cubit.state.withheldCapabilities, isEmpty);
    });

    test('a disconnected link owes nothing', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);
      when(() => mockMachineStateCubit.state).thenReturn(alarmed);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .alarm,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      mockConnectionBloc.emitState(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.initializationOwed, isFalse);
    });
  });

  group('readiness timeout cancellation', () {
    test('timeout cancelled on disconnect during initializing', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.initializing);

      // Disconnect before timeout
      mockConnectionBloc.emitState(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);

      // Wait past timeout — should stay disconnected
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);
    });
  });

  group('predicate delegation', () {
    test('structural predicates delegate to lifecycle model', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.isPositionReliable, isTrue);
    });

    test('predicates false when disconnected', () {
      expect(cubit.state.lifecycle.isPositionReliable, isFalse);
    });
  });

  group('disconnect with a real MachineStateCubit', () {
    // The lifecycle cubit, the machine state cubit, and the watchdog are
    // real here: the watchdog is started by one and owned by another, so a
    // mocked machine state cubit cannot show whether a disconnect stops it.
    void runDisconnectCase(
      CncConnectionState disconnectState,
      void Function(MachineStateCubit machineStateCubit) verifyAfter,
    ) {
      fakeAsync((async) {
        final distributor = MockMachineMessageDistributor();
        final statusUpdates = StreamController<StatusUpdate>.broadcast();
        when(
          () => distributor.statusUpdates,
        ).thenAnswer((_) => statusUpdates.stream);
        final machineStateCubit = MachineStateCubit(
          distributor,
          link: mockConnectionBloc,
          watchdog: StatusReportWatchdog(
            readLinkGeneration: () => mockConnectionBloc.openLinkGeneration,
            clock: () => async.getClock(DateTime(2025)).now(),
          ),
        );
        final lifecycle = SystemLifecycleCubit(
          connectionBloc: mockConnectionBloc,
          machineStateCubit: machineStateCubit,
          machineInitializationService: mockInitService,
          userTasksRepository: mockUserTasksRepo,
        );

        when(() => mockInitService.isInitializationComplete).thenReturn(true);
        mockConnectionBloc.emitState(
          const CncConnected(
            url: 'ws://test',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        async.flushMicrotasks();
        machineStateCubit.updateFromStatusUpdate(
          const StatusUpdate(
            status: .idle,
            safetyState: SafetyOk(),
            activityState: ActivityIdle(),
          ),
        );
        async.flushMicrotasks();
        expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);

        mockConnectionBloc.emitState(disconnectState);
        async.flushMicrotasks();
        expect(lifecycle.state.lifecycle.phase, SystemPhase.disconnected);

        async.elapse(machineStateCubit.watchdog.stalenessThreshold * 4);
        verifyAfter(machineStateCubit);

        lifecycle.close();
        machineStateCubit.close();
        statusUpdates.close();
        async.flushMicrotasks();
      });
    }

    for (final (name, disconnectState) in <(String, CncConnectionState)>[
      ('a disconnect', const CncDisconnected()),
      (
        'a connection error',
        const CncConnectionError(reason: .transportFailed),
      ),
    ]) {
      test('$name raises no stale-transport task', () {
        runDisconnectCase(disconnectState, (_) {
          verifyNever(
            () => mockUserTasksRepo.replaceConditionTasks(
              .cncCommunication,
              any(that: isNotEmpty),
            ),
          );
        });
      });

      test('$name clears the machine state', () {
        runDisconnectCase(disconnectState, (machineStateCubit) {
          expect(machineStateCubit.state, const MachineStateInitial());
        });
      });
    }

    /// @spec §spec:derived-state — a connection that reaches operational
    /// shows the same state whatever the previous connection left behind.
    test('a status report delivered after the link closed does not make '
        'the next connection operational', () {
      fakeAsync((async) {
        final distributor = MockMachineMessageDistributor();
        final statusUpdates = StreamController<StatusUpdate>.broadcast();
        when(
          () => distributor.statusUpdates,
        ).thenAnswer((_) => statusUpdates.stream);
        final machineStateCubit = MachineStateCubit(
          distributor,
          link: mockConnectionBloc,
          watchdog: StatusReportWatchdog(
            readLinkGeneration: () => mockConnectionBloc.openLinkGeneration,
            clock: () => async.getClock(DateTime(2025)).now(),
          ),
        );
        final lifecycle = SystemLifecycleCubit(
          connectionBloc: mockConnectionBloc,
          machineStateCubit: machineStateCubit,
          machineInitializationService: mockInitService,
          userTasksRepository: mockUserTasksRepo,
        );
        const alarm = StatusUpdate(
          status: .alarm,
          safetyState: SafetyAlarm(),
          activityState: ActivityIdle(),
        );

        mockConnectionBloc.emitState(
          const CncConnected(
            url: 'ws://test',
            machineStatus: .alarm,
            backend: ControllerBackend.grblHal,
          ),
        );
        async.flushMicrotasks();
        statusUpdates.add(alarm);
        async.flushMicrotasks();
        expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);

        mockConnectionBloc.emitState(const CncDisconnected());
        async.flushMicrotasks();
        // The closed link's last report, distributed after the close.
        statusUpdates.add(alarm);
        async.flushMicrotasks();
        expect(machineStateCubit.state, const MachineStateInitial());

        mockConnectionBloc.emitState(
          const CncConnected(
            url: 'ws://next',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        async.flushMicrotasks();
        expect(lifecycle.state.lifecycle.phase, SystemPhase.initializing);
        expect(lifecycle.state.lastKnownSafetyState, const SafetyOk());

        lifecycle.close();
        machineStateCubit.close();
        statusUpdates.close();
        async.flushMicrotasks();
      });
    });
  });

  group('staleness with a real MachineStateCubit', () {
    // The watchdog reads the phase the lifecycle cubit owns, and the
    // lifecycle cubit reports what the watchdog signals, so both are real.
    late StreamController<StatusUpdate> statusUpdates;
    late MachineStateCubit machineStateCubit;
    late SystemLifecycleCubit lifecycle;

    void build(FakeAsync async) {
      final distributor = MockMachineMessageDistributor();
      statusUpdates = StreamController<StatusUpdate>.broadcast();
      when(
        () => distributor.statusUpdates,
      ).thenAnswer((_) => statusUpdates.stream);
      machineStateCubit = MachineStateCubit(
        distributor,
        link: mockConnectionBloc,
        watchdog: StatusReportWatchdog(
          readLinkGeneration: () => mockConnectionBloc.openLinkGeneration,
          clock: () => async.getClock(DateTime(2025)).now(),
        ),
      );
      lifecycle = SystemLifecycleCubit(
        connectionBloc: mockConnectionBloc,
        machineStateCubit: machineStateCubit,
        machineInitializationService: mockInitService,
        userTasksRepository: mockUserTasksRepo,
      );

      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      async.flushMicrotasks();
      machineStateCubit.updateFromStatusUpdate(
        const StatusUpdate(
          status: .idle,
          safetyState: SafetyOk(),
          activityState: ActivityIdle(),
        ),
      );
      async.flushMicrotasks();
      expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);
    }

    void dispose(FakeAsync async) {
      lifecycle.close();
      machineStateCubit.close();
      statusUpdates.close();
      async.flushMicrotasks();
    }

    /// A hand-over that holds the stale-transport task.
    Matcher staleTaskSet() => contains(
      isA<UserTask>().having((t) => t.id, 'id', UserTaskIds.transportStale),
    );

    test('a machine state change while stale keeps the recovery', () {
      fakeAsync((async) {
        build(async);
        async.elapse(machineStateCubit.watchdog.stalenessThreshold * 2);
        verify(
          () => mockUserTasksRepo.replaceConditionTasks(
            .cncCommunication,
            any(that: staleTaskSet()),
          ),
        ).called(1);
        clearInteractions(mockUserTasksRepo);

        // The phase is re-derived, and stays operational, with no report.
        machineStateCubit.updateFromStatusUpdate(
          const StatusUpdate(
            status: .alarm,
            safetyState: SafetyAlarm(code: 1),
            activityState: ActivityIdle(),
          ),
        );
        async.flushMicrotasks();
        expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);
        expect(machineStateCubit.watchdog.isStale, isTrue);

        statusUpdates.add(
          const StatusUpdate(
            status: .idle,
            safetyState: SafetyOk(),
            activityState: ActivityIdle(),
          ),
        );
        async.flushMicrotasks();

        verify(
          () => mockUserTasksRepo.replaceConditionTasks(
            .cncCommunication,
            any(that: isEmpty),
          ),
        ).called(1);
        expect(machineStateCubit.watchdog.isStale, isFalse);
        dispose(async);
      });
    });

    test('leaving operational for a new handshake raises no stale-transport '
        'task', () {
      fakeAsync((async) {
        build(async);

        mockConnectionBloc.emitState(const CncTcpConnecting(url: 'ws://test'));
        async.flushMicrotasks();
        expect(lifecycle.state.lifecycle.phase, SystemPhase.connecting);

        async.elapse(machineStateCubit.watchdog.stalenessThreshold * 4);

        verifyNever(
          () => mockUserTasksRepo.replaceConditionTasks(
            .cncCommunication,
            any(that: staleTaskSet()),
          ),
        );
        expect(machineStateCubit.watchdog.isStale, isFalse);
        dispose(async);
      });
    });
  });

  group('why the link closed', () {
    test('a lost link carries its reason to the lifecycle state', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      mockConnectionBloc.emitState(
        const CncDisconnected(reason: ConnectionBloc.linkLostReason),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);
      expect(cubit.state.connectionErrorReason, ConnectionBloc.linkLostReason);
    });

    test('a requested disconnect carries none', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      mockConnectionBloc.emitState(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.connectionErrorReason, isNull);
    });

    test('a failed attempt carries its error reason', () async {
      mockConnectionBloc.emitState(
        const CncConnectionError(reason: .noResponse),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        cubit.state.connectionErrorReason,
        ConnectionErrorReason.noResponse.name,
      );
    });
  });

  group('alarm code propagation', () {
    test('alarm code from machine state forwarded to lifecycle', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Machine goes to alarm with alarm code in decomposed state
      mockMachineStateCubit.emitState(
        const MachineStateUpdated(
          status: .alarm,
          safetyState: SafetyAlarm(code: 1),
          capabilities: {
            MachineCapability.canClearAlarm,
            MachineCapability.canHome,
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.alarmCode, 1);
    });
  });

  group('initComplete notification', () {
    test(
      'reported completion transitions from initializing to operational',
      () async {
        when(() => mockInitService.isInitializationComplete).thenReturn(false);

        mockConnectionBloc.emitState(
          const CncConnected(
            url: 'ws://test',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.lifecycle.phase, SystemPhase.initializing);

        // Initialization completes
        when(() => mockInitService.isInitializationComplete).thenReturn(true);
        when(
          () => mockMachineStateCubit.state,
        ).thenReturn(const MachineStateUpdated(status: .idle));
        reportInitializationProgress();
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.lifecycle.phase, SystemPhase.operational);
        expect(cubit.state.lifecycle.activityState, isA<ActivityIdle>());
      },
    );
  });

  group('profileName from the profile repository', () {
    late InMemoryProfileRepository profiles;

    setUp(() async {
      profiles = InMemoryProfileRepository();
      await profiles.addProfile(
        MachineProfile(id: 'a', name: 'My CNC', controllerAddress: 'ws://a'),
      );
      await cubit.close();
      cubit = SystemLifecycleCubit(
        connectionBloc: mockConnectionBloc,
        machineStateCubit: mockMachineStateCubit,
        machineInitializationService: mockInitService,
        userTasksRepository: mockUserTasksRepo,
        profileRepository: profiles,
      )..startInitServiceLifecycle();
    });

    tearDown(() => profiles.dispose());

    test('profileName is null when disconnected', () {
      expect(cubit.state.profileName, isNull);
    });

    test(
      'a profile switch on an open link shows without a phase change',
      () async {
        // Pinned status items and guidance read the name; a switch
        // mid-session re-scopes them to the newly-active profile.
        await profiles.addProfile(
          MachineProfile(id: 'b', name: 'Mill B', controllerAddress: 'ws://b'),
        );
        mockConnectionBloc.emitState(const CncTcpConnecting(url: 'ws://b'));
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.profileName, 'My CNC');

        await profiles.setActiveProfile('b');
        await pumpEventQueue();

        expect(cubit.state.lifecycle.phase, SystemPhase.connecting);
        expect(cubit.state.profileName, 'Mill B');
      },
    );

    test('profileName propagated through connecting phase', () async {
      mockConnectionBloc.emitState(const CncTcpConnecting(url: 'ws://test'));
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.connecting);
      expect(cubit.state.profileName, 'My CNC');
    });

    test('profileName propagated through initializing phase', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.initializing);
      expect(cubit.state.profileName, 'My CNC');
    });

    test('profileName propagated through operational phase', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));

      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.operational);
      expect(cubit.state.profileName, 'My CNC');
    });

    test('profileName cleared on disconnect', () async {
      // Get to operational with a profile name
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.profileName, 'My CNC');

      // Disconnect
      mockConnectionBloc.emitState(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.profileName, isNull);
    });
  });

  group('phase re-evaluation', () {
    test(
      'reported completion while disconnected does not change phase',
      () async {
        // Precondition: cubit starts disconnected
        expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);

        // Simulate init completing while disconnected
        when(() => mockInitService.isInitializationComplete).thenReturn(true);
        when(
          () => mockConnectionBloc.state,
        ).thenReturn(const CncDisconnected());
        reportInitializationProgress();
        await Future<void>.delayed(Duration.zero);

        // Should stay disconnected — cannot skip to operational
        expect(cubit.state.lifecycle.phase, SystemPhase.disconnected);
      },
    );

    test('post-gap re-sync sends parser-state, fixture-offsets, settings '
        'queries when watchdog recovers with large gap', () async {
      final mockCommRepo = MockCommunicationRepository();

      // Rebuild cubit with communication repository and a custom watchdog
      // with very short thresholds for testing
      final testWatchdog = StatusReportWatchdog(
        readLinkGeneration: () => mockConnectionBloc.openLinkGeneration,
        stalenessThreshold: const Duration(milliseconds: 50),
        reconciliationThreshold: const Duration(milliseconds: 100),
      );
      final testMachineStateCubit = MockMachineStateCubitWithWatchdog(
        testWatchdog,
      );
      when(
        () => testMachineStateCubit.state,
      ).thenReturn(const MachineStateInitial());

      when(
        () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
      ).thenAnswer((_) async => true);

      await cubit.close();
      cubit = SystemLifecycleCubit(
        connectionBloc: mockConnectionBloc,
        machineStateCubit: testMachineStateCubit,
        machineInitializationService: mockInitService,
        userTasksRepository: mockUserTasksRepo,
        communicationRepository: mockCommRepo,
      );

      // Get to operational
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => testMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: MachineStatus.idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.operational);

      // Watchdog was started by _transitionToOperational
      // Wait for it to go stale (50ms threshold)
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(testWatchdog.isStale, isTrue);

      // Wait past the reconciliation threshold (100ms total gap)
      await Future<void>.delayed(const Duration(milliseconds: 150));

      // Recover — triggers re-sync because gap > 100ms
      testWatchdog.reportReceived();

      // Verify the typed re-sync commands were sent: fixture offsets +
      // parser state on operational, then parser state + fixture offsets
      // + settings on post-gap re-sync (§spec:residual-grblhal-leakage).
      final captured = verify(
        () => mockCommRepo.sendCommand(
          captureAny(),
          origin: any(named: 'origin'),
        ),
      ).captured;
      expect(captured, [
        const FixtureOffsetsRequestCommand(),
        const ParserStateRequestCommand(),
        const FixtureOffsetsRequestCommand(),
        const ParserStateRequestCommand(),
        const SettingsRequestCommand(),
      ]);

      await testMachineStateCubit.dispose();
      testWatchdog.dispose();
    });

    // A re-sync is owed from the moment the gap ends, and a machine that
    // is moving then refuses the settings dump. The re-sync waits for the
    // machine to come to rest instead of being dropped
    // (§spec:post-gap-resync).
    test('a re-sync owed while the machine moves goes out when it comes to '
        'rest', () async {
      final mockCommRepo = MockCommunicationRepository();
      final testWatchdog = StatusReportWatchdog(
        readLinkGeneration: () => mockConnectionBloc.openLinkGeneration,
        stalenessThreshold: const Duration(milliseconds: 50),
        reconciliationThreshold: const Duration(milliseconds: 100),
      );
      final machineState = MockMachineStateCubitWithWatchdog(testWatchdog);
      when(
        () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
      ).thenAnswer((_) async => true);
      when(
        () => machineState.state,
      ).thenReturn(const MachineStateUpdated(status: MachineStatus.idle));
      await cubit.close();
      cubit = SystemLifecycleCubit(
        connectionBloc: mockConnectionBloc,
        machineStateCubit: machineState,
        machineInitializationService: mockInitService,
        userTasksRepository: mockUserTasksRepo,
        communicationRepository: mockCommRepo,
      );
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      machineState.emitState(
        const MachineStateUpdated(
          status: MachineStatus.running,
          activityState: ActivityExecuting(context: ExecutionContext.program),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      clearInteractions(mockCommRepo);

      await Future<void>.delayed(const Duration(milliseconds: 250));
      testWatchdog.reportReceived();
      await Future<void>.delayed(Duration.zero);
      verifyNever(
        () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
      );

      machineState.emitState(
        const MachineStateUpdated(status: MachineStatus.idle),
      );
      await Future<void>.delayed(Duration.zero);

      final captured = verify(
        () => mockCommRepo.sendCommand(
          captureAny(),
          origin: any(named: 'origin'),
        ),
      ).captured;
      expect(captured, [
        const FixtureOffsetsRequestCommand(),
        const ParserStateRequestCommand(),
        const SettingsRequestCommand(),
      ]);

      await machineState.dispose();
      testWatchdog.dispose();
    });

    // A controller that restarts after initialization owes its
    // configuration again. What it reported before the restart may no
    // longer hold, so the queries for it go out when it settles again
    // (§spec:derived-state). Each holder drops its own copy on the restart.
    test('a configuration owed again asks for the stored positions when the '
        'controller settles', () async {
      final mockCommRepo = MockCommunicationRepository();
      when(
        () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
      ).thenAnswer((_) async => true);
      await cubit.close();
      cubit = SystemLifecycleCubit(
        connectionBloc: mockConnectionBloc,
        machineStateCubit: mockMachineStateCubit,
        machineInitializationService: mockInitService,
        userTasksRepository: mockUserTasksRepo,
        communicationRepository: mockCommRepo,
      )..startInitServiceLifecycle();
      final progress =
          verify(() => mockInitService.onProgress = captureAny()).captured.last
              as void Function();
      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      when(
        () => mockMachineStateCubit.state,
      ).thenReturn(const MachineStateUpdated(status: .idle));
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      clearInteractions(mockCommRepo);

      when(() => mockInitService.isInitializationComplete).thenReturn(false);
      progress();
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.isOperational, isTrue);
      verifyNever(
        () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
      );

      when(() => mockInitService.isInitializationComplete).thenReturn(true);
      progress();
      await Future<void>.delayed(Duration.zero);

      verify(
        () => mockCommRepo.sendCommand(
          const FixtureOffsetsRequestCommand(),
          origin: any(named: 'origin'),
        ),
      ).called(1);
      verify(
        () => mockCommRepo.sendCommand(
          const ParserStateRequestCommand(),
          origin: any(named: 'origin'),
        ),
      ).called(1);
    });

    test('a handshake that begins during initializing is followed', () async {
      when(() => mockInitService.isInitializationComplete).thenReturn(false);
      mockConnectionBloc.emitState(
        const CncConnected(
          url: 'ws://test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.lifecycle.phase, SystemPhase.initializing);

      // The policy is the one authority: the link is handshaking, so the
      // phase is connecting, whatever phase it interrupts.
      mockConnectionBloc.emitState(const CncTcpConnecting(url: 'ws://test'));
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.lifecycle.phase, SystemPhase.connecting);
    });
  });
}
