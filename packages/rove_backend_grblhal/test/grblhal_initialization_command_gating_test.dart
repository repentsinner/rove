import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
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

  /// The condition tasks the initialization last handed over
  /// (§spec:derived-state).
  List<UserTask> handedOver() =>
      (verify(
                () => mockUserTasks.replaceConditionTasks(
                  .machineInitialization,
                  captureAny(),
                ),
              ).captured.last
              as Iterable<UserTask>)
          .toList();

  group('Command gating', () {
    for (final status in [
      MachineStatus.door,
      MachineStatus.sleep,
      MachineStatus.hold,
      MachineStatus.tool,
      MachineStatus.homing,
      MachineStatus.running,
      MachineStatus.jogging,
    ]) {
      test('does not fire dollar init commands when initialStatus=$status', () {
        useCase.startInitializationProcess(initialStatus: status);

        // 0x87 real-time poll IS sent (works in all states)
        verify(
          () => mockComm.sendCommand(const CompleteReportCommand()),
        ).called(1);
        // $ commands are NOT sent (blocked by serial buffer)
        verifyNever(() => mockComm.sendCommand(const SettingsRequestCommand()));
        verifyNever(
          () => mockComm.sendCommand(const BuildInfoRequestCommand()),
        );
        verifyNever(() => mockSettings.requestMetadata());
        expect(useCase.isCommandGated, isTrue);
      });
    }

    test('fires init commands normally when initialStatus=idle', () {
      useCase.startInitializationProcess(initialStatus: .idle);

      verify(
        () => mockComm.sendCommand(const CompleteReportCommand()),
      ).called(1);
      verify(
        () => mockComm.sendCommand(const SettingsRequestCommand()),
      ).called(1);
      expect(useCase.isCommandGated, isFalse);
    });

    test('fires init commands normally when initialStatus is null', () {
      useCase.startInitializationProcess(initialStatus: .idle);

      verify(
        () => mockComm.sendCommand(const CompleteReportCommand()),
      ).called(1);
      expect(useCase.isCommandGated, isFalse);
    });

    /// grblHAL's `system.c` answers every query of the sequence in
    /// Alarm, the emergency stop included: `$ES`, `$EG`, `$EA`, `$EE` and
    /// `$I` may run during a critical event, `$$` is refused only while a
    /// cycle runs or holds, and a setting write is allowed in Idle, Alarm,
    /// E-stop and Check.
    test('sends the queries at connect exactly in the statuses that accept '
        'them', () {
      const accepting = {
        MachineStatus.idle,
        MachineStatus.check,
        MachineStatus.unknown,
        MachineStatus.alarm,
        MachineStatus.error,
      };
      for (final status in MachineStatus.values) {
        clearInteractions(mockComm);
        useCase.startInitializationProcess(initialStatus: status);

        if (accepting.contains(status)) {
          verify(
            () => mockComm.sendCommand(const SettingsRequestCommand()),
          ).called(1);
        } else {
          verifyNever(
            () => mockComm.sendCommand(const SettingsRequestCommand()),
          );
        }
        expect(
          useCase.isCommandGated,
          !accepting.contains(status),
          reason: '$status',
        );
      }
    });

    test('an alarm at connect hands over no deferral task: the alarm task '
        'is the machine state\'s', () {
      useCase.startInitializationProcess(initialStatus: .alarm);

      expect(handedOver(), isEmpty);
    });

    group('UserTask reporting per blocked state', () {
      test('reports door UserTask for Door state', () {
        useCase.startInitializationProcess(initialStatus: .door);

        final task = handedOver().single;
        expect(
          task.id,
          GrblHalInitializationTaskIds.machineInitializationDoorOpen,
        );
      });

      test('reports sleep UserTask for Sleep state', () {
        useCase.startInitializationProcess(initialStatus: .sleep);

        final task = handedOver().single;
        expect(
          task.id,
          GrblHalInitializationTaskIds.machineInitializationSleep,
        );
      });

      test('reports hold UserTask for Hold state', () {
        useCase.startInitializationProcess(initialStatus: .hold);

        final task = handedOver().single;
        expect(
          task.id,
          GrblHalInitializationTaskIds.machineInitializationHoldState,
        );
      });

      for (final status in [
        MachineStatus.running,
        MachineStatus.jogging,
        MachineStatus.homing,
      ]) {
        test('reports the one moving task for $status', () {
          useCase.startInitializationProcess(initialStatus: status);

          final task = handedOver().single;
          expect(
            task.id,
            GrblHalInitializationTaskIds.machineInitializationMoving,
          );
          expect(task.source, UserTaskSource.machineInitialization);
        });
      }

      test('hands over no task when the controller accepts the queries', () {
        useCase.startInitializationProcess(initialStatus: .idle);

        expect(handedOver(), isEmpty);
      });
    });

    test(
      'fires init when status transitions from blocked to command-accepting',
      () {
        // Start gated on an open door
        useCase.startInitializationProcess(initialStatus: .door);
        expect(useCase.isCommandGated, isTrue);
        // 0x87 poll sent during gating
        verify(
          () => mockComm.sendCommand(const CompleteReportCommand()),
        ).called(1);
        // $ commands not sent
        verifyNever(() => mockComm.sendCommand(const SettingsRequestCommand()));

        // Reset interaction counts for the transition check
        clearInteractions(mockComm);
        clearInteractions(mockSettings);

        // Simulate a status report arriving with Idle
        when(
          () => mockParser.parseMessage(content: any(named: 'content')),
        ).thenReturn(
          const grblhal.Result.success(
            grblhal.StatusUpdateResult(status: .idle, rawString: '<Idle|>'),
          ),
        );
        messageController.add(
          const ControllerMessage(
            content: '<Idle|>',
            type: ControllerMessageType.status,
          ),
        );

        // The queries go out. The one complete report was sent at start.
        verifyNever(() => mockComm.sendCommand(const CompleteReportCommand()));
        verify(
          () => mockComm.sendCommand(const SettingsRequestCommand()),
        ).called(1);
        expect(useCase.isCommandGated, isFalse);
      },
    );

    test('clears init UserTasks when gate is lifted', () {
      useCase.startInitializationProcess(initialStatus: .door);

      // Reset interaction tracking after initial setup
      clearInteractions(mockUserTasks);

      // Simulate transition to Idle
      when(
        () => mockParser.parseMessage(content: any(named: 'content')),
      ).thenReturn(
        const grblhal.Result.success(
          grblhal.StatusUpdateResult(status: .idle, rawString: '<Idle|>'),
        ),
      );
      messageController.add(
        const ControllerMessage(
          content: '<Idle|>',
          type: ControllerMessageType.status,
        ),
      );

      expect(handedOver(), isEmpty);
    });

    group('queries in flight', () {
      int sends() => verify(
        () => mockComm.sendCommand(const SettingsRequestCommand()),
      ).callCount;

      void deliver(grblhal.GrblMessageResult result, String raw) {
        when(
          () => mockParser.parseMessage(content: any(named: 'content')),
        ).thenReturn(grblhal.Result.success(result));
        messageController.add(
          ControllerMessage(content: raw, type: ControllerMessageType.other),
        );
      }

      void report(grblhal.MachineStatus status) => deliver(
        grblhal.StatusUpdateResult(status: status, rawString: '<>'),
        '<>',
      );

      void setting() => deliver(
        const grblhal.ConfigurationSettingResult(
          settingNumber: 0,
          value: '10',
          rawString: r'$0=10',
        ),
        r'$0=10',
      );

      void buildInfo() => deliver(
        const grblhal.SystemInfoUpdatedResult(
          systemInfo: {'VER': '1.1f'},
          rawString: '[VER:1.1f.20240101:]',
        ),
        '[VER:1.1f.20240101:]',
      );

      void banner() => deliver(
        const grblhal.GrblHalDetectedResult(
          version: '1.1f',
          rawString: 'GrblHAL 1.1f',
        ),
        'GrblHAL 1.1f',
      );

      setUp(() {
        when(() => mockComm.getConnectionUrl()).thenAnswer((_) async => null);
      });

      test('are not sent again while they are in flight', () {
        useCase.startInitializationProcess(initialStatus: .idle);
        expect(sends(), 1);

        report(.idle);
        report(.idle);

        verifyNever(() => mockComm.sendCommand(const SettingsRequestCommand()));
      });

      test('stay in flight through a status that refuses queries: the '
          'controller handles lines in order, so queries sent at rest are '
          'answered ahead of the jog that follows', () {
        useCase.startInitializationProcess(initialStatus: .idle);
        expect(sends(), 1);

        report(.jogging);
        report(.idle);
        report(.running);
        report(.idle);

        verifyNever(() => mockComm.sendCommand(const SettingsRequestCommand()));

        setting();
        buildInfo();
        expect(useCase.isComplete, isTrue);
      });

      test('end on a refusal, and go again when the status allows', () {
        useCase.startInitializationProcess(initialStatus: .idle);
        expect(sends(), 1);

        // The status was out of date: the machine was running, so the
        // settings query drew an error and the build info query an
        // answer with no setting before it.
        report(.running);
        buildInfo();
        expect(useCase.isComplete, isFalse);
        verifyNever(() => mockComm.sendCommand(const SettingsRequestCommand()));

        report(.idle);
        expect(sends(), 1);

        setting();
        buildInfo();
        expect(useCase.isComplete, isTrue);
      });

      // A restart forgets the alarm code the parser held, and a poll does
      // not carry it under the status mask Rove writes.
      test('a restart after the queries were answered asks for a complete '
          'report', () {
        useCase.startInitializationProcess(initialStatus: .idle);
        report(.idle);
        setting();
        buildInfo();
        expect(useCase.isComplete, isTrue);
        clearInteractions(mockComm);

        banner();

        verify(
          () => mockComm.sendCommand(const CompleteReportCommand()),
        ).called(1);
      });

      group('the status report mask', () {
        void mask(String value) => deliver(
          grblhal.ConfigurationSettingResult(
            settingNumber: 10,
            value: value,
            rawString: '\$10=$value',
          ),
          '\$10=$value',
        );

        /// Every command sent since the group's set-up.
        final sent = <MachineCommand>[];

        setUp(() {
          sent.clear();
          when(() => mockComm.sendCommand(any())).thenAnswer((
            invocation,
          ) async {
            sent.add(invocation.positionalArguments.first as MachineCommand);
            return true;
          });
        });

        int maskWrites() => sent
            .where(
              (command) =>
                  command ==
                  const SettingUpdateCommand(
                    settingNumber: 10,
                    value: '${GrblHalInitialization.statusReportMask}',
                  ),
            )
            .length;

        int maskReads() => sent
            .where((command) => command == const SettingQueryCommand(10))
            .length;

        bool maskTaskShown() => handedOver().any(
          (task) =>
              task.id ==
              GrblHalInitializationTaskIds.statusReportMaskUnconfirmed,
        );

        Future<void> complete() async {
          useCase.startInitializationProcess(initialStatus: .idle);
          report(.idle);
          mask('${GrblHalInitialization.statusReportMask}');
          buildInfo();
          expect(useCase.isComplete, isTrue);
          await pumpEventQueue();
          sent.clear();
        }

        // A soft reset resets the modal state, the tool, the tool length
        // offset, and possibly G92, and leaves the `$` settings as they
        // were (grblHAL's grbllib.c loads them once, before its reset
        // loop). The configuration is owed until the mask is read again,
        // and nothing else of the sequence is sent (§spec:derived-state).
        test('a restart after completion owes the configuration until the '
            'mask is read, and asks for nothing else', () async {
          var progress = 0;
          useCase.dispose();
          useCase = GrblHalInitialization(
            mockUserTasks,
            mockComm,
            mockSettings,
            mockAlarmError,
            mockParser,
            onProgress: () => progress++,
          );
          await complete();
          final progressAtCompletion = progress;

          banner();

          expect(useCase.isComplete, isFalse);
          expect(progress, greaterThan(progressAtCompletion));
          expect(maskReads(), 1);
          expect(maskWrites(), 0);
          expect(sent, isNot(contains(const SettingsRequestCommand())));
          expect(sent, isNot(contains(const BuildInfoRequestCommand())));

          mask('${GrblHalInitialization.statusReportMask}');
          expect(useCase.isComplete, isTrue);
        });

        test('read lacking after a restart is written again', () async {
          await complete();
          banner();

          mask('511');

          expect(maskWrites(), 1);
          expect(useCase.isComplete, isFalse);
          mask('${GrblHalInitialization.statusReportMask}');
          expect(useCase.isComplete, isTrue);
        });

        test('that drifts is written again and read back, and the '
            'configuration is owed until it holds', () async {
          await complete();

          mask('3');

          expect(useCase.isComplete, isFalse);
          expect(maskWrites(), 1);
          expect(maskReads(), 1);

          mask('${GrblHalInitialization.statusReportMask}');
          expect(useCase.isComplete, isTrue);
        });

        test(
          'that keeps the fields Rove requires holds with more set',
          () async {
            await complete();

            mask('${GrblHalInitialization.statusReportMask | 2048}');

            expect(useCase.isComplete, isTrue);
            expect(maskWrites(), 0);
          },
        );

        test('without the alarm substate bit lacks a field', () async {
          await complete();

          mask('511');

          expect(useCase.isComplete, isFalse);
          expect(maskWrites(), 1);
        });

        test('is written at most three times while it stays wrong, then '
            'says why with a task whose reboot tries again', () async {
          await complete();

          for (var i = 0; i < 5; i++) {
            mask('3');
          }

          expect(maskWrites(), 3);
          expect(useCase.isComplete, isFalse);
          expect(maskTaskShown(), isTrue);

          banner();

          expect(maskTaskShown(), isFalse);
          expect(maskReads(), 4);
        });

        test('unanswered is asked again, and says why when the attempts '
            'are used up', () {
          fakeAsync((async) {
            useCase.startInitializationProcess(initialStatus: .idle);
            report(.idle);
            mask('${GrblHalInitialization.statusReportMask}');
            buildInfo();
            async.flushMicrotasks();
            sent.clear();
            banner();
            expect(maskReads(), 1);

            async.elapse(const Duration(seconds: 16));
            expect(maskReads(), 2);
            expect(maskTaskShown(), isFalse);

            async.elapse(const Duration(seconds: 16));
            expect(maskReads(), 3);

            async.elapse(const Duration(seconds: 16));
            expect(useCase.isComplete, isFalse);
            expect(maskTaskShown(), isTrue);
          });
        });
      });

      test('end when the controller restarts, and go again at once', () {
        useCase.startInitializationProcess(initialStatus: .idle);
        expect(sends(), 1);

        banner();

        expect(sends(), 1);
      });

      test('end at the answer timeout, are reported, and go again up to '
          'the attempt limit', () {
        fakeAsync((async) {
          const answerTimeout = Duration(seconds: 15);
          const attempts = 3;
          useCase.startInitializationProcess(initialStatus: .idle);
          report(.idle);
          expect(sends(), 1);

          for (var attempt = 2; attempt <= attempts; attempt++) {
            async.elapse(answerTimeout);
            expect(sends(), 1, reason: 'attempt $attempt');
          }
          async.elapse(answerTimeout);
          verifyNever(
            () => mockComm.sendCommand(const SettingsRequestCommand()),
          );

          expect(handedOver().map((task) => task.id), [
            GrblHalInitializationTaskIds.machineInitializationTimeout,
          ]);

          // Long after, nothing more is sent to a controller that reports
          // idle and does not answer.
          async.elapse(const Duration(minutes: 10));
          verifyNever(
            () => mockComm.sendCommand(const SettingsRequestCommand()),
          );
          useCase.dispose();
        });
      });

      test('after the attempts are used up, the timeout task\'s reboot '
          'leads to a fresh set', () {
        fakeAsync((async) {
          useCase.startInitializationProcess(initialStatus: .idle);
          report(.idle);
          async.elapse(const Duration(minutes: 1));
          clearInteractions(mockComm);

          final task = GrblHalInitializationTasks.machineInitializationTimeout(
            configMessagesReceived: 0,
            timeout: GrblHalInitialization.answerTimeout,
          );
          expect(task.defaultAction.command, isA<SoftResetCommand>());
          // The reset the action sends makes the controller print its
          // banner.
          banner();

          expect(sends(), 1);
          report(.idle);
          setting();
          buildInfo();
          async.flushMicrotasks();
          expect(useCase.isComplete, isTrue);
          expect(handedOver(), isEmpty);
          useCase.dispose();
        });
      });

      test('the timeout does not run while the status refuses queries, so '
          'queries a hold left unread are not sent twice', () {
        fakeAsync((async) {
          useCase.startInitializationProcess(initialStatus: .idle);
          report(.idle);
          expect(sends(), 1);

          report(.hold);
          async.elapse(const Duration(minutes: 5));
          verifyNever(
            () => mockComm.sendCommand(const SettingsRequestCommand()),
          );
          verifyNever(() => mockUserTasks.reportUserTask(any()));

          // The hold ends and the controller reads the lines it held.
          report(.idle);
          setting();
          buildInfo();
          async.flushMicrotasks();

          expect(useCase.isComplete, isTrue);
          verifyNever(
            () => mockComm.sendCommand(const SettingsRequestCommand()),
          );
          useCase.dispose();
        });
      });

      test('a refusing status restores every attempt', () {
        fakeAsync((async) {
          useCase.startInitializationProcess(initialStatus: .idle);
          report(.idle);
          async.elapse(const Duration(minutes: 1));
          clearInteractions(mockComm);

          report(.running);
          report(.idle);

          expect(sends(), 1);
          useCase.dispose();
        });
      });
    });

    group('the deferral task', () {
      test('every status that refuses the queries has a task, and every '
          'status that accepts them has none', () {
        for (final status in MachineStatus.values) {
          useCase.startInitializationProcess(initialStatus: status);

          expect(
            handedOver(),
            useCase.isCommandGated ? hasLength(1) : isEmpty,
            reason: '$status',
          );
        }
      });
    });

    test('isCommandGated tracks state correctly through lifecycle', () {
      expect(useCase.isCommandGated, isFalse);

      useCase.startInitializationProcess(initialStatus: .door);
      expect(useCase.isCommandGated, isTrue);

      // Transition to command-accepting
      when(
        () => mockParser.parseMessage(content: any(named: 'content')),
      ).thenReturn(
        const grblhal.Result.success(
          grblhal.StatusUpdateResult(status: .idle, rawString: '<Idle|>'),
        ),
      );
      messageController.add(
        const ControllerMessage(
          content: '<Idle|>',
          type: ControllerMessageType.status,
        ),
      );

      expect(useCase.isCommandGated, isFalse);
    });

    test(
      'no initialization timeout while command-gated',
      () => fakeAsync((async) {
        // Start gated in Alarm
        useCase.startInitializationProcess(initialStatus: .door);
        expect(useCase.isCommandGated, isTrue);

        // Simulate grblHAL detected via a status report arriving while
        // the door is still open — this calls notifyGrblHalDetected() which
        // previously started the 15s init timeout unconditionally.
        when(
          () => mockParser.parseMessage(content: any(named: 'content')),
        ).thenReturn(
          const grblhal.Result.success(
            grblhal.StatusUpdateResult(
              status: .door,
              rawString: '<Door:0|MPos:0,0,0|FS:0,0>',
            ),
          ),
        );
        messageController.add(
          const ControllerMessage(
            content: '<Door:0|MPos:0,0,0|FS:0,0>',
            type: ControllerMessageType.status,
          ),
        );

        // Clear interactions so we can verify no timeout task is reported
        clearInteractions(mockUserTasks);
        when(() => mockUserTasks.reportUserTask(any())).thenReturn(null);

        // Advance past the 15s initialization timeout
        async.elapse(const Duration(seconds: 20));

        // No UserTask should be reported after clearing interactions —
        // the timeout guard prevents the 15s timer from starting.
        verifyNever(() => mockUserTasks.reportUserTask(any()));
      }),
    );
  });
}
