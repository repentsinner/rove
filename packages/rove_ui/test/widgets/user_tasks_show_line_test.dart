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

void main() {
  // @spec §spec:user-tasks — an event task offers its next step as an
  // action: Show line reveals the line it names in the G-code overlay.
  testWidgets('Show line reveals the line the task names', (tester) async {
    final stopped = UserTask(
      id: runOutcomeTaskId,
      type: UserTaskType.info,
      source: UserTaskSource.programExecution,
      title: 'Run Stopped',
      description: 'Stopped part.ngc at line 20.',
      defaultAction: dismissAction,
      additionalActions: [showLineAction(19)],
    );
    final tasks = _MockUserTasksCubit();
    when(() => tasks.state).thenReturn([stopped]);
    when(() => tasks.stream).thenAnswer((_) => const Stream.empty());
    final guidance = _MockGuidanceCubit();
    when(() => guidance.state).thenReturn(const GuidanceReady());
    when(() => guidance.stream).thenAnswer((_) => const Stream.empty());
    final overlay = MockGCodeOverlayViewCubit();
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
      gCodeOverlayViewCubit: overlay,
    );

    await tester.tap(find.text('Show line'));
    await tester.pump();

    verify(() => overlay.revealLine(19)).called(1);
  });
}
