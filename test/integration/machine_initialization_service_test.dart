import 'dart:async';

import 'package:grblhal_protocol/grblhal_protocol.dart' as grbl;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:rove_backend_grblhal/src/grblhal_initializer.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_initializer.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockSettingsRepository extends Mock implements SettingsRepository {}

class MockAlarmErrorMetadataRepository extends Mock
    implements AlarmErrorMetadataRepository {}

class MockGrblMessageParser extends Mock implements grbl.GrblMessageParser {}

class MockMachineStatusService extends Mock implements StatusPoller {}

class FakeUserTask extends Fake implements UserTask {}

void main() {
  group('MachineInitializationService Integration Tests', () {
    late MachineInitializationService service;
    late MockCommunicationRepository mockCommunicationRepository;
    late MockUserTasksRepository mockProblemsRepository;
    late MockSettingsRepository mockSettingsRepository;
    late MockAlarmErrorMetadataRepository mockAlarmErrorRepository;
    late MockGrblMessageParser mockMessageParser;
    late MockMachineStatusService mockMachineStatusService;
    late StreamController<CncConnectionState> connectionStateController;
    setUpAll(() {
      registerFallbackValue(const StatusRequestCommand());
      registerFallbackValue(FakeUserTask());
      registerFallbackValue(<UserTask>[]);
      registerFallbackValue(UserTaskSource.machineInitialization);
    });

    setUp(() {
      mockCommunicationRepository = MockCommunicationRepository();
      mockProblemsRepository = MockUserTasksRepository();
      mockSettingsRepository = MockSettingsRepository();
      mockAlarmErrorRepository = MockAlarmErrorMetadataRepository();
      mockMessageParser = MockGrblMessageParser();
      mockMachineStatusService = MockMachineStatusService();
      connectionStateController =
          StreamController<CncConnectionState>.broadcast();

      // Setup mock behavior
      when(
        () => mockCommunicationRepository.messageStream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);
      when(
        () => mockCommunicationRepository.isConnected(),
      ).thenAnswer((_) async => true);
      when(
        () => mockMachineStatusService.startStatusUpdates(),
      ).thenAnswer((_) async => true);
      when(() => mockMachineStatusService.stopStatusUpdates()).thenReturn(true);

      // Stub domain repository methods called during initialization sequence
      final successResult = Result<void, String>.success(null);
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

      service = MachineInitializationService(connectionStateController.stream, [
        GrblHalInitializer(
          userTasksRepository: mockProblemsRepository,
          communicationRepository: mockCommunicationRepository,
          settingsRepository: mockSettingsRepository,
          alarmErrorRepository: mockAlarmErrorRepository,
          messageParser: mockMessageParser,
        ),
        const LinuxCncInitializer(),
      ], mockMachineStatusService);
    });

    tearDown(() {
      connectionStateController.close();
      service.dispose();
    });

    test('should start watching connection state changes', () {
      // Act
      service.startWatching();

      // Assert
      expect(service.isInitializationActive, isFalse);
    });

    test(
      'should trigger initialization when connection is established',
      () async {
        // Arrange
        service.startWatching();
        final connectedState = CncConnected(
          url: 'ws://localhost:8080',
          machineStatus: .idle,
          deviceInfo: 'Test Device',
          backend: ControllerBackend.grblHal,
        );

        // Act
        connectionStateController.add(connectedState);
        await Future.delayed(
          const Duration(milliseconds: 100),
        ); // Allow stream processing

        // Assert
        expect(service.isInitializationActive, isTrue);
        expect(service.isInitializationComplete, isFalse);
      },
    );

    test('should stop initialization when connection is lost', () async {
      // Arrange
      service.startWatching();

      // First establish connection
      final connectedState = CncConnected(
        url: 'ws://localhost:8080',
        machineStatus: .idle,
        deviceInfo: 'Test Device',
        backend: ControllerBackend.grblHal,
      );
      connectionStateController.add(connectedState);
      await Future.delayed(const Duration(milliseconds: 10));

      expect(service.isInitializationActive, isTrue);

      // Act - disconnect
      final disconnectedState = CncDisconnected();
      connectionStateController.add(disconnectedState);
      await Future.delayed(const Duration(milliseconds: 10));

      // Assert
      expect(service.isInitializationActive, isFalse);
    });

    test('should stop initialization on connection error', () async {
      // Arrange
      service.startWatching();

      // First establish connection
      final connectedState = CncConnected(
        url: 'ws://localhost:8080',
        machineStatus: .idle,
        deviceInfo: 'Test Device',
        backend: ControllerBackend.grblHal,
      );
      connectionStateController.add(connectedState);
      await Future.delayed(const Duration(milliseconds: 10));

      expect(service.isInitializationActive, isTrue);

      // Act - error state
      final errorState = CncConnectionError(
        reason: .transportFailed,
        url: 'ws://localhost:8080',
      );
      connectionStateController.add(errorState);
      await Future.delayed(const Duration(milliseconds: 10));

      // Assert
      expect(service.isInitializationActive, isFalse);
    });

    test(
      'should send initialization commands through communication repository',
      () async {
        // Arrange
        service.startWatching();
        final connectedState = CncConnected(
          url: 'ws://localhost:8080',
          machineStatus: .idle,
          deviceInfo: 'Test Device',
          backend: ControllerBackend.grblHal,
        );

        // Act
        connectionStateController.add(connectedState);
        await Future.delayed(const Duration(milliseconds: 10));

        // Assert - verify initialization commands were sent through domain repositories
        // The initialization sequence uses domain repositories instead of direct sendCommand
        verify(
          () => mockCommunicationRepository.sendCommand(
            const CompleteReportCommand(),
          ),
        ).called(1);
        verify(() => mockSettingsRepository.requestMetadata()).called(1);
        verify(() => mockSettingsRepository.requestGroups()).called(1);
        verify(() => mockAlarmErrorRepository.requestAlarmMetadata()).called(1);
        verify(() => mockAlarmErrorRepository.requestErrorMetadata()).called(1);
        verify(
          () => mockCommunicationRepository.sendCommand(
            const SettingUpdateCommand(
              settingNumber: 10,
              value: '${GrblHalInitialization.statusReportMask}',
            ),
          ),
        ).called(1);
        verify(
          () => mockCommunicationRepository.sendCommand(
            const SettingsRequestCommand(),
          ),
        ).called(1);
        verify(
          () => mockCommunicationRepository.sendCommand(
            const BuildInfoRequestCommand(),
          ),
        ).called(1);
      },
    );

    test(
      'should ignore connecting state without starting initialization',
      () async {
        // Arrange
        service.startWatching();
        final connectingState = CncTcpConnecting(url: 'ws://localhost:8080');

        // Act
        connectionStateController.add(connectingState);
        await Future.delayed(const Duration(milliseconds: 10));

        // Assert - initialization should not start
        expect(service.isInitializationActive, isFalse);
        verifyNever(
          () => mockCommunicationRepository.sendCommand(
            const CompleteReportCommand(),
          ),
        );
      },
    );

    test(
      'should handle multiple rapid connection state changes gracefully',
      () async {
        // Arrange
        service.startWatching();

        // Act - rapid state changes
        connectionStateController.add(
          CncTcpConnecting(url: 'ws://localhost:8080'),
        );
        connectionStateController.add(
          CncConnected(
            url: 'ws://localhost:8080',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        connectionStateController.add(CncDisconnected());
        connectionStateController.add(
          CncConnected(
            url: 'ws://localhost:8081',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );

        await Future.delayed(const Duration(milliseconds: 50));

        // Assert - should end up with active initialization for final connection
        expect(service.isInitializationActive, isTrue);
      },
    );

    group('command-gated initialization', () {
      late StreamController<ControllerMessage> messageController;

      setUp(() {
        messageController = StreamController<ControllerMessage>.broadcast(
          sync: true,
        );
        when(
          () => mockCommunicationRepository.messageStream,
        ).thenAnswer((_) => messageController.stream);

        // Stub UserTasks repository
        when(
          () => mockProblemsRepository.clearUserTasksBySource(any()),
        ).thenReturn(null);
        when(
          () => mockProblemsRepository.reportUserTask(any()),
        ).thenReturn(null);
        when(
          () => mockProblemsRepository.clearUserTask(any()),
        ).thenReturn(null);
      });

      tearDown(() {
        messageController.close();
      });

      test('Door connection gates init, Idle transition fires init', () async {
        service.startWatching();

        // Connect with the safety door open
        connectionStateController.add(
          const CncConnected(
            url: 'ws://localhost:8080',
            machineStatus: .door,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future.delayed(const Duration(milliseconds: 50));

        // Should be active but gated — $ commands not sent
        expect(service.isInitializationActive, isTrue);
        expect(service.isCommandGated, isTrue);
        // 0x87 real-time poll IS sent (works in all states)
        verify(
          () => mockCommunicationRepository.sendCommand(
            const CompleteReportCommand(),
          ),
        ).called(1);
        // $ commands are NOT sent
        verifyNever(
          () => mockCommunicationRepository.sendCommand(
            const SettingsRequestCommand(),
          ),
        );

        // The door task is handed over as the one condition task.
        final handedOver = verify(
          () => mockProblemsRepository.replaceConditionTasks(
            UserTaskSource.machineInitialization,
            captureAny(),
          ),
        ).captured;
        expect((handedOver.last as Iterable<UserTask>).map((task) => task.id), [
          GrblHalInitializationTaskIds.machineInitializationDoorOpen,
        ]);
        // Status polling does not wait for the queries.
        verify(() => mockMachineStatusService.startStatusUpdates()).called(1);

        // Reset for transition check
        clearInteractions(mockCommunicationRepository);
        clearInteractions(mockSettingsRepository);

        // Simulate status transition to Idle
        when(
          () => mockMessageParser.parseMessage(content: any(named: 'content')),
        ).thenReturn(
          grbl.Result.success(
            grbl.StatusUpdateResult(
              status: grbl.MachineStatus.idle,
              rawString: '<Idle|>',
            ),
          ),
        );
        messageController.add(
          const ControllerMessage(
            content: '<Idle|>',
            type: ControllerMessageType.status,
          ),
        );

        // The queries go out. The one complete report went at start.
        verify(
          () => mockCommunicationRepository.sendCommand(
            const SettingsRequestCommand(),
          ),
        ).called(1);
        expect(service.isCommandGated, isFalse);
      });

      test('Idle connection does not gate — init fires immediately', () async {
        service.startWatching();

        connectionStateController.add(
          const CncConnected(
            url: 'ws://localhost:8080',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future.delayed(const Duration(milliseconds: 50));

        expect(service.isCommandGated, isFalse);
        verify(
          () => mockCommunicationRepository.sendCommand(
            const CompleteReportCommand(),
          ),
        ).called(1);
      });
    });

    test('should dispose properly and clean up resources', () {
      // Arrange
      service.startWatching();

      // Act
      service.dispose();

      // Assert - should not crash and should clean up
      expect(service.isInitializationActive, isFalse);

      // Verify no further processing happens after disposal
      connectionStateController.add(
        CncConnected(
          url: 'ws://localhost:8080',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );

      expect(service.isInitializationActive, isFalse);
    });
  });
}
