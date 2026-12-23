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

class _MockMachinePowerCubit extends MockCubit<MachinePowerState>
    implements MachinePowerCubit {}

/// The e-stop task's Enable action hands the e-stop reset and power-on to
/// the machine power control (§spec:machine-enable-power-control), which
/// reports a physical e-stop that holds the machine.
void main() {
  setUpAll(() => registerFallbackValue(const SoftResetCommand()));

  testWidgets('Enable runs the power control\'s enable sequence', (
    tester,
  ) async {
    final eStopTask = MachineSetupTaskPolicy.alarmTask(
      phase: SystemPhase.operational,
      safetyState: const SafetyEStop(recovery: EStopRecovery.enable),
      initializationCommandGated: false,
    )!;

    final tasks = _MockUserTasksCubit();
    when(() => tasks.state).thenReturn([eStopTask]);
    when(() => tasks.stream).thenAnswer((_) => const Stream.empty());
    final guidance = _MockGuidanceCubit();
    when(() => guidance.state).thenReturn(const GuidanceReady());
    when(() => guidance.stream).thenAnswer((_) => const Stream.empty());
    final power = _MockMachinePowerCubit();
    when(() => power.state).thenReturn(const MachinePowerEnable());
    when(() => power.stream).thenAnswer((_) => const Stream.empty());
    when(power.enable).thenAnswer((_) async {});
    final communication = MockCommunicationService();

    await pumpWithProviders(
      tester,
      MultiBlocProvider(
        providers: [
          BlocProvider<UserTasksCubit>.value(value: tasks),
          BlocProvider<GuidanceCubit>.value(value: guidance),
          BlocProvider<MachinePowerCubit>.value(value: power),
        ],
        child: UserTasks(communicationService: communication),
      ),
      communicationService: communication,
    );

    await tester.tap(find.text('Enable'));
    await tester.pump();

    verify(power.enable).called(1);
    verifyNever(() => communication.sendTypedCommand(any()));
  });
}
