import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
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

/// An alarm task's Home action requests homing from the homing bloc, which
/// decides whether homing may run as it does for the Home Machine button
/// (§spec:homing).
void main() {
  setUpAll(() {
    registerFallbackValue(const SoftResetCommand());
    registerFallbackValue(const HomingRequested());
  });

  testWidgets('Home requests homing from the homing bloc', (tester) async {
    final alarmTask = MachineSetupTaskPolicy.alarmTask(
      phase: SystemPhase.operational,
      safetyState: const SafetyAlarm(code: 11),
      initializationCommandGated: false,
    )!;
    expect(alarmTask.actions, contains(homeAlarmAction));

    final tasks = _MockUserTasksCubit();
    when(() => tasks.state).thenReturn([alarmTask]);
    when(() => tasks.stream).thenAnswer((_) => const Stream.empty());
    final guidance = _MockGuidanceCubit();
    when(() => guidance.state).thenReturn(const GuidanceReady());
    when(() => guidance.stream).thenAnswer((_) => const Stream.empty());
    final homing = MockHomingBloc();
    when(() => homing.state).thenReturn(const HomingIdle());
    when(() => homing.stream).thenAnswer((_) => const Stream.empty());
    final communication = MockCommunicationService();

    await pumpWithProviders(
      tester,
      MultiBlocProvider(
        providers: [
          BlocProvider<UserTasksCubit>.value(value: tasks),
          BlocProvider<GuidanceCubit>.value(value: guidance),
        ],
        child: UserTasks(communicationService: communication),
      ),
      communicationService: communication,
      homingBloc: homing,
    );

    await tester.tap(find.text(homeAlarmAction.label));
    await tester.pump();

    verify(() => homing.add(const HomingRequested())).called(1);
    verifyNever(() => communication.sendTypedCommand(any()));
  });
}
