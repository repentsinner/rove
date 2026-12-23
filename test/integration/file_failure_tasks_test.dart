import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../utils/test_mocks.dart';

final _loadFailed = UserTaskIds.fileManagerOperationFailedFor(
  'load program directory',
);
final _clearFailed = UserTaskIds.fileManagerOperationFailedFor(
  'clear selection',
);

const _entry = ProgramDirectoryEntry(path: 'job.ngc', size: 12);
const _listing = ProgramDirectoryListing(root: '/programs', entries: [_entry]);

/// File-manager failure tasks are event tasks (§spec:derived-state): each
/// stays in the Tasks panel until the operator dismisses it or the
/// failed operation is attempted again.
void main() {
  late MockProgramDirectorySource source;
  late MockFileManagementUseCase useCase;
  late MockProfileRepository profiles;
  late UserTasksRepositoryImpl tasks;
  late EventJournal journal;
  late UserTasksCubit panel;
  late FileManagementBloc bloc;

  final file = GCodeFile(filename: 'job.ngc', content: 'G0 X10');

  setUpAll(() {
    registerFallbackValue(SelectFileRequest(file: file));
  });

  setUp(() {
    source = MockProgramDirectorySource();
    useCase = MockFileManagementUseCase();
    profiles = MockProfileRepository();
    tasks = UserTasksRepositoryImpl();
    journal = EventJournal();
    panel = UserTasksCubit(tasks, journal);
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream<MachineProfile?>.empty());
    when(source.list).thenAnswer((_) async => _listing);
  });

  tearDown(() async {
    await bloc.close();
    await panel.close();
    await journal.close();
    tasks.dispose();
  });

  /// Builds the bloc and waits for the constructor's directory load.
  Future<void> build() async {
    bloc = FileManagementBloc(
      programDirectorySource: source,
      fileManagementUseCase: useCase,
      userTasksRepository: tasks,
      eventJournal: journal,
      profileRepository: profiles,
      link: FakeConnectionStateProvider.opened(),
    );
    await settle(bloc);
  }

  /// The ids the Tasks panel shows, once its owners' changes reach it.
  Future<List<String>> taskIds() async {
    await pumpEventQueue();

    return [for (final t in panel.state) t.id];
  }

  test('a failed directory load leaves its task in the panel', () async {
    when(source.list).thenThrow(const ProgramDirectoryException('unreadable'));

    await build();

    expect(await taskIds(), [_loadFailed]);
  });

  /// Before a connection there is no directory to list, which is a state of
  /// the link, not a failure (§spec:program-library).
  test('a listing awaiting connection leaves no task', () async {
    when(source.list).thenAnswer(
      (_) async => const ProgramDirectoryListing.awaitingConnection(),
    );

    await build();

    expect(await taskIds(), isEmpty);
  });

  test('loading the directory again clears the load failure', () async {
    when(source.list).thenThrow(const ProgramDirectoryException('unreadable'));
    await build();
    when(source.list).thenAnswer((_) async => _listing);

    bloc.add(const FileManagementLoadDirectory());
    await settle(bloc);

    expect(await taskIds(), isEmpty);
  });

  test('a failed fetch leaves a selection-failed task', () async {
    when(
      () => source.fetch(_entry),
    ).thenThrow(const ProgramDirectoryException('checksum mismatch'));
    await build();

    bloc.add(const FileManagementSelectEntry(_entry));
    await settle(bloc);

    expect(await taskIds(), [UserTaskIds.fileManagerFileSelectionFailed]);
  });

  test('a rejected selection leaves a selection-failed task', () async {
    when(() => source.fetch(_entry)).thenAnswer((_) async => file);
    when(() => useCase.selectFile(any())).thenAnswer(
      (_) async => const Result.failure(
        FileError(type: .selectionFailed, message: 'not selectable'),
      ),
    );
    await build();

    bloc.add(const FileManagementSelectEntry(_entry));
    await settle(bloc);

    expect(await taskIds(), [UserTaskIds.fileManagerFileSelectionFailed]);
  });

  /// A program that cannot be read is a condition of the selection, which
  /// pre-run validation reports while it holds (§spec:pre-run-validation).
  test('a processing failure leaves no file-manager task', () async {
    when(() => source.fetch(_entry)).thenAnswer((_) async => file);
    when(() => useCase.selectFile(any())).thenAnswer(
      (_) async => Result.success(
        SelectFileProcessingError(selectedFile: file, message: 'bad word'),
      ),
    );
    await build();

    bloc.add(const FileManagementSelectEntry(_entry));
    await settle(bloc);

    expect(await taskIds(), isEmpty);
  });

  test('selecting again clears the earlier selection failure', () async {
    when(
      () => source.fetch(_entry),
    ).thenThrow(const ProgramDirectoryException('checksum mismatch'));
    await build();
    bloc.add(const FileManagementSelectEntry(_entry));
    await settle(bloc);

    when(() => source.fetch(_entry)).thenAnswer((_) async => file);
    when(() => useCase.selectFile(any())).thenAnswer(
      (_) async => Result.success(SelectFileSuccess(selectedFile: file)),
    );
    bloc.add(const FileManagementSelectEntry(_entry));
    await settle(bloc);

    expect(await taskIds(), isEmpty);
  });

  test('a failed clear leaves an operation-failed task', () async {
    when(() => useCase.clearSelection()).thenAnswer(
      (_) async => const Result.failure(
        FileError(type: .clearFailed, message: 'store locked'),
      ),
    );
    await build();

    bloc.add(const FileManagementClearSelection());
    await settle(bloc);

    expect(await taskIds(), [_clearFailed]);
  });

  test('a dismissed failure does not come back or block a later one', () async {
    when(source.list).thenThrow(const ProgramDirectoryException('unreadable'));
    when(() => useCase.clearSelection()).thenAnswer(
      (_) async => const Result.failure(
        FileError(type: .clearFailed, message: 'store locked'),
      ),
    );
    await build();
    panel.dismissTask(_loadFailed);

    bloc.add(const FileManagementClearSelection());
    await settle(bloc);
    expect(await taskIds(), [_clearFailed]);

    bloc.add(const FileManagementClearSelection());
    await settle(bloc);
    expect(await taskIds(), [_clearFailed]);
  });

  test('two operations that fail each keep their own task', () async {
    when(source.list).thenThrow(const ProgramDirectoryException('unreadable'));
    when(() => useCase.clearSelection()).thenAnswer(
      (_) async => const Result.failure(
        FileError(type: .clearFailed, message: 'store locked'),
      ),
    );
    await build();

    bloc.add(const FileManagementClearSelection());
    await settle(bloc);

    expect(await taskIds(), unorderedEquals([_loadFailed, _clearFailed]));
  });

  test('a directory reload keeps the failure of another operation', () async {
    when(
      () => source.fetch(_entry),
    ).thenThrow(const ProgramDirectoryException('checksum mismatch'));
    when(() => useCase.clearSelection()).thenAnswer(
      (_) async => const Result.failure(
        FileError(type: .clearFailed, message: 'store locked'),
      ),
    );
    await build();
    bloc.add(const FileManagementSelectEntry(_entry));
    bloc.add(const FileManagementClearSelection());
    await settle(bloc);

    bloc.add(const FileManagementLoadDirectory());
    await settle(bloc);

    expect(
      await taskIds(),
      unorderedEquals([
        UserTaskIds.fileManagerFileSelectionFailed,
        _clearFailed,
      ]),
    );
  });
}

/// Waits until [bloc] has drained its queued events and stopped loading.
Future<void> settle(FileManagementBloc bloc) async {
  await pumpEventQueue();
  expect(bloc.state.isLoading, isFalse);
}
