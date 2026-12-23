import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// @spec §spec:closed-set-value-typing — A task's structured data is a
/// typed payload, one variant per shape a factory reports.
void main() {
  group('UserTaskFactory payloads', () {
    test('an alarm carries the code the controller reported', () {
      expect(
        UserTaskFactory.stateMachineAlarm(code: 9).payload,
        const AlarmPayload(alarmCode: 9),
      );
    });

    test('an alarm with no code carries no payload', () {
      expect(UserTaskFactory.stateMachineAlarm().payload, isNull);
    });

    test('an e-stop carries the input state when the controller reports '
        'it', () {
      expect(
        UserTaskFactory.stateEStop(
          const SafetyEStop(recovery: .reset, inputAsserted: true),
        ).payload,
        const EStopPayload(inputAsserted: true),
      );
      expect(
        UserTaskFactory.stateEStop(
          const SafetyEStop(recovery: .enable),
        ).payload,
        isNull,
      );
    });

    test('a failure with one cause carries the reason', () {
      const payload = FailureReasonPayload(reason: 'link down');
      final tasks = [
        UserTaskFactory.communicationConnectionError('link down'),
        UserTaskFactory.communicationDisconnected(reason: 'link down'),
        UserTaskFactory.joggingDiscreteOperationFailed('link down'),
        UserTaskFactory.joggingContinuousOperationFailed('link down'),
        UserTaskFactory.joggingHomingFailed('link down'),
        UserTaskFactory.programExecutionPauseFailed('link down'),
        UserTaskFactory.programExecutionResumeFailed('link down'),
        UserTaskFactory.programExecutionStopFailed('link down'),
      ];

      for (final task in tasks) {
        expect(task.payload, payload, reason: task.id);
      }
    });

    test('a file failure carries the file and the reason', () {
      const payload = FileFailurePayload(filename: 'a.nc', reason: 'empty');

      expect(
        UserTaskFactory.fileManagerFileSelectionFailed('a.nc', 'empty').payload,
        payload,
      );
      expect(
        UserTaskFactory.validationProgramUnreadable(filename: 'a.nc').payload,
        const FileFailurePayload(filename: 'a.nc'),
      );
    });

    test('a refused operation carries the operation', () {
      expect(
        UserTaskFactory.fileManagerOperationFailed('rename', 'locked').payload,
        const OperationPayload(operation: 'rename', reason: 'locked'),
      );
      expect(
        UserTaskFactory.programExecutionInvalidState('pause').payload,
        const OperationPayload(operation: 'pause'),
      );
    });

    test('a failed start carries no payload', () {
      expect(
        UserTaskFactory.programExecutionStartFailed('not ready').payload,
        isNull,
      );
    });

    test('a halted run carries the lines the controller reported', () {
      expect(
        UserTaskFactory.programExecutionAborted(
          sourceLine: 2019,
          restLine: 1015,
          controllerMessage: 'fault',
        ).payload,
        const ProgramHaltPayload(
          sourceLine: 2019,
          restLine: 1015,
          controllerMessage: 'fault',
        ),
      );
      expect(
        UserTaskFactory.programExecutionEStopped(
          sourceLine: 7,
          restLine: 5,
        ).payload,
        const ProgramHaltPayload(sourceLine: 7, restLine: 5),
      );
      expect(
        UserTaskFactory.programExecutionMachineOff(restLine: 5).payload,
        const ProgramHaltPayload(restLine: 5),
      );
    });

    test('a halted run the controller reported nothing for carries no '
        'payload', () {
      expect(
        UserTaskFactory.programExecutionAborted(sourceLine: null).payload,
        isNull,
      );
      expect(
        UserTaskFactory.programExecutionEStopped(
          sourceLine: null,
          restLine: null,
        ).payload,
        isNull,
      );
      expect(
        UserTaskFactory.programExecutionMachineOff(restLine: null).payload,
        isNull,
      );
    });

    test('a rejected line carries the line, the code and the command', () {
      expect(
        UserTaskFactory.streamingError(
          lineIndex: 12,
          errorCode: 22,
          commandText: 'G1 X10',
          errorDescription: 'Feed rate has not yet been set',
        ).payload,
        const StreamingErrorPayload(
          lineNumber: 13,
          errorCode: 22,
          commandText: 'G1 X10',
          errorDescription: 'Feed rate has not yet been set',
        ),
      );
      expect(
        UserTaskFactory.streamingError(
          lineIndex: 0,
          errorCode: 1,
          commandText: 'G1',
        ).payload,
        const StreamingErrorPayload(
          lineNumber: 1,
          errorCode: 1,
          commandText: 'G1',
        ),
      );
    });

    test('a validation finding carries its counts', () {
      const blocking = ValidationError(
        lineIndex: 0,
        commandText: 'G1 X999',
        errorCode: 0,
        severity: ValidationSeverity.blocking,
        stage: ValidationStage.envelope,
      );
      const warning = ValidationError(
        lineIndex: 1,
        commandText: 'G1 X1',
        errorCode: 0,
        severity: ValidationSeverity.warning,
        stage: ValidationStage.parser,
      );
      const info = ValidationError(
        lineIndex: 2,
        commandText: 'G1 X2',
        errorCode: 0,
        severity: ValidationSeverity.info,
        stage: ValidationStage.parser,
      );

      expect(
        UserTaskFactory.validationEnvelopeViolation(
          violations: const [blocking, blocking, blocking, blocking],
        ).payload,
        const ValidationCountPayload(blockingCount: 4),
      );
      expect(
        UserTaskFactory.validationRefusedCharacters(findings: const []).payload,
        const ValidationCountPayload(blockingCount: 0),
      );
      expect(
        UserTaskFactory.validationParserError(
          errors: const [blocking, warning, blocking, warning, info, warning],
        ).payload,
        const ValidationCountPayload(blockingCount: 2, warningCount: 3),
      );
    });

    test('a tool change carries the tool the program asks for', () {
      expect(
        UserTaskFactory.programExecutionToolChange(targetToolNumber: 4).payload,
        const ToolChangePayload(targetToolNumber: 4),
      );
      expect(UserTaskFactory.programExecutionToolChange().payload, isNull);
    });

    test('a factory with nothing structured to report carries no payload', () {
      final tasks = [
        UserTaskFactory.joggingSafetyBlocked(),
        UserTaskFactory.programExecutionStopUnconfirmed(),
        UserTaskFactory.programExecutionAlarmGated(),
        UserTaskFactory.homingTimeout(),
        UserTaskFactory.executionCompletionTimeout(),
        UserTaskFactory.transportStale(),
        UserTaskFactory.validationServiceOutdated(),
      ];

      for (final task in tasks) {
        expect(task.payload, isNull, reason: task.id);
      }
    });
  });

  group('UserTask payload', () {
    UserTask taskWith(UserTaskPayload? payload) => UserTask(
      id: 'task',
      type: .info,
      source: .sanityCheck,
      title: 'Title',
      description: 'Description',
      payload: payload,
      defaultAction: dismissAction,
    );

    test('takes part in equality', () {
      expect(
        taskWith(const AlarmPayload(alarmCode: 1)),
        taskWith(const AlarmPayload(alarmCode: 1)),
      );
      expect(
        taskWith(const AlarmPayload(alarmCode: 1)),
        isNot(taskWith(const AlarmPayload(alarmCode: 2))),
      );
      expect(taskWith(const AlarmPayload(alarmCode: 1)), isNot(taskWith(null)));
    });

    test('survives copyWith', () {
      final task = taskWith(const AlarmPayload(alarmCode: 1));

      expect(task.copyWith(title: 'Other').payload, task.payload);
      expect(
        task.copyWith(payload: const AlarmPayload(alarmCode: 2)).payload,
        const AlarmPayload(alarmCode: 2),
      );
    });

    test('variants of different shape are unequal', () {
      expect(
        const ToolLengthOffsetPayload(offset: 1),
        isNot(const CoordinateOffsetPayload(x: 1, y: 0, z: 0)),
      );
      expect(
        const StatusReportMaskPayload(requiredMask: 511),
        isNot(
          const StatusReportMaskPayload(reportedMask: 1, requiredMask: 511),
        ),
      );
      expect(
        const PortAdvisoryPayload(connectedPort: 81, configuredPort: 80),
        isNot(const PortAdvisoryPayload(connectedPort: 80, configuredPort: 81)),
      );
      expect(
        const InitializationTimeoutPayload(timeoutSeconds: 5),
        isNot(
          const InitializationTimeoutPayload(
            timeoutSeconds: 5,
            configMessagesReceived: 2,
          ),
        ),
      );
      expect(
        const ToolChangeModePayload(mode: ToolChangeMode.automatic),
        isNot(const ToolChangeModePayload(mode: ToolChangeMode.semiAutomatic)),
      );
    });

    test('a list a payload carries is copied and unmodifiable', () {
      final lines = [3, 9];
      final fields = [ModalField.units];
      final linesPayload = ProgramLinesPayload(lineNumbers: lines);
      final fieldsPayload = ModalFieldsPayload(fields: fields);

      lines.add(12);
      fields.add(ModalField.wcs);

      expect(linesPayload.lineNumbers, [3, 9]);
      expect(fieldsPayload.fields, [ModalField.units]);
      expect(() => linesPayload.lineNumbers.add(1), throwsUnsupportedError);
      expect(() => fieldsPayload.fields.add(.x), throwsUnsupportedError);
      expect(linesPayload, ProgramLinesPayload(lineNumbers: const [3, 9]));
      expect(fieldsPayload, ModalFieldsPayload(fields: const [.units]));
    });
  });
}
