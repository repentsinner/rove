import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_mocks.dart';

const _entry = ProgramDirectoryEntry(path: 'job.ngc', size: 12);
const _listing = ProgramDirectoryListing(root: '/programs', entries: [_entry]);

final _disconnected = SystemLifecycleState(SystemLifecycle.disconnected());
final _operational = SystemLifecycleState(SystemLifecycle.operational());

/// The G92 lint task is a condition of the selected file
/// (§spec:derived-state): present while the selected program uses G92, and
/// dismissed by the repository's rule (§spec:user-tasks). The file bloc and
/// the task repository are the real components; the lifecycle cubit is a
/// stand-in that emits real lifecycle states.
void main() {
  late MockProgramDirectorySource source;
  late MockFileManagementUseCase useCase;
  late MockProfileRepository profiles;
  late MockSystemLifecycleCubit lifecycle;
  late StreamController<SystemLifecycleState> lifecycleStates;
  late UserTasksRepositoryImpl tasks;
  late FileManagementBloc bloc;

  final withG92 = GCodeFile(filename: 'job.ngc', content: 'G92 X0\nG0 X10');
  final clean = GCodeFile(filename: 'job.ngc', content: 'G0 X10');

  setUpAll(() => registerFallbackValue(SelectFileRequest(file: clean)));

  setUp(() async {
    source = MockProgramDirectorySource();
    useCase = MockFileManagementUseCase();
    profiles = MockProfileRepository();
    lifecycle = MockSystemLifecycleCubit();
    lifecycleStates = StreamController.broadcast(sync: true);
    tasks = UserTasksRepositoryImpl();
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream<MachineProfile?>.empty());
    when(source.list).thenAnswer((_) async => _listing);
    when(() => useCase.clearSelection()).thenAnswer((_) async {
      useCase.held = null;
      return const Result.success(
        ClearAllFilesResult(filesCleared: true, processorCleared: true),
      );
    });
    when(() => lifecycle.stream).thenAnswer((_) => lifecycleStates.stream);
    when(() => lifecycle.state).thenReturn(_disconnected);

    bloc = FileManagementBloc(
      programDirectorySource: source,
      fileManagementUseCase: useCase,
      userTasksRepository: tasks,
      eventJournal: EventJournal(),
      profileRepository: profiles,
      link: FakeConnectionStateProvider.opened(),
      systemLifecycleCubit: lifecycle,
    );
    await pumpEventQueue();
  });

  tearDown(() async {
    await bloc.close();
    await lifecycleStates.close();
    tasks.dispose();
  });

  bool hasLintTask() => tasks.getCurrentUserTasks().any(
    (task) => task.id == UserTaskIds.programLintG92Usage,
  );

  /// Selects the entry, which the directory serves as [file].
  Future<void> select(GCodeFile file) async {
    when(() => source.fetch(_entry)).thenAnswer((_) async => file);
    when(() => useCase.selectFile(any())).thenAnswer((_) async {
      useCase.held = file;
      return Result.success(SelectFileSuccess(selectedFile: file));
    });
    bloc.add(const FileManagementSelectEntry(_entry));
    await pumpEventQueue();
  }

  Future<void> setLifecycle(SystemLifecycleState state) async {
    when(() => lifecycle.state).thenReturn(state);
    lifecycleStates.add(state);
    await pumpEventQueue();
  }

  test('is present while the selected program uses G92', () async {
    await select(withG92);
    expect(hasLintTask(), isTrue);

    await select(clean);
    expect(hasLintTask(), isFalse);
  });

  test('leaves when the selection is cleared', () async {
    await select(withG92);

    bloc.add(const FileManagementClearSelection());
    await pumpEventQueue();

    expect(hasLintTask(), isFalse);
  });

  test(
    'stays hidden once dismissed when the program is selected again',
    () async {
      await select(withG92);
      tasks.dismissUserTask(UserTaskIds.programLintG92Usage);

      await select(GCodeFile(filename: 'job.ngc', content: withG92.content));

      expect(hasLintTask(), isFalse);
    },
  );

  test(
    'returns once dismissed when a later connection is operational',
    () async {
      await select(withG92);
      tasks.dismissUserTask(UserTaskIds.programLintG92Usage);

      await setLifecycle(_operational);

      expect(hasLintTask(), isTrue);
    },
  );

  test('leaves the setup reporter\'s sanity tasks alone', () async {
    final sanityTask = MachineSetupTaskPolicy.sanityTasks(
      phase: SystemPhase.operational,
      toolChangePosition: Point.xyz(0.0, 0.0, 0.0),
    ).single;
    tasks.replaceConditionTasks(.sanityCheck, [sanityTask]);

    await select(withG92);
    await select(clean);

    expect(tasks.getCurrentUserTasks().single.id, sanityTask.id);
  });
}
