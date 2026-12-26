import 'dart:async';

import 'package:fake_async/fake_async.dart';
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
import 'package:rove_infrastructure/src/repositories/settings_repository_impl.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../utils/test_backends.dart';
import '../utils/test_mocks.dart';

const _url = 'ws://controller.test';

const _grblHal = CncConnected(
  url: _url,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

const _linuxCnc = CncConnected(
  url: _url,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.linuxCnc,
);

/// The setting both controllers describe, and the one only the first does.
const _sharedSetting = 100;
const _firstOnlySetting = 101;

/// The error code both controllers describe, each in its own words.
const _errorCode = 20;
const _firstErrorText = 'Unsupported command on the first controller';
const _secondErrorText = 'Unsupported command on the second controller';

/// The first controller's answers to `$EG`, `$ES` and `$EE`.
const _firstControllerTables = [
  '[SETTINGGROUP:1|0|General]',
  '[SETTING:$_sharedSetting|1|X steps|step/mm|6|###0.000|||0|0]',
  '[SETTING:$_firstOnlySetting|1|Y steps|step/mm|6|###0.000|||0|0]',
  '[ERRORCODE:$_errorCode||$_firstErrorText]',
];

/// The second controller's answers: fewer settings, other error text.
const _secondControllerTables = [
  '[SETTINGGROUP:1|0|General]',
  '[SETTING:$_sharedSetting|1|X steps|step/mm|6|###0.000|||0|0]',
  '[ERRORCODE:$_errorCode||$_secondErrorText]',
];

/// The table queries the app sends at connect.
const _tableQueries = [r'$EG', r'$ES', r'$EE'];

/// The `ok` that ends the controller's reply to [query].
ControllerMessage _answered(String query) => ControllerMessage(
  content: 'ok',
  type: ControllerMessageType.acknowledgment,
  answeredLine: query,
);

/// @spec §spec:derived-state — a value cached from a controller fact is
/// discarded when the link closes.
///
/// The controller's setting and code tables are keyed by the link
/// generation, and no component clears them. The grblHAL
/// backend parser, the distributor, both metadata repositories and their
/// cubits, the machine-state, configuration and lifecycle cubits, and the
/// machine-state panel are the real components. The controller's lines
/// and the connection are scripted.
void main() {
  late StreamController<ControllerMessage> messages;
  late StreamController<CncConnectionState> connectionStates;
  late MockConnectionBloc connection;
  late GrblHalBackendParser grblParser;
  late MachineMessageDistributor distributor;
  late SettingsRepositoryImpl settingsRepository;
  late SettingsManagementCubit settings;
  late AlarmErrorMetadataCubit codeTables;
  late UserTasksRepositoryImpl tasks;
  late MachineStateCubit machineState;
  late MachineConfigurationCubit configuration;
  late MachineCoordinatesCubit coordinates;
  late MachinePerformanceCubit performance;
  late MachineSafetyCubit safety;
  late MachineSystemInfoCubit systemInfo;
  late SystemLifecycleCubit lifecycle;
  late MockPinsSignalsCubit pinsSignals;
  late MachineStatePanelCubit panel;

  void build(FakeAsync async) {
    messages = StreamController.broadcast(sync: true);
    connectionStates = StreamController.broadcast(sync: true);
    connection = MockConnectionBloc();
    when(() => connection.stream).thenAnswer((_) => connectionStates.stream);
    when(() => connection.state).thenReturn(const CncDisconnected());

    final communication = MockCommunicationRepository();
    when(() => communication.messageStream).thenAnswer((_) => messages.stream);
    when(
      () => communication.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((_) async => true);

    final alarmErrorRepository = GrblHalAlarmErrorMetadataRepository(
      communication,
      link: connection,
    );
    grblParser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      alarmErrorRepository,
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
    settingsRepository = SettingsRepositoryImpl(
      communication,
      distributor,
      link: connection,
    );
    settings = SettingsManagementCubit(
      ManageSettingsUseCase(settingsRepository),
      link: connection,
      eventJournal: EventJournal(),
    );
    codeTables = AlarmErrorMetadataCubit(
      ManageAlarmErrorMetadataUseCase(alarmErrorRepository),
      link: connection,
      eventJournal: EventJournal(),
    );

    final initService = MockMachineInitializationService();
    when(() => initService.isInitializationComplete).thenReturn(true);
    when(() => initService.isCommandGated).thenReturn(false);

    tasks = UserTasksRepositoryImpl();
    machineState = MachineStateCubit(distributor, link: connection);
    configuration = MachineConfigurationCubit(distributor, link: connection);
    coordinates = MachineCoordinatesCubit(distributor, link: connection);
    performance = MachinePerformanceCubit(distributor, link: connection);
    safety = MachineSafetyCubit(distributor, link: connection);
    systemInfo = MachineSystemInfoCubit(distributor, link: connection);
    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initService,
      userTasksRepository: tasks,
      configurationCubit: configuration,
    )..startInitServiceLifecycle();
    // The test reads the Configuration panel; the Status tree's Pins &
    // Signals input stays empty.
    pinsSignals = MockPinsSignalsCubit();
    when(() => pinsSignals.state).thenReturn(const PinsSignalsInitial());
    when(
      () => pinsSignals.stream,
    ).thenAnswer((_) => const Stream<PinsSignalsState>.empty());
    panel = MachineStatePanelCubit(
      lifecycleCubit: lifecycle,
      coordinatesCubit: coordinates,
      performanceCubit: performance,
      safetyCubit: safety,
      settingsCubit: settings,
      configurationCubit: configuration,
      systemInfoCubit: systemInfo,
      pinsSignalsCubit: pinsSignals,
      freshness: FakeReportFreshness(),
    );
    async.elapse(Duration.zero);
  }

  Future<void> dispose() async {
    await panel.close();
    await lifecycle.close();
    await systemInfo.close();
    await safety.close();
    await performance.close();
    await coordinates.close();
    await configuration.close();
    await machineState.close();
    await codeTables.close();
    await settings.close();
    await settingsRepository.dispose();
    distributor.dispose();
    grblParser.dispose();
    tasks.dispose();
    await connectionStates.close();
    await messages.close();
  }

  void run(void Function(FakeAsync async) body) {
    fakeAsync((async) {
      build(async);
      try {
        body(async);
      } finally {
        unawaited(dispose());
        async.flushMicrotasks();
      }
    });
  }

  void setConnection(FakeAsync async, CncConnectionState next) {
    when(() => connection.state).thenReturn(next);
    connectionStates.add(next);
    async.elapse(Duration.zero);
  }

  /// The controller answers the connect-time table queries with [lines].
  void controllerAnswers(FakeAsync async, List<String> lines) {
    for (final line in lines) {
      messages.add(MessageTranslator.fromRaw(line));
    }
    _tableQueries.map(_answered).forEach(messages.add);
    async.elapse(Duration.zero);
  }

  /// The setting ids the Configuration panel shows as editable rows.
  Set<int?> editableSettings() => {
    for (final entry in panel.state.definition?.entries ?? <DefinitionEntry>[])
      if (entry.editable) entry.settingId,
  };

  /// The error text the controller's code table holds for [code].
  String? errorText(int code) => switch (codeTables.state) {
    AlarmErrorMetadataLoaded(:final errorMetadata) =>
      errorMetadata[code]?.description,
    _ => null,
  };

  setUpAll(() {
    registerFallbackValue(const StatusRequestCommand());
    registerFallbackValue(MessageOrigin.system);
  });

  test('closing the link discards the controller settings and code '
      'table', () {
    run((async) {
      setConnection(async, _grblHal);
      controllerAnswers(async, _firstControllerTables);
      expect(editableSettings(), {_sharedSetting, _firstOnlySetting});
      expect(errorText(_errorCode), _firstErrorText);

      setConnection(async, const CncDisconnected());

      expect(editableSettings(), isEmpty);
      expect(settingsRepository.metadata, isEmpty);
      expect(errorText(_errorCode), isNull);
    });
  });

  test('a LinuxCNC link after a grblHAL one shows no grblHAL setting '
      'rows', () {
    run((async) {
      setConnection(async, _grblHal);
      controllerAnswers(async, _firstControllerTables);

      setConnection(async, const CncDisconnected());
      setConnection(async, _linuxCnc);

      expect(editableSettings(), isEmpty);
      expect(errorText(_errorCode), isNull);
    });
  });

  test('a second grblHAL controller shows its own settings and error '
      'text', () {
    run((async) {
      setConnection(async, _grblHal);
      controllerAnswers(async, _firstControllerTables);

      setConnection(async, const CncDisconnected());
      setConnection(async, _grblHal);
      controllerAnswers(async, _secondControllerTables);

      expect(editableSettings(), {_sharedSetting});
      expect(errorText(_errorCode), _secondErrorText);
    });
  });
}
