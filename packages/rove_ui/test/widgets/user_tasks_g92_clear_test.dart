import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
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

/// The G92 task's Clear action resolves the condition and leaves the task
/// to its reporter (§spec:derived-state): it sends G92.1, whose accepted
/// reply owes the offsets through the fact refresh, so the reporter sees
/// the zeroed register. The panel sends no offsets query of its own, and
/// does not dismiss a task it does not report.
void main() {
  setUpAll(() => registerFallbackValue(const SystemCommand('G92.1')));

  testWidgets('Clear sends G92.1 and no offsets query of its own', (
    tester,
  ) async {
    final g92Task = MachineSetupTaskPolicy.sanityTasks(
      phase: SystemPhase.operational,
      g92Offset: Point.xyz(1.0, 0.0, 0.0),
    ).single;

    final tasks = _MockUserTasksCubit();
    when(() => tasks.state).thenReturn([g92Task]);
    when(() => tasks.stream).thenAnswer((_) => const Stream.empty());
    final guidance = _MockGuidanceCubit();
    when(() => guidance.state).thenReturn(const GuidanceReady());
    when(() => guidance.stream).thenAnswer((_) => const Stream.empty());
    final communication = MockCommunicationService();
    when(
      () => communication.sendTypedCommand(any()),
    ).thenAnswer((_) async => true);

    // The action takes its enabled state from canSetWorkOffset
    // (§spec:capability-provenance).
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canSetWorkOffset},
        ),
      ),
    );
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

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

    await tester.tap(find.text('Clear (G92.1)'));
    await tester.pump();

    verify(
      () => communication.sendTypedCommand(const SystemCommand('G92.1')),
    ).called(1);
    verifyNever(
      () =>
          communication.sendTypedCommand(const FixtureOffsetsRequestCommand()),
    );
    verifyNever(() => tasks.dismissTask(any()));
  });
}
