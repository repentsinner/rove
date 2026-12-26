import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockSettingsRepository extends Mock implements SettingsRepository {}

class MockAlarmErrorMetadataRepository extends Mock
    implements AlarmErrorMetadataRepository {}

class MockGrblMessageParser extends Mock implements grblhal.GrblMessageParser {}

class FakeUserTask extends Fake implements UserTask {}

void main() {
  late GrblHalInitialization useCase;
  late MockUserTasksRepository mockUserTasks;
  late MockCommunicationRepository mockComm;
  late MockSettingsRepository mockSettings;
  late MockAlarmErrorMetadataRepository mockAlarmError;
  late MockGrblMessageParser mockParser;
  late StreamController<ControllerMessage> messageController;

  setUpAll(() {
    registerFallbackValue(const StatusRequestCommand());
    registerFallbackValue(FakeUserTask());
    registerFallbackValue(<UserTask>[]);
    registerFallbackValue(UserTaskSource.machineInitialization);
  });

  setUp(() {
    mockUserTasks = MockUserTasksRepository();
    mockComm = MockCommunicationRepository();
    when(() => mockComm.sendCommand(any())).thenAnswer((_) async => true);
    mockSettings = MockSettingsRepository();
    mockAlarmError = MockAlarmErrorMetadataRepository();
    mockParser = MockGrblMessageParser();
    messageController = StreamController<ControllerMessage>.broadcast(
      sync: true,
    );

    when(
      () => mockComm.messageStream,
    ).thenAnswer((_) => messageController.stream);

    // Stub repository methods for init sequence
    when(
      () => mockSettings.requestMetadata(),
    ).thenAnswer((_) async => const Result.success(null));
    when(
      () => mockSettings.requestGroups(),
    ).thenAnswer((_) async => const Result.success(null));
    when(
      () => mockAlarmError.requestAlarmMetadata(),
    ).thenAnswer((_) async => const Result.success(null));
    when(
      () => mockAlarmError.requestErrorMetadata(),
    ).thenAnswer((_) async => const Result.success(null));

    // Stub UserTasks repository
    when(() => mockUserTasks.clearUserTasksBySource(any())).thenReturn(null);
    when(() => mockUserTasks.reportUserTask(any())).thenReturn(null);
    when(() => mockUserTasks.clearUserTask(any())).thenReturn(null);

    useCase = GrblHalInitialization(
      mockUserTasks,
      mockComm,
      mockSettings,
      mockAlarmError,
      mockParser,
    );
  });

  tearDown(() {
    useCase.dispose();
    messageController.close();
  });

  group('Alarm:11 connect audit', () {
    test('sends the queries at connect, hands over no deferral task, leaves '
        'the machineState source alone, and reports no timeout', () {
      fakeAsync((async) {
        useCase.startInitializationProcess(initialStatus: .alarm);

        when(
          () => mockParser.parseMessage(content: any(named: 'content')),
        ).thenReturn(
          const grblhal.Result.success(
            grblhal.StatusUpdateResult(
              status: .alarm,
              subcode: grblhal.AlarmSubcode(
                grblhal.GrblAlarmCode.homingRequired,
              ),
              rawString: '<Alarm:11|MPos:0,0,0|FS:0,0>',
            ),
          ),
        );
        messageController.add(
          const ControllerMessage(
            content: '<Alarm:11|MPos:0,0,0|FS:0,0>',
            type: ControllerMessageType.status,
          ),
        );

        // The queries went out once, at connect.
        verify(
          () => mockComm.sendCommand(const SettingsRequestCommand()),
        ).called(1);
        verify(
          () => mockComm.sendCommand(const BuildInfoRequestCommand()),
        ).called(1);
        expect(useCase.isCommandGated, isFalse);

        // No deferral task: the machine state's alarm task is the one
        // alarm task, and this initialization does not report it.
        final handedOver = verify(
          () => mockUserTasks.replaceConditionTasks(
            .machineInitialization,
            captureAny(),
          ),
        ).captured.cast<Iterable<UserTask>>();
        expect(handedOver.expand((tasks) => tasks), isEmpty);
        verifyNever(() => mockUserTasks.clearUserTasksBySource(.machineState));

        useCase.dispose();
      });
    });
  });
}
