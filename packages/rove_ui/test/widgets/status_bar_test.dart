import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/src/layouts/status_bar.dart';
import 'package:workbench_shell/workbench_shell.dart';

class _MockUserTasksCubit extends MockCubit<List<UserTask>>
    implements UserTasksCubit {}

class _MockStatusBarViewCubit extends MockCubit<StatusBarViewState>
    implements StatusBarViewCubit {}

UserTask _task(String id, UserTaskType type) => UserTask(
  id: id,
  type: type,
  source: UserTaskSource.guidance,
  title: id,
  description: id,
  defaultAction: const UserTaskAction(
    id: 'dismiss',
    label: 'Dismiss',
    type: UserTaskActionType.dismiss,
  ),
);

Future<void> _pump(
  WidgetTester tester, {
  required List<UserTask> tasks,
  required VoidCallback onUserTasksClick,
}) async {
  final userTasksCubit = _MockUserTasksCubit();
  when(() => userTasksCubit.state).thenReturn(tasks);
  when(
    () => userTasksCubit.stream,
  ).thenAnswer((_) => const Stream<List<UserTask>>.empty());

  final statusBarCubit = _MockStatusBarViewCubit();
  when(() => statusBarCubit.state).thenReturn(const StatusBarViewState());
  when(
    () => statusBarCubit.stream,
  ).thenAnswer((_) => const Stream<StatusBarViewState>.empty());

  final theme = WorkbenchTheme.fromVscodeColorMap(
    const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
  );

  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: <ThemeExtension>[theme]),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<UserTasksCubit>.value(value: userTasksCubit),
          BlocProvider<StatusBarViewCubit>.value(value: statusBarCubit),
        ],
        child: Scaffold(body: StatusBar(onUserTasksClick: onUserTasksClick)),
      ),
    ),
  );
}

void main() {
  group('StatusBar problems summary', () {
    testWidgets('renders WorkbenchStatusBarProblemsItem with per-type counts', (
      tester,
    ) async {
      await _pump(
        tester,
        onUserTasksClick: () {},
        tasks: [
          _task('e1', UserTaskType.error),
          _task('e2', UserTaskType.error),
          _task('w1', UserTaskType.warning),
          _task('g1', UserTaskType.guidance),
          _task('i1', UserTaskType.info),
        ],
      );

      final item = tester.widget<WorkbenchStatusBarProblemsItem>(
        find.byType(WorkbenchStatusBarProblemsItem),
      );
      expect(item.errorCount, 2);
      expect(item.warningCount, 1);
      // Guidance and info collapse into the single "info" bucket.
      expect(item.infoCount, 2);
    });

    testWidgets('tap fires the host-provided callback', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        onUserTasksClick: () => taps++,
        tasks: [_task('w1', UserTaskType.warning)],
      );

      await tester.tap(find.byType(WorkbenchStatusBarProblemsItem));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('omits the primitive when onUserTasksClick is null', (
      tester,
    ) async {
      final userTasksCubit = _MockUserTasksCubit();
      when(() => userTasksCubit.state).thenReturn(const <UserTask>[]);
      when(
        () => userTasksCubit.stream,
      ).thenAnswer((_) => const Stream<List<UserTask>>.empty());

      final statusBarCubit = _MockStatusBarViewCubit();
      when(() => statusBarCubit.state).thenReturn(const StatusBarViewState());
      when(
        () => statusBarCubit.stream,
      ).thenAnswer((_) => const Stream<StatusBarViewState>.empty());

      final theme = WorkbenchTheme.fromVscodeColorMap(
        const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: <ThemeExtension>[theme]),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<UserTasksCubit>.value(value: userTasksCubit),
              BlocProvider<StatusBarViewCubit>.value(value: statusBarCubit),
            ],
            child: const Scaffold(body: StatusBar()),
          ),
        ),
      );

      expect(find.byType(WorkbenchStatusBarProblemsItem), findsNothing);
    });
  });
}
