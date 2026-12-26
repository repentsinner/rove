import 'dart:async';

import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockSettingsRepository extends Mock implements SettingsRepository {}

class MockAlarmErrorMetadataRepository extends Mock
    implements AlarmErrorMetadataRepository {}

class MockGrblMessageParser extends Mock implements grblhal.GrblMessageParser {}

void main() {
  group('GrblHalInitialization Nonstandard Port Advisory', () {
    late GrblHalInitialization useCase;
    late MockCommunicationRepository mockCommunicationRepository;
    late MockUserTasksRepository mockUserTasksRepository;
    late MockSettingsRepository mockSettingsRepository;
    late MockAlarmErrorMetadataRepository mockAlarmErrorRepository;
    late MockGrblMessageParser mockMessageParser;
    late StreamController<ControllerMessage> messageController;
    setUpAll(() {
      registerFallbackValue(const StatusRequestCommand());
      registerFallbackValue(
        UserTask(
          id: '',
          type: .error,
          source: .machineState,
          title: '',
          description: '',
          defaultAction: dismissAction,
        ),
      );
    });

    setUp(() {
      mockCommunicationRepository = MockCommunicationRepository();
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);
      mockUserTasksRepository = MockUserTasksRepository();
      mockSettingsRepository = MockSettingsRepository();
      mockAlarmErrorRepository = MockAlarmErrorMetadataRepository();
      mockMessageParser = MockGrblMessageParser();
      messageController = StreamController<ControllerMessage>.broadcast();

      when(
        () => mockCommunicationRepository.messageStream,
      ).thenAnswer((_) => messageController.stream);

      const successResult = Result<void, String>.success(null);
      when(
        () => mockSettingsRepository.requestMetadata(),
      ).thenAnswer((_) async => successResult);
      when(
        () => mockSettingsRepository.requestGroups(),
      ).thenAnswer((_) async => successResult);
      when(
        () => mockAlarmErrorRepository.requestAlarmMetadata(),
      ).thenAnswer((_) async => successResult);
      when(
        () => mockAlarmErrorRepository.requestErrorMetadata(),
      ).thenAnswer((_) async => successResult);

      useCase = GrblHalInitialization(
        mockUserTasksRepository,
        mockCommunicationRepository,
        mockSettingsRepository,
        mockAlarmErrorRepository,
        mockMessageParser,
      );
    });

    tearDown(() {
      useCase.dispose();
      messageController.close();
    });

    /// The port advisory in the condition tasks the initialization last
    /// handed over, or null when they hold none.
    UserTask? advisory() {
      final handOvers = verify(
        () => mockUserTasksRepository.replaceConditionTasks(
          .machineInitialization,
          captureAny(),
        ),
      ).captured;
      for (final task in handOvers.last as Iterable<UserTask>) {
        if (task.id == GrblHalInitializationTaskIds.nonstandardPortAdvisory) {
          return task;
        }
      }
      return null;
    }

    /// Helper: emit a grblHAL welcome detection message
    void emitGrblHalDetected() {
      const raw = 'GrblHAL 1.1f';
      const msg = ControllerMessage(
        content: raw,
        type: ControllerMessageType.welcome,
      );
      when(() => mockMessageParser.parseMessage(content: raw)).thenReturn(
        const grblhal.Result<
          grblhal.GrblMessageResult,
          grblhal.GrblMessageParsingError
        >.success(
          grblhal.GrblHalDetectedResult(version: '1.1f', rawString: raw),
        ),
      );
      messageController.add(msg);
    }

    /// Helper: emit a configuration setting message ($N=V)
    void emitConfigSetting(int settingNumber, String value) {
      final raw = '\$$settingNumber=$value';
      final msg = ControllerMessage(
        content: raw,
        type: ControllerMessageType.configuration,
      );
      when(() => mockMessageParser.parseMessage(content: raw)).thenReturn(
        grblhal.Result<
          grblhal.GrblMessageResult,
          grblhal.GrblMessageParsingError
        >.success(
          grblhal.ConfigurationSettingResult(
            settingNumber: settingNumber,
            value: value,
            rawString: raw,
          ),
        ),
      );
      messageController.add(msg);
    }

    /// Helper: emit the answer to the build info query, the last query
    /// of the sequence.
    void emitBuildInfo() {
      const raw = '[VER:1.1f.20240101:]';
      when(() => mockMessageParser.parseMessage(content: raw)).thenReturn(
        const grblhal.Result<
          grblhal.GrblMessageResult,
          grblhal.GrblMessageParsingError
        >.success(
          grblhal.SystemInfoUpdatedResult(
            systemInfo: {'VER': '1.1f.20240101'},
            rawString: raw,
          ),
        ),
      );
      messageController.add(
        const ControllerMessage(
          content: raw,
          type: ControllerMessageType.other,
        ),
      );
    }

    /// Helper: emit a status update to trigger init completion
    void emitStatusIdle() {
      const raw = '<Idle|MPos:0.000,0.000,0.000>';
      const msg = ControllerMessage(
        content: raw,
        type: ControllerMessageType.status,
      );
      when(() => mockMessageParser.parseMessage(content: raw)).thenReturn(
        const grblhal.Result<
          grblhal.GrblMessageResult,
          grblhal.GrblMessageParsingError
        >.success(grblhal.StatusUpdateResult(status: .idle, rawString: raw)),
      );
      messageController.add(msg);
    }

    test('no advisory when \$307 matches connected port', () async {
      when(
        () => mockCommunicationRepository.getConnectionUrl(),
      ).thenAnswer((_) async => 'ws://192.168.5.1:81');

      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitConfigSetting(307, '81');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitBuildInfo();
      emitStatusIdle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isTrue);

      // No port advisory should be reported
      expect(advisory(), isNull);
    });

    test('advisory created when \$307 differs from connected port', () async {
      when(
        () => mockCommunicationRepository.getConnectionUrl(),
      ).thenAnswer((_) async => 'ws://192.168.5.1:81');

      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Sienci SLB default: $307=80, but connected on 81
      emitConfigSetting(307, '80');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitBuildInfo();
      emitStatusIdle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isTrue);

      final task = advisory()!;

      expect(task.type, UserTaskType.warning);
      expect(task.source, UserTaskSource.machineInitialization);
      expect(task.defaultAction.type, UserTaskActionType.dismiss);
      expect(task.description, contains('81'));
      expect(task.description, contains('80'));
    });

    test('no advisory when \$307 not received (older firmware)', () async {
      when(
        () => mockCommunicationRepository.getConnectionUrl(),
      ).thenAnswer((_) async => 'ws://192.168.5.1:81');

      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Send other settings but not $307
      emitConfigSetting(10, '${GrblHalInitialization.statusReportMask}');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitBuildInfo();
      emitStatusIdle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isTrue);

      expect(advisory(), isNull);
    });

    test('connected URL with no explicit port defaults to 80', () async {
      // ws://192.168.5.1 has no port — default WebSocket port is 80
      when(
        () => mockCommunicationRepository.getConnectionUrl(),
      ).thenAnswer((_) async => 'ws://192.168.5.1');

      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // $307=80 matches the default port 80 — no advisory
      emitConfigSetting(307, '80');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitBuildInfo();
      emitStatusIdle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isTrue);

      expect(advisory(), isNull);
    });

    test('advisory when no explicit port and \$307 is not 80', () async {
      // ws://192.168.5.1 defaults to port 80
      when(
        () => mockCommunicationRepository.getConnectionUrl(),
      ).thenAnswer((_) async => 'ws://192.168.5.1');

      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // $307=81 but connected on implicit port 80
      emitConfigSetting(307, '81');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitBuildInfo();
      emitStatusIdle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isTrue);

      final task = advisory()!;

      expect(task.type, UserTaskType.warning);
      expect(task.description, contains('80'));
      expect(task.description, contains('81'));
    });

    test('no advisory when connection URL is null', () async {
      when(
        () => mockCommunicationRepository.getConnectionUrl(),
      ).thenAnswer((_) async => null);

      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitConfigSetting(307, '81');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitBuildInfo();
      emitStatusIdle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isTrue);

      expect(advisory(), isNull);
    });
  });
}
