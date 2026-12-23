import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/pump_helpers.dart';

/// @spec §spec:closed-set-value-typing — The panel formats each payload
/// variant's fields under labels, and a task without a payload shows no
/// data block.
void main() {
  final theme = defaultTestWorkbenchTheme;

  Future<void> pumpCard(WidgetTester tester, UserTask task) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: <ThemeExtension>[theme]),
        home: Scaffold(
          body: SingleChildScrollView(child: UserTaskItem(userTask: task)),
        ),
      ),
    );
  }

  List<String> lines(UserTaskPayload payload) => [
    for (final field in userTaskPayloadFields(payload))
      '${field.label}: ${field.value}',
  ];

  group('UserTaskItem', () {
    testWidgets('a rejected line shows the line, the error code and the '
        'command under labels', (tester) async {
      await pumpCard(
        tester,
        UserTaskFactory.streamingError(
          lineIndex: 12,
          errorCode: 22,
          commandText: 'G1 X10',
          errorDescription: 'Feed rate has not yet been set',
        ),
      );

      expect(find.byKey(UserTaskItem.payloadKey), findsOneWidget);
      expect(find.text('Line: 13'), findsOneWidget);
      expect(find.text('Error code: 22'), findsOneWidget);
      expect(find.text('Command: G1 X10'), findsOneWidget);
      expect(
        find.text('Controller description: Feed rate has not yet been set'),
        findsOneWidget,
      );
      expect(find.textContaining('lineIndex'), findsNothing);
      expect(find.textContaining('errorCode'), findsNothing);
      expect(find.textContaining('commandText'), findsNothing);
    });

    testWidgets('a task without a payload shows no data block', (tester) async {
      await pumpCard(tester, UserTaskFactory.homingTimeout());

      expect(find.byKey(UserTaskItem.payloadKey), findsNothing);
    });

    testWidgets('a task whose payload has data shows the block once', (
      tester,
    ) async {
      await pumpCard(tester, UserTaskFactory.stateMachineAlarm(code: 9));

      expect(find.byKey(UserTaskItem.payloadKey), findsOneWidget);
      expect(find.text('Alarm code: 9'), findsOneWidget);
    });
  });

  group('userTaskPayloadFields', () {
    test('alarm', () {
      expect(lines(const AlarmPayload(alarmCode: 9)), ['Alarm code: 9']);
    });

    test('e-stop', () {
      expect(lines(const EStopPayload(inputAsserted: true)), [
        'E-stop switch: Pressed',
      ]);
      expect(lines(const EStopPayload(inputAsserted: false)), [
        'E-stop switch: Released',
      ]);
    });

    test('failure reason', () {
      expect(lines(const FailureReasonPayload(reason: 'link down')), [
        'Reason: link down',
      ]);
    });

    test('file failure', () {
      expect(
        lines(const FileFailurePayload(filename: 'a.nc', reason: 'empty')),
        ['File: a.nc', 'Reason: empty'],
      );
      expect(lines(const FileFailurePayload(filename: 'a.nc')), ['File: a.nc']);
    });

    test('operation', () {
      expect(
        lines(const OperationPayload(operation: 'rename', reason: 'locked')),
        ['Operation: rename', 'Reason: locked'],
      );
      expect(lines(const OperationPayload(operation: 'pause')), [
        'Operation: pause',
      ]);
    });

    test('program halt', () {
      expect(
        lines(
          const ProgramHaltPayload(
            sourceLine: 2019,
            restLine: 1015,
            controllerMessage: 'fault',
          ),
        ),
        [
          'Interpreter stopped at line: 2019',
          'Machine at rest at line: 1015',
          'Controller message: fault',
        ],
      );
      expect(lines(const ProgramHaltPayload(restLine: 5)), [
        'Machine at rest at line: 5',
      ]);
    });

    test('streaming error', () {
      expect(
        lines(
          const StreamingErrorPayload(
            lineNumber: 1,
            errorCode: 1,
            commandText: 'G1',
          ),
        ),
        ['Line: 1', 'Error code: 1', 'Command: G1'],
      );
    });

    test('validation counts', () {
      expect(
        lines(const ValidationCountPayload(blockingCount: 2, warningCount: 3)),
        ['Blocking: 2', 'Warnings: 3'],
      );
      expect(lines(const ValidationCountPayload(blockingCount: 2)), [
        'Blocking: 2',
      ]);
    });

    test('tool change', () {
      expect(lines(const ToolChangePayload(targetToolNumber: 4)), ['Tool: T4']);
    });

    test('coordinate offset, at the DRO precision', () {
      expect(lines(const CoordinateOffsetPayload(x: 2.54, y: 0, z: -1)), [
        'X: 2.540',
        'Y: 0.000',
        'Z: -1.000',
      ]);
    });

    test('tool length offset, at the DRO precision', () {
      expect(lines(const ToolLengthOffsetPayload(offset: 1.5)), [
        'Tool length offset: 1.500',
      ]);
    });

    test('tool change mode, every mode named', () {
      expect(
        {
          for (final mode in ToolChangeMode.values)
            mode: lines(ToolChangeModePayload(mode: mode)).single,
        },
        {
          ToolChangeMode.ignore: 'Tool change mode: Ignore',
          ToolChangeMode.manual: 'Tool change mode: Manual',
          ToolChangeMode.semiAutomatic: 'Tool change mode: Semi-Automatic',
          ToolChangeMode.automatic: 'Tool change mode: Automatic',
        },
      );
    });

    test('status report mask', () {
      expect(
        lines(
          const StatusReportMaskPayload(reportedMask: 1, requiredMask: 511),
        ),
        ['Reported mask: 1', 'Required mask: 511'],
      );
      expect(lines(const StatusReportMaskPayload(requiredMask: 511)), [
        'Reported mask: No answer',
        'Required mask: 511',
      ]);
    });

    test('initialization timeout', () {
      expect(
        lines(
          const InitializationTimeoutPayload(
            timeoutSeconds: 12,
            configMessagesReceived: 3,
          ),
        ),
        ['Waited: 12 s', 'Configuration messages received: 3'],
      );
      expect(lines(const InitializationTimeoutPayload(timeoutSeconds: 7)), [
        'Waited: 7 s',
      ]);
    });

    test('port advisory', () {
      expect(
        lines(const PortAdvisoryPayload(connectedPort: 81, configuredPort: 80)),
        ['Connected port: 81', 'Configured port: 80'],
      );
    });

    test('modal fields, every field named and none by its identifier', () {
      final line = lines(ModalFieldsPayload(fields: ModalField.values)).single;

      expect(
        line,
        'Modal state: Motion mode, Distance mode, Feed rate mode, '
        'Unit mode, Plane selection, Feed rate, Spindle speed, Tool, '
        'Spindle, Coolant, Work coordinate system, X, Y, Z',
      );
    });

    test('program lines, capped with the rest counted', () {
      expect(lines(ProgramLinesPayload(lineNumbers: const [3, 5])), [
        'Lines: 3, 5',
      ]);
      expect(
        lines(ProgramLinesPayload(lineNumbers: const [1, 2, 3, 4, 5, 6, 7])),
        ['Lines: 1, 2, 3, 4, 5 and 2 more'],
      );
    });
  });
}
