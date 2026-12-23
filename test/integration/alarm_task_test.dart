import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_alarm_error_metadata_repository.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_message_translator.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_backends.dart';
import '../utils/test_mocks.dart';

const _connected = CncConnected(
  url: 'ws://controller.test',
  machineStatus: MachineStatus.alarm,
  backend: ControllerBackend.grblHal,
);

/// The complete report (0x87) carries the alarm code. A status poll
/// carries it only under the alarm-substate bit of `$10`, which a
/// controller may not have set.
const String _completeHomingRequired =
    '<Alarm:11|MPos:0.000,0.000,0.000|FS:0,0>';
const String _plainAlarm = '<Alarm|MPos:0.000,0.000,0.000|FS:0,0>';
const String _idle = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';
const String _completeEStop = '<Alarm:10|MPos:0.000,0.000,0.000|FS:0,0>';
const String _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

/// @spec §spec:alarm-context — the machine-state alarm and e-stop tasks
/// follow the alarm the controller stands in, with its code, for the
/// whole alarm.
///
/// The grblHAL backend parser, the distributor, the machine-state and
/// lifecycle cubits, the setup task reporter, and the task repository are
/// the real components. The controller's lines and the connection are
/// scripted.
void main() {
  late StreamController<ControllerMessage> messages;
  late StreamController<CncConnectionState> connectionStates;
  late MockConnectionBloc connection;
  late GrblHalBackendParser grblParser;
  late MachineMessageDistributor distributor;
  late UserTasksRepositoryImpl tasks;
  late MachineStateCubit machineState;
  late MachineConfigurationCubit configuration;
  late FixtureTableCubit fixtureTable;
  late SystemLifecycleCubit lifecycle;
  late MachineSetupTaskReporter reporter;
  late ControllerFactCache factCache;

  setUp(() async {
    messages = StreamController.broadcast(sync: true);
    connectionStates = StreamController.broadcast(sync: true);
    connection = MockConnectionBloc();
    when(() => connection.stream).thenAnswer((_) => connectionStates.stream);
    when(() => connection.state).thenReturn(const CncDisconnected());

    final communication = MockCommunicationRepository();
    when(() => communication.messageStream).thenAnswer((_) => messages.stream);

    grblParser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      GrblHalAlarmErrorMetadataRepository(communication, link: connection),
      link: connection,
      pendantMode: () => null,
    );
    distributor = MachineMessageDistributor(
      SessionMessageParser(
        backendSessions(link: () => connection, grblHalParser: grblParser),
      ),
      communication,
      PerformanceMonitoringBloc(link: connection),
    );

    final initService = MockMachineInitializationService();
    when(() => initService.isInitializationComplete).thenReturn(true);
    when(() => initService.isCommandGated).thenReturn(false);

    final profiles = MockProfileManagementBloc();
    when(() => profiles.stream).thenAnswer((_) => const Stream.empty());
    when(() => profiles.state).thenReturn(const ProfileManagementEmpty());

    tasks = UserTasksRepositoryImpl();
    machineState = MachineStateCubit(
      distributor,
      link: connection,
      watchdog: stillWatchdog(connection),
    );
    configuration = MachineConfigurationCubit(distributor, link: connection);
    fixtureTable = FixtureTableCubit(
      distributor,
      communication,
      link: connection,
    );
    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initService,
      userTasksRepository: tasks,
      configurationCubit: configuration,
    )..startInitServiceLifecycle();
    factCache = ControllerFactCache(
      link: connection,
      distributor: distributor,
      systemLifecycleCubit: lifecycle,
      communication: communication,
    );
    reporter = MachineSetupTaskReporter(
      factCache: factCache,
      userTasksRepository: tasks,
      systemLifecycleCubit: lifecycle,
      configurationCubit: configuration,
      profileManagementBloc: profiles,
      fixtureTableCubit: fixtureTable,
    );

    when(() => connection.state).thenReturn(_connected);
    connectionStates.add(_connected);
    await pumpEventQueue();
  });

  tearDown(() async {
    reporter.dispose();
    factCache.dispose();
    await lifecycle.close();
    await fixtureTable.close();
    await configuration.close();
    await machineState.close();
    distributor.dispose();
    grblParser.dispose();
    tasks.dispose();
    await connectionStates.close();
    await messages.close();
  });

  Future<void> receive(String line) async {
    messages.add(MessageTranslator.fromRaw(line));
    await pumpEventQueue();
  }

  UserTask? taskWithId(String id) =>
      tasks.getCurrentUserTasks().where((task) => task.id == id).singleOrNull;

  UserTask? alarmTask() => taskWithId(UserTaskIds.stateMachineAlarm);

  List<String> actionIds(UserTask task) =>
      task.actions.map((action) => action.id).toList();

  test('keeps the alarm code through the polls that omit it, leaves with '
      'the alarm, and shows no stale code for the next alarm', () async {
    await receive(_completeHomingRequired);
    expect(alarmTask()?.payload, const AlarmPayload(alarmCode: 11));

    for (var poll = 0; poll < 3; poll++) {
      await receive(_plainAlarm);
      expect(
        alarmTask()?.payload,
        const AlarmPayload(alarmCode: 11),
        reason: 'poll $poll',
      );
      expect(actionIds(alarmTask()!), ['home_alarm'], reason: 'poll $poll');
    }

    await receive(_idle);
    expect(alarmTask(), isNull);

    await receive(_plainAlarm);
    expect(alarmTask(), isNotNull);
    expect(alarmTask()!.payload, isNull);
  });

  test('an e-stop shows the e-stop task with no unlock or homing, and the '
      'alarm task follows the reset', () async {
    await receive(_completeEStop);
    await receive(_plainAlarm);

    expect(alarmTask(), isNull);
    final eStop = taskWithId(UserTaskIds.stateEStop);
    expect(eStop, isNotNull);
    expect(eStop!.dismissible, isFalse);
    expect(eStop.defaultAction.command, isA<SoftResetCommand>());
    expect(
      eStop.actions.map((action) => action.command),
      everyElement(isNot(anyOf(isA<UnlockCommand>(), isA<HomingCommand>()))),
    );

    // The operator releases the switch and resets: the controller restarts
    // into the alarm that homing clears.
    await receive(_banner);
    await receive('ALARM:11');
    await receive(_plainAlarm);

    expect(taskWithId(UserTaskIds.stateEStop), isNull);
    expect(alarmTask()?.payload, const AlarmPayload(alarmCode: 11));
    expect(actionIds(alarmTask()!), ['home_alarm']);
  });
}
