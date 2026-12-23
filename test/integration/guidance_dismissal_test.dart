import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_mocks.dart';

class _MockFileManagementBloc
    extends MockBloc<FileManagementEvent, FileManagementState>
    implements FileManagementBloc {}

class _MockPreRunValidationCubit extends MockCubit<PreRunValidationState>
    implements PreRunValidationCubit {}

final _profile = MachineProfile(
  id: 'profile',
  name: 'Test',
  controllerAddress: 'ws://test',
);

/// An operational lifecycle state. [deviceInfo] tells one emission from
/// the next without touching a fact the ladder reads.
SystemLifecycleState _operational({String? deviceInfo}) => SystemLifecycleState(
  SystemLifecycle.operational(
    capabilities: const {MachineCapability.canRunProgram},
  ),
  deviceInfo: deviceInfo,
);

final _disconnected = SystemLifecycleState(SystemLifecycle.disconnected());

/// A dismissed guidance task follows the repository's dismissal rule
/// (§spec:user-tasks). The guidance cubit and the task repository are the
/// real components; the profile repository and the blocs the ladder reads
/// are stand-ins that hold real values.
void main() {
  late MockProfileRepository profiles;
  late MockSystemLifecycleCubit lifecycle;
  late _MockFileManagementBloc files;
  late _MockPreRunValidationCubit validation;
  late StreamController<SystemLifecycleState> lifecycleStates;
  late UserTasksRepositoryImpl tasks;
  late GuidanceCubit guidance;

  setUp(() {
    profiles = MockProfileRepository();
    lifecycle = MockSystemLifecycleCubit();
    files = _MockFileManagementBloc();
    validation = _MockPreRunValidationCubit();
    lifecycleStates = StreamController.broadcast(sync: true);
    tasks = UserTasksRepositoryImpl();

    when(() => profiles.profilesStream).thenAnswer((_) => const Stream.empty());
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream.empty());
    when(() => profiles.profiles).thenReturn([_profile]);
    when(() => profiles.activeProfile).thenReturn(_profile);
    when(() => lifecycle.stream).thenAnswer((_) => lifecycleStates.stream);
    when(() => lifecycle.state).thenReturn(_operational());
    when(() => files.stream).thenAnswer((_) => const Stream.empty());
    when(() => files.state).thenReturn(FileManagementState());
    when(() => validation.stream).thenAnswer((_) => const Stream.empty());
    when(() => validation.state).thenReturn(const PreRunValidationIdle());

    guidance = GuidanceCubit(
      profileRepository: profiles,
      systemLifecycleCubit: lifecycle,
      fileManagementBloc: files,
      preRunValidationCubit: validation,
      userTasksRepository: tasks,
    );
  });

  tearDown(() async {
    await guidance.close();
    await lifecycleStates.close();
    tasks.dispose();
  });

  Set<String> taskIds() =>
      tasks.getCurrentUserTasks().map((task) => task.id).toSet();

  Future<void> setLifecycle(SystemLifecycleState state) async {
    when(() => lifecycle.state).thenReturn(state);
    lifecycleStates.add(state);
    await pumpEventQueue();
  }

  test('the ladder reports the task for its rung', () {
    expect(guidance.state, isA<GuidanceNeedsFile>());
    expect(taskIds(), {UserTaskIds.sessionNeedsFile});
  });

  test(
    'a dismissed task stays hidden while inputs leave the rung unchanged',
    () async {
      tasks.dismissUserTask(UserTaskIds.sessionNeedsFile);

      // None of these emissions moves the ladder off its rung.
      for (final deviceInfo in ['first', 'second', 'third']) {
        await setLifecycle(_operational(deviceInfo: deviceInfo));
      }

      expect(guidance.state, isA<GuidanceNeedsFile>());
      expect(taskIds(), isEmpty);
    },
  );

  test(
    'a dismissed task returns when the ladder comes back to its rung',
    () async {
      tasks.dismissUserTask(UserTaskIds.sessionNeedsFile);

      await setLifecycle(_disconnected);
      expect(taskIds(), {UserTaskIds.sessionNeedsConnection});
      await setLifecycle(_operational());

      expect(taskIds(), {UserTaskIds.sessionNeedsFile});
    },
  );

  test('a dismissed task returns when a later connection is operational, '
      'though its rung never changed', () async {
    // No profile holds the ladder on its first rung whatever the link does.
    when(() => profiles.profiles).thenReturn(const []);
    when(() => profiles.activeProfile).thenReturn(null);
    await setLifecycle(_disconnected);
    expect(taskIds(), {UserTaskIds.sessionNeedsProfile});
    tasks.dismissUserTask(UserTaskIds.sessionNeedsProfile);

    await setLifecycle(_disconnected);
    expect(taskIds(), isEmpty);
    await setLifecycle(_operational());

    expect(guidance.state, isA<GuidanceNeedsProfile>());
    expect(taskIds(), {UserTaskIds.sessionNeedsProfile});
  });
}
