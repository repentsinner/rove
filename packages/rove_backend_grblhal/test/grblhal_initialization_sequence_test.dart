import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// Repository-based tests for GrblHalInitialization
///
/// These tests ensure that the domain use case correctly uses repository pattern
/// following Clean Architecture principles. The use case should interact with
/// domain repositories rather than directly with infrastructure providers.
class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockSettingsRepository extends Mock implements SettingsRepository {}

class MockAlarmErrorMetadataRepository extends Mock
    implements AlarmErrorMetadataRepository {}

class MockGrblMessageParser extends Mock implements grblhal.GrblMessageParser {}

void main() {
  group('GrblHalInitialization Repository-Based Tests', () {
    late GrblHalInitialization useCase;
    late MockUserTasksRepository mockUserTasksRepository;
    late MockCommunicationRepository mockCommunicationRepository;
    late MockSettingsRepository mockSettingsRepository;
    late MockAlarmErrorMetadataRepository mockAlarmErrorRepository;
    late MockGrblMessageParser mockMessageParser;

    setUpAll(() {
      registerFallbackValue(const StatusRequestCommand());
    });

    setUp(() {
      mockUserTasksRepository = MockUserTasksRepository();
      mockCommunicationRepository = MockCommunicationRepository();
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);
      mockSettingsRepository = MockSettingsRepository();
      mockAlarmErrorRepository = MockAlarmErrorMetadataRepository();
      mockMessageParser = MockGrblMessageParser();

      // Stub all repository methods called by executeInitializationSequence.
      // Previously auto-stubbed by @GenerateNiceMocks; plain Mock returns null.
      when(
        () => mockSettingsRepository.requestMetadata(),
      ).thenAnswer((_) async => const Result.success(null));
      when(
        () => mockSettingsRepository.requestGroups(),
      ).thenAnswer((_) async => const Result.success(null));
      when(
        () => mockAlarmErrorRepository.requestAlarmMetadata(),
      ).thenAnswer((_) async => const Result.success(null));
      when(
        () => mockAlarmErrorRepository.requestErrorMetadata(),
      ).thenAnswer((_) async => const Result.success(null));

      useCase = GrblHalInitialization(
        mockUserTasksRepository,
        mockCommunicationRepository,
        mockSettingsRepository,
        mockAlarmErrorRepository,
        mockMessageParser,
      );
    });

    group('Initialization Sequence Repository Pattern', () {
      test(
        'executes complete grblHAL initialization sequence using repositories',
        () {
          // Act: Execute initialization sequence using repositories
          useCase.executeInitializationSequence();

          // Verify repository methods called in correct order:
          verifyInOrder([
            // Metadata requests, so the settings arrive with their
            // descriptions known
            () => mockSettingsRepository.requestMetadata(),
            () => mockSettingsRepository.requestGroups(),
            () => mockAlarmErrorRepository.requestAlarmMetadata(),
            () => mockAlarmErrorRepository.requestErrorMetadata(),
            // Configure comprehensive status reporting
            () => mockCommunicationRepository.sendCommand(
              const SettingUpdateCommand(
                settingNumber: 10,
                value: '${GrblHalInitialization.statusReportMask}',
              ),
            ),
            // Machine settings query
            () => mockCommunicationRepository.sendCommand(
              const SettingsRequestCommand(),
            ),
            // Build info last: its answer marks the end of the sequence
            () => mockCommunicationRepository.sendCommand(
              const BuildInfoRequestCommand(),
            ),
          ]);

          // Verify no additional repository calls were made
          verifyNoMoreInteractions(mockSettingsRepository);
          verifyNoMoreInteractions(mockAlarmErrorRepository);
        },
      );
    });

    group('the status report mask', () {
      /// The alarm code is read from the status report's `Alarm:N` field
      /// (§spec:alarm-context), which grblHAL sends only with mask bit 10
      /// (alarm substate) set.
      test('asks for the alarm substate in every status report', () {
        useCase.executeInitializationSequence();

        final mask = verify(
          () => mockCommunicationRepository.sendCommand(
            captureAny(that: isA<SettingUpdateCommand>()),
          ),
        ).captured.cast<SettingUpdateCommand>().single;
        const alarmSubstate = 1 << 10;
        expect(mask.settingNumber, 10);
        expect(int.parse(mask.value) & alarmSubstate, alarmSubstate);
      });
    });

    group('what the sequence sends', () {
      /// The sequence sends its own queries as typed commands, which the
      /// grblHAL translator renders, and asks the settings and alarm
      /// repositories for the metadata they own. It sends nothing else.
      test('sends its own queries as typed commands and nothing else', () {
        useCase.executeInitializationSequence();

        // The sequence's own queries
        verify(
          () => mockCommunicationRepository.sendCommand(
            const BuildInfoRequestCommand(),
          ),
        ).called(1);

        // Settings metadata, and the status report mask and settings dump
        verify(() => mockSettingsRepository.requestMetadata()).called(1);
        verify(() => mockSettingsRepository.requestGroups()).called(1);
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

        // Alarm/Error operations
        verify(() => mockAlarmErrorRepository.requestAlarmMetadata()).called(1);
        verify(() => mockAlarmErrorRepository.requestErrorMetadata()).called(1);

        // Nothing else crosses the command seam.
        verifyNoMoreInteractions(mockCommunicationRepository);
      });
    });

    group('Dispose Cleanup', () {
      test('dispose hands over no machineInitialization task', () {
        useCase.dispose();

        final handOvers = verify(
          () => mockUserTasksRepository.replaceConditionTasks(
            .machineInitialization,
            captureAny(),
          ),
        ).captured;
        expect(handOvers.last, isEmpty);
      });
    });

    group('Initialization Completion Predicate', () {
      setUp(() {
        when(
          () => mockCommunicationRepository.messageStream,
        ).thenAnswer((_) => const Stream.empty());
        when(
          () => mockCommunicationRepository.getConnectionUrl(),
        ).thenAnswer((_) async => null);
        useCase.startInitializationProcess(initialStatus: .idle);
      });

      test('does not complete on settings alone', () {
        useCase.notifyStatusMessageReceived();
        useCase.notifyConfigurationMessageReceived();

        expect(useCase.isComplete, isFalse);
      });

      test('does not complete on a status report alone', () {
        useCase.notifyStatusMessageReceived();

        expect(useCase.isComplete, isFalse);
      });

      test('does not complete on the answered sequence with no status '
          'report', () {
        useCase.notifyConfigurationMessageReceived();
        useCase.notifyBuildInfoReceived();

        expect(useCase.isComplete, isFalse);
      });

      test('completes when the status is reported and the sequence is '
          'answered, whichever settings the answers held', () {
        useCase.notifyStatusMessageReceived();
        // One setting, and not a travel limit.
        useCase.notifyConfigurationMessageReceived();
        useCase.notifyBuildInfoReceived();

        expect(useCase.isComplete, isTrue);
      });

      test('a build info answer with no setting before it is a refusal, '
          'not a completion', () {
        useCase.notifyStatusMessageReceived();

        useCase.notifyBuildInfoReceived();

        expect(useCase.isComplete, isFalse);
      });

      test('ignores a build info answer that arrives while no queries are '
          'out', () {
        useCase.dispose();
        useCase.startInitializationProcess(initialStatus: .running);
        useCase.notifyStatusMessageReceived();

        useCase.notifyBuildInfoReceived();

        expect(useCase.isComplete, isFalse);
      });
    });
  });
}
