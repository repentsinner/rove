import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

class _MockUserTasksCubit extends MockCubit<List<UserTask>>
    implements UserTasksCubit {}

class _MockGuidanceCubit extends MockCubit<GuidanceState>
    implements GuidanceCubit {}

/// A card whose default action resumes a hold with a cycle start and
/// whose other action resets the controller, as the cards a held or
/// tool-changing controller raises at connection do.
final _holdCard = UserTask(
  id: 'hold',
  type: UserTaskType.warning,
  source: UserTaskSource.machineInitialization,
  title: 'Machine in Hold State',
  description: 'The machine has a paused job.',
  defaultAction: const UserTaskAction(
    id: 'resume_hold',
    label: 'Resume',
    type: UserTaskActionType.machineCommand,
    command: CycleStartCommand(),
  ),
  additionalActions: const [resetAction],
  dismissible: false,
);

/// @spec §spec:capability-provenance — a task-card action shows disabled
/// while the capability its command needs is absent.
void main() {
  setUpAll(() => registerFallbackValue(const UnlockCommand()));

  /// Pumps the tasks panel showing [task], with the controller offering
  /// [capabilities], and returns the service its commands go to.
  Future<MockCommunicationService> pumpTasks(
    WidgetTester tester,
    UserTask task,
    Set<MachineCapability> capabilities,
  ) async {
    final tasks = _MockUserTasksCubit();
    when(() => tasks.state).thenReturn([task]);
    when(() => tasks.stream).thenAnswer((_) => const Stream.empty());
    final guidance = _MockGuidanceCubit();
    when(() => guidance.state).thenReturn(const GuidanceReady());
    when(() => guidance.stream).thenAnswer((_) => const Stream.empty());
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(capabilities: capabilities),
      ),
    );
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    final communication = MockCommunicationService();
    when(
      () => communication.sendTypedCommand(any()),
    ).thenAnswer((_) async => true);

    await pumpWithProviders(
      tester,
      MultiBlocProvider(
        providers: [
          BlocProvider<UserTasksCubit>.value(value: tasks),
          BlocProvider<GuidanceCubit>.value(value: guidance),
        ],
        child: UserTasks(communicationService: communication),
      ),
      lifecycleCubit: lifecycle,
      communicationService: communication,
    );
    return communication;
  }

  bool enabled(WidgetTester tester, String label) =>
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, label))
          .onPressed !=
      null;

  group('capabilityFor', () {
    test('names the capability each gated action needs', () {
      final alarm = UserTaskFactory.stateMachineAlarm();
      final unlock = [
        alarm.defaultAction,
        ...alarm.additionalActions,
      ].singleWhere((action) => action.command is UnlockCommand);
      expect(capabilityFor(unlock), MachineCapability.canClearAlarm);
      expect(
        capabilityFor(_holdCard.defaultAction),
        MachineCapability.canResume,
      );
      final clearG92 = MachineSetupTaskPolicy.sanityTasks(
        phase: SystemPhase.operational,
        g92Offset: Point.xyz(1.0, 0.0, 0.0),
      ).single.additionalActions.single;
      expect(capabilityFor(clearG92), MachineCapability.canSetWorkOffset);
    });

    test('names none for a reset, a dismissal, or an action a bloc '
        'decides', () {
      for (final action in [
        resetAction,
        dismissAction,
        homeAlarmAction,
        reconnectAction,
        openExplorerAction,
        showLineAction(3),
      ]) {
        expect(capabilityFor(action), isNull, reason: action.id);
      }
    });
  });

  testWidgets('Unlock is disabled without canClearAlarm and sends nothing', (
    tester,
  ) async {
    final communication = await pumpTasks(
      tester,
      UserTaskFactory.stateMachineAlarm(code: 4),
      const {},
    );

    expect(enabled(tester, r'Unlock ($X)'), isFalse);
    await tester.tap(find.text(r'Unlock ($X)'), warnIfMissed: false);
    await tester.pump();
    verifyNever(() => communication.sendTypedCommand(any()));
  });

  testWidgets('Unlock is enabled with canClearAlarm and sends the unlock', (
    tester,
  ) async {
    final communication = await pumpTasks(
      tester,
      UserTaskFactory.stateMachineAlarm(code: 4),
      const {MachineCapability.canClearAlarm},
    );

    expect(enabled(tester, r'Unlock ($X)'), isTrue);
    await tester.tap(find.text(r'Unlock ($X)'));
    await tester.pump();
    verify(
      () => communication.sendTypedCommand(const UnlockCommand()),
    ).called(1);
  });

  testWidgets('Resume on a hold card reads canResume, and Reset reads no '
      'capability', (tester) async {
    await pumpTasks(tester, _holdCard, const {});
    expect(enabled(tester, 'Resume'), isFalse);
    expect(enabled(tester, 'Reset'), isTrue);

    await pumpTasks(tester, _holdCard, const {MachineCapability.canResume});
    expect(enabled(tester, 'Resume'), isTrue);
    expect(enabled(tester, 'Reset'), isTrue);
  });

  testWidgets('Clear G92 reads canSetWorkOffset', (tester) async {
    final g92Task = MachineSetupTaskPolicy.sanityTasks(
      phase: SystemPhase.operational,
      g92Offset: Point.xyz(1.0, 0.0, 0.0),
    ).single;

    await pumpTasks(tester, g92Task, const {});
    expect(enabled(tester, 'Clear (G92.1)'), isFalse);
    expect(enabled(tester, 'Dismiss'), isTrue);

    await pumpTasks(tester, g92Task, const {
      MachineCapability.canSetWorkOffset,
    });
    expect(enabled(tester, 'Clear (G92.1)'), isTrue);
  });

  testWidgets('an e-stop card keeps its Reset with no capability at all', (
    tester,
  ) async {
    await pumpTasks(
      tester,
      UserTaskFactory.stateEStop(
        const SafetyEStop(recovery: EStopRecovery.reset, inputAsserted: false),
      ),
      const {},
    );
    expect(enabled(tester, 'Reset'), isTrue);
  });
}
