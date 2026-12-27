import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/empty_alarm_error_metadata.dart';
import '../utils/scripted_link.dart';
import '../utils/test_mocks.dart';

const _connected = CncConnected(
  url: scriptedLinkUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

const String _idleHomed = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|H:1,7>';
const String _idleUnhomed = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|H:0,0>';
const String _idle = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';
const String _home = '<Home|MPos:0.000,0.000,0.000|FS:0,0>';
const String _homingFailed = '<Alarm:8|MPos:0.000,0.000,0.000|FS:0,0>';
const String _homingRequired = '<Alarm:11|MPos:0.000,0.000,0.000|FS:0,0>';

/// grblHAL's refusal of `$H` while homing is not enabled.
const String _homingNotEnabled = 'error:5';

/// @spec §spec:homing, §spec:derived-state — the homing phase follows the
/// controller: a request stays in progress until the controller reports
/// its cycle and then an idle, homed machine, and fails when the
/// controller refuses the home.
///
/// The homing use case, the communication repository and its message
/// plane, the grblHAL backend parser, the distributor, the machine-state
/// and lifecycle cubits, the homing bloc, and the task repository are the
/// real components. The wire and the connection bloc are scripted.
void main() {
  late ScriptedLink link;
  late MockConnectionBloc connection;
  late StreamController<CncConnectionState> connectionStates;
  late GrblHalBackendParser grblParser;
  late MachineMessageDistributor distributor;
  late UserTasksRepositoryImpl tasks;
  late EventJournal journal;
  late MachineStateCubit machineState;
  late MachineConfigurationCubit configuration;
  late FixtureTableCubit fixtureTable;
  late SystemLifecycleCubit lifecycle;
  late HomingBloc homing;
  late TestTimerFactory timers;
  late List<HomingState> seen;
  late StreamSubscription<HomingState> seenSub;

  setUp(() async {
    link = await ScriptedLink.open();
    connectionStates = StreamController.broadcast(sync: true);
    connection = MockConnectionBloc();
    when(() => connection.stream).thenAnswer((_) => connectionStates.stream);
    when(() => connection.state).thenReturn(const CncDisconnected());

    grblParser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      EmptyAlarmErrorMetadata(),
      link: link.connection,
      pendantMode: () => link.router.pendantMode,
    );
    distributor = MachineMessageDistributor(
      grblParser,
      link.communication,
      PerformanceMonitoringBloc(link: link.connection),
    );

    final initService = MockMachineInitializationService();
    when(() => initService.isInitializationComplete).thenReturn(true);
    when(() => initService.isCommandGated).thenReturn(false);

    tasks = UserTasksRepositoryImpl();
    journal = EventJournal();
    machineState = MachineStateCubit(
      distributor,
      link: connection,
      watchdog: stillWatchdog(connection),
    );
    configuration = MachineConfigurationCubit(distributor, link: connection);
    fixtureTable = FixtureTableCubit(
      distributor,
      link.communication,
      link: connection,
    );
    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initService,
      userTasksRepository: tasks,
      configurationCubit: configuration,
    )..startInitServiceLifecycle();

    homing = HomingBloc(
      homingUseCase: HomingUseCase(communicationRepository: link.communication),
      systemLifecycleCubit: lifecycle,
      messageDistributor: distributor,
      userTasksRepository: tasks,
      eventJournal: journal,
      timerFactory: timers = TestTimerFactory(),
    );
    seen = [];
    seenSub = homing.stream.listen(seen.add);

    when(() => connection.state).thenReturn(_connected);
    connectionStates.add(_connected);
    await pumpEventQueue();
  });

  tearDown(() async {
    await seenSub.cancel();
    await homing.close();
    await lifecycle.close();
    await fixtureTable.close();
    await configuration.close();
    await machineState.close();
    distributor.dispose();
    grblParser.dispose();
    await journal.close();
    tasks.dispose();
    await connectionStates.close();
    await link.close();
  });

  Future<void> receive(String line) async {
    link.wire.controllerSays(line);
    await pumpEventQueue();
  }

  Future<void> requestHoming() async {
    homing.add(const HomingRequested());
    await pumpEventQueue();
  }

  int homesSent() => link.lines.where((line) => line == r'$H').length;

  test('a request on a machine homed before it stays in progress until '
      'the controller reports the cycle and then idle and homed', () async {
    await receive(_idleHomed);

    await requestHoming();
    expect(homesSent(), 1);
    expect(homing.state, isA<HomingInProgress>());

    // The send has gone and the controller has not started the cycle.
    await receive(_idleHomed);
    expect(homing.state, isA<HomingInProgress>());

    await receive(_home);
    expect(homing.state, isA<HomingInProgress>());

    await receive('ok');
    await receive(_idleHomed);
    expect(seen.whereType<HomingCompleted>(), hasLength(1));
    expect(homing.state, const HomingIdle());
  });

  test('a cycle reported idle before homed is still in progress', () async {
    await receive(_idleUnhomed);
    await requestHoming();
    await receive(_home);

    await receive(_idle);
    expect(homing.state, isA<HomingInProgress>());

    await receive('ok');
    expect(homing.state, isA<HomingInProgress>());

    await receive(_idleHomed);
    expect(seen.whereType<HomingCompleted>(), hasLength(1));
    expect(homing.state, const HomingIdle());
  });

  test('an alarm during the cycle reads as failed', () async {
    await receive(_idleUnhomed);
    await requestHoming();
    await receive(_home);

    await receive(_homingFailed);

    expect(seen.whereType<HomingFailed>(), hasLength(1));
    expect(seen.whereType<HomingCompleted>(), isEmpty);
    expect(homing.state, const HomingIdle());
  });

  test('a home the controller refuses fails at once, and the control is '
      'offered again', () async {
    await receive(_idleUnhomed);
    await requestHoming();

    await receive(_homingNotEnabled);

    expect(seen.whereType<HomingFailed>(), hasLength(1));
    expect(homing.state, const HomingIdle());
    expect(HomingBloc.canHome(lifecycle.state, homing.state), isTrue);
    expect(
      attentionTasks(journal.state.entries).map((task) => task.id),
      contains(UserTaskIds.joggingHomingFailed),
    );
  });

  test('homing requested from the homing-required alarm completes when '
      'the controller reports the machine homed', () async {
    await receive(_homingRequired);

    await requestHoming();
    expect(homesSent(), 1);
    // The controller stands in the alarm until the cycle starts.
    await receive(_homingRequired);
    expect(homing.state, isA<HomingInProgress>());

    await receive(_home);
    await receive('ok');
    await receive(_idleHomed);

    expect(seen.whereType<HomingFailed>(), isEmpty);
    expect(seen.whereType<HomingCompleted>(), hasLength(1));
  });

  group('an answer to another home command', () {
    /// The ids the Tasks panel would show: the repository's condition
    /// tasks and the journal's event tasks.
    Iterable<String> taskIds() => [
      ...tasks.getCurrentUserTasks(),
      ...attentionTasks(journal.state.entries),
    ].map((task) => task.id);

    test(
      'a late refusal of an attempt past its time ends that attempt',
      () async {
        await receive(_idleUnhomed);
        await requestHoming();
        timers.elapse(HomingBloc.defaultHomingTimeout);
        await pumpEventQueue();
        expect(
          homing.state,
          isA<HomingInProgress>().having(
            (state) => state.pastDeadline,
            'pastDeadline',
            isTrue,
          ),
        );

        // The attempt past its time is still the one in progress, so a
        // second request sends no second home.
        await requestHoming();
        expect(homesSent(), 1);

        await receive(_homingNotEnabled);

        expect(homing.state, const HomingIdle());
        expect(taskIds(), contains(UserTaskIds.joggingHomingFailed));
        expect(taskIds(), isNot(contains(UserTaskIds.homingTimeout)));
      },
    );

    test('a refusal of a home typed at the console does not fail the '
        'attempt', () async {
      await receive(_idleUnhomed);
      await link.communication.sendCommand(
        const SystemCommand(r'$H'),
        origin: MessageOrigin.operator,
      );
      await requestHoming();
      expect(homesSent(), 2);

      await receive(_homingNotEnabled);

      expect(homing.state, isA<HomingInProgress>());
      expect(seen.whereType<HomingFailed>(), isEmpty);
      expect(taskIds(), isNot(contains(UserTaskIds.joggingHomingFailed)));
    });

    test('an acceptance of a home typed at the console does not complete '
        'the attempt', () async {
      await receive(_idle);
      await link.communication.sendCommand(
        const SystemCommand(r'$H'),
        origin: MessageOrigin.operator,
      );
      await requestHoming();

      await receive('ok');

      expect(homing.state, isA<HomingInProgress>());
      expect(seen.whereType<HomingCompleted>(), isEmpty);
    });
  });

  test('a request while homing is refused', () async {
    await receive(_home);
    expect(homing.state, isA<HomingInProgress>());

    await requestHoming();

    expect(homesSent(), 0);
  });
}
