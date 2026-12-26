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
  group('GrblHalInitialization Hold State Detection', () {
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

    /// The condition tasks the initialization last handed over
    /// (§spec:derived-state).
    List<UserTask> handedOver() =>
        (verify(
                  () => mockUserTasksRepository.replaceConditionTasks(
                    .machineInitialization,
                    captureAny(),
                  ),
                ).captured.last
                as Iterable<UserTask>)
            .toList();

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

    /// Helper: emit the answers that end the sequence: a setting, then
    /// the answer to the build info query, the last query.
    void emitBuildInfo() {
      const setting = r'$0=10';
      when(() => mockMessageParser.parseMessage(content: setting)).thenReturn(
        const grblhal.Result<
          grblhal.GrblMessageResult,
          grblhal.GrblMessageParsingError
        >.success(
          grblhal.ConfigurationSettingResult(
            settingNumber: 0,
            value: '10',
            rawString: setting,
          ),
        ),
      );
      messageController.add(
        const ControllerMessage(
          content: setting,
          type: ControllerMessageType.configuration,
        ),
      );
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

    /// Helper: emit a status update message with a given MachineStatus
    void emitStatusMessage(MachineStatus status, {String? rawOverride}) {
      final raw =
          rawOverride ?? '<${status.displayName}|MPos:0.000,0.000,0.000>';
      final msg = ControllerMessage(
        content: raw,
        type: ControllerMessageType.status,
      );
      when(() => mockMessageParser.parseMessage(content: raw)).thenReturn(
        grblhal.Result<
          grblhal.GrblMessageResult,
          grblhal.GrblMessageParsingError
        >.success(
          grblhal.StatusUpdateResult(
            status: grblhal.MachineStatus.values.firstWhere(
              (v) => v.name == status.name,
            ),
            rawString: raw,
          ),
        ),
      );
      messageController.add(msg);
    }

    test(
      'reports UserTask when Hold state detected in first status report',
      () async {
        useCase.startInitializationProcess(initialStatus: .idle);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        emitGrblHalDetected();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        emitStatusMessage(.hold);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final holdTask = handedOver().single;
        expect(
          holdTask.id,
          GrblHalInitializationTaskIds.machineInitializationHoldState,
        );
        expect(holdTask.source, UserTaskSource.machineInitialization);
        expect(holdTask.actions, hasLength(2));
      },
    );

    test('hold state UserTask has Resume and Reset actions', () async {
      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitStatusMessage(.hold);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final holdTask = handedOver().single;
      final actions = holdTask.actions;

      final resumeAction = actions.firstWhere((a) => a.label == 'Resume');
      expect(resumeAction.type, UserTaskActionType.machineCommand);
      expect(resumeAction.command, isA<CycleStartCommand>());

      final resetAction = actions.firstWhere((a) => a.label == 'Reset');
      expect(resetAction.type, UserTaskActionType.machineCommand);
      expect(resetAction.command, isA<SoftResetCommand>());
    });

    test('initialization does not complete while in Hold state', () async {
      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitStatusMessage(.hold);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(useCase.isComplete, isFalse);
    });

    test(
      'initialization continues after state changes from Hold to Idle',
      () async {
        useCase.startInitializationProcess(initialStatus: .idle);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        emitGrblHalDetected();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        emitStatusMessage(
          .hold,

          rawOverride: '<Hold:0|MPos:0.000,0.000,0.000>',
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(useCase.isComplete, isFalse);

        // The hold ends, the queries go out again, and the controller
        // answers them.
        emitStatusMessage(.idle, rawOverride: '<Idle|MPos:0.000,0.000,0.000>');
        emitBuildInfo();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // The hold task leaves with the hold.
        expect(handedOver(), isEmpty);

        // Initialization should now complete (status reported, sequence answered)
        expect(useCase.isComplete, isTrue);
      },
    );

    test(
      'status report triggers grblHAL detection without welcome banner',
      () async {
        // Simulates reconnecting to a Hold-state controller that does not
        // re-send the welcome banner.
        useCase.startInitializationProcess(initialStatus: .idle);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // No emitGrblHalDetected() — skip the welcome banner entirely.
        // Send a Hold status report directly.
        emitStatusMessage(.hold);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // The status report alone should trigger hold detection and
        // grblHAL detection (init progresses past the welcome gate).
        final holdTask = handedOver().single;
        expect(
          holdTask.id,
          GrblHalInitializationTaskIds.machineInitializationHoldState,
        );
      },
    );

    test('no hold UserTask reported when status is Idle', () async {
      useCase.startInitializationProcess(initialStatus: .idle);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitGrblHalDetected();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      emitStatusMessage(.idle);
      emitBuildInfo();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // No hold task was ever handed over.
      final handOvers = verify(
        () => mockUserTasksRepository.replaceConditionTasks(
          .machineInitialization,
          captureAny(),
        ),
      ).captured.cast<Iterable<UserTask>>();
      expect(handOvers.expand((tasks) => tasks), isEmpty);

      // Initialization should complete normally (status reported, sequence answered)
      expect(useCase.isComplete, isTrue);
    });
  });
}
