import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
import 'package:test/test.dart';

void main() {
  group('Init-blocking UserTask factories', () {
    group('machineInitializationDoorOpen', () {
      test('has correct ID and source', () {
        final task = GrblHalInitializationTasks.machineInitializationDoorOpen();
        expect(
          task.id,
          GrblHalInitializationTaskIds.machineInitializationDoorOpen,
        );
        expect(task.source, UserTaskSource.machineInitialization);
        expect(task.type, UserTaskType.warning);
      });

      test('has dismiss as default action (no machine command)', () {
        final task = GrblHalInitializationTasks.machineInitializationDoorOpen();
        expect(task.defaultAction.type, UserTaskActionType.dismiss);
        expect(task.additionalActions, isEmpty);
      });
    });

    group('machineInitializationSleep', () {
      test('has correct ID and source', () {
        final task = GrblHalInitializationTasks.machineInitializationSleep();
        expect(
          task.id,
          GrblHalInitializationTaskIds.machineInitializationSleep,
        );
        expect(task.source, UserTaskSource.machineInitialization);
        expect(task.type, UserTaskType.warning);
      });

      test('offers soft reset action', () {
        final task = GrblHalInitializationTasks.machineInitializationSleep();
        expect(task.actions, hasLength(1));
        expect(task.actions.first.command, isA<SoftResetCommand>());
      });
    });

    group('stateMachineAlarm enriched descriptions', () {
      test('description includes alarm code and displayName when known', () {
        final task = UserTaskFactory.stateMachineAlarm(
          code: AlarmCode.probeProtect.code,
        );
        expect(task.description, contains('Alarm 13'));
        expect(task.description, contains('Probe Protection'));
      });

      // A newer firmware can raise a code the table does not know.
      test('an unknown code shows its number and offers both actions', () {
        final task = UserTaskFactory.stateMachineAlarm(code: 99);
        expect(task.description, contains('Alarm 99'));
        expect(task.payload, const AlarmPayload(alarmCode: 99));
        expect(
          task.actions.map((action) => action.id),
          containsAll(['home_alarm', 'unlock_alarm']),
        );
      });

      test('description is generic when alarm code unknown', () {
        final task = UserTaskFactory.stateMachineAlarm();
        expect(task.description, contains('alarm state'));
        expect(task.description, isNot(contains('Alarm 0')));
      });
    });

    group('dismissal', () {
      test('a task whose action ends the blocking state is not '
          'dismissible', () {
        for (final task in [
          GrblHalInitializationTasks.machineInitializationHoldState(),
          GrblHalInitializationTasks.machineInitializationSleep(),
          GrblHalInitializationTasks.machineInitializationToolChange(),
        ]) {
          expect(task.dismissible, isFalse, reason: task.id);
        }
      });

      test('a task with no action that ends the state stays dismissible', () {
        for (final task in [
          GrblHalInitializationTasks.machineInitializationDoorOpen(),
          GrblHalInitializationTasks.machineInitializationMoving(),
        ]) {
          expect(task.dismissible, isTrue, reason: task.id);
          expect(task.defaultAction.type, UserTaskActionType.dismiss);
        }
      });
    });

    /// @spec §spec:closed-set-value-typing
    group('payloads', () {
      test('the mask task carries the reported and the required mask', () {
        expect(
          GrblHalInitializationTasks.statusReportMaskUnconfirmed(
            reportedMask: 1,
            requiredMask: 511,
          ).payload,
          const StatusReportMaskPayload(reportedMask: 1, requiredMask: 511),
        );
        expect(
          GrblHalInitializationTasks.statusReportMaskUnconfirmed(
            reportedMask: null,
            requiredMask: 511,
          ).payload,
          const StatusReportMaskPayload(requiredMask: 511),
        );
      });

      test('the timeout tasks carry how long they waited', () {
        expect(
          GrblHalInitializationTasks.machineInitializationTimeout(
            configMessagesReceived: 3,
            timeout: const Duration(seconds: 12),
          ).payload,
          const InitializationTimeoutPayload(
            timeoutSeconds: 12,
            configMessagesReceived: 3,
          ),
        );
        expect(
          GrblHalInitializationTasks.machineInitializationNotGrblHalSystem(
            timeout: const Duration(seconds: 7),
          ).payload,
          const InitializationTimeoutPayload(timeoutSeconds: 7),
        );
      });

      test('the port advisory carries both ports', () {
        expect(
          GrblHalInitializationTasks.nonstandardPortAdvisory(
            connectedPort: 81,
            configuredPort: 80,
          ).payload,
          const PortAdvisoryPayload(connectedPort: 81, configuredPort: 80),
        );
      });

      test('an unresponsive firmware task carries none', () {
        expect(
          GrblHalInitializationTasks.machineInitializationFirmwareUnresponsive()
              .payload,
          isNull,
        );
      });
    });

    test('init-blocking IDs are distinct from operational-phase IDs', () {
      final initIds = {
        GrblHalInitializationTaskIds.machineInitializationDoorOpen,
        GrblHalInitializationTaskIds.machineInitializationSleep,
        GrblHalInitializationTaskIds.machineInitializationHoldState,
      };
      final operationalIds = {UserTaskIds.stateMachineAlarm};
      expect(initIds.intersection(operationalIds), isEmpty);
    });
  });
}
