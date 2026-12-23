import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/file_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockProgramDirectorySource extends Mock
    implements ProgramDirectorySource {}

class MockFileManagementUseCase extends Mock implements FileManagementUseCase {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockProfileRepository extends Mock implements ProfileRepository {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class MockMessageDistributor extends Mock implements MessageDistributor {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

const _entry = ProgramDirectoryEntry(path: 'rove/job.ngc', size: 12);

final _secondProfile = MachineProfile(
  id: 'second',
  name: 'Second',
  controllerAddress: 'controller.test',
  programDirectory: '/second',
);

const _connected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// The journal the bloc under test publishes to. Each test's setUp
/// replaces it.
var _journal = EventJournal();

/// The tasks the bloc published for the operator to review, oldest first.
List<UserTask> _reported() => [
  for (final entry in _journal.state.entries) ?entry.event.attention,
];

FileManagementBloc _buildBloc({
  required MockProgramDirectorySource source,
  required MockFileManagementUseCase mockUseCase,
  required MockUserTasksRepository mockUserTasks,
  required MockProfileRepository mockProfiles,
  MockSystemLifecycleCubit? mockLifecycle,
  MessageDistributor? messageDistributor,
  ConnectionStateProvider? link,
  CommunicationRepository? communicationRepository,
  ProgramExecutionBloc? programExecution,
}) {
  return FileManagementBloc(
    programDirectorySource: source,
    fileManagementUseCase: mockUseCase,
    userTasksRepository: mockUserTasks,
    eventJournal: _journal,
    profileRepository: mockProfiles,
    link: link ?? FakeConnectionStateProvider.opened(),
    systemLifecycleCubit: mockLifecycle,
    messageDistributor: messageDistributor,
    communicationRepository: communicationRepository,
    programExecution: programExecution,
  );
}

void main() {
  late MockProgramDirectorySource source;
  late MockFileManagementUseCase mockUseCase;
  late MockUserTasksRepository mockUserTasks;
  late MockProfileRepository mockProfiles;

  /// The program the file repository holds selected, which the use case
  /// reads out, and the stream that says when it changed.
  GCodeFile? held;
  late StreamController<GCodeFile?> selections;

  /// The repository comes to hold [file] selected, or none.
  void repositoryHolds(GCodeFile? file) {
    held = file;
    selections.add(file);
  }

  setUpAll(() {
    final dummyFile = GCodeFile(filename: '', content: '');
    registerFallbackValue(SelectFileRequest(file: dummyFile));
    registerFallbackValue(
      UserTask(
        id: '',
        type: UserTaskType.warning,
        source: UserTaskSource.fileManager,
        title: '',
        description: '',
        defaultAction: dismissAction,
      ),
    );
    registerFallbackValue(UserTaskSource.fileManager);
    registerFallbackValue(const ProgramOpenCommand(''));
    registerFallbackValue(const ProgramDirectoryEntry(path: '', size: 0));
  });

  setUp(() {
    source = MockProgramDirectorySource();
    mockUseCase = MockFileManagementUseCase();
    mockUserTasks = MockUserTasksRepository();
    _journal = EventJournal();
    addTearDown(_journal.close);
    mockProfiles = MockProfileRepository();
    held = null;
    selections = StreamController<GCodeFile?>.broadcast();
    addTearDown(selections.close);
    when(() => mockUseCase.selectedProgram).thenAnswer((_) => held);
    when(
      () => mockUseCase.selectedProgramChanges,
    ).thenAnswer((_) => selections.stream);
    // No active-profile changes by default.
    when(
      () => mockProfiles.activeProfileStream,
    ).thenAnswer((_) => const Stream<MachineProfile?>.empty());
    // Default listing is unset (no directory configured).
    when(
      source.list,
    ).thenAnswer((_) async => const ProgramDirectoryListing.unset());
  });

  group('directory loading (§spec:program-library)', () {
    blocTest<FileManagementBloc, FileManagementState>(
      'initial load populates entries from the source listing',
      build: () {
        when(source.list).thenAnswer(
          (_) async => const ProgramDirectoryListing(
            root: '/programs',
            entries: [
              ProgramDirectoryEntry(path: 'a.nc', size: 10),
              _entry,
            ],
          ),
        );
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
        );
      },
      // Initial load fires from the constructor.
      expect: () => [
        predicate<FileManagementState>((s) => s.isLoading),
        predicate<FileManagementState>(
          (s) =>
              !s.isLoading &&
              s.entries.length == 2 &&
              !s.directoryUnset &&
              s.directoryRoot == '/programs' &&
              s.directoryName == 'programs',
        ),
      ],
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'controller-owned listing is not operator-settable (LinuxCNC)',
      build: () {
        when(source.list).thenAnswer(
          (_) async => const ProgramDirectoryListing(
            root: '/files',
            entries: [ProgramDirectoryEntry(path: 'sample.nc', size: 10)],
            operatorSettable: false,
          ),
        );
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
        );
      },
      expect: () => [
        predicate<FileManagementState>((s) => s.isLoading),
        predicate<FileManagementState>(
          (s) =>
              !s.isLoading && !s.directoryUnset && !s.directoryOperatorSettable,
        ),
      ],
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'unset listing yields directoryUnset',
      build: () => _buildBloc(
        source: source,
        mockUseCase: mockUseCase,
        mockUserTasks: mockUserTasks,
        mockProfiles: mockProfiles,
      ),
      expect: () => [
        predicate<FileManagementState>((s) => s.isLoading),
        predicate<FileManagementState>(
          (s) => !s.isLoading && s.entries.isEmpty && s.directoryUnset,
        ),
      ],
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'awaiting-connection listing replaces a listed directory',
      setUp: () {
        var calls = 0;
        when(source.list).thenAnswer(
          (_) async => calls++ == 0
              ? const ProgramDirectoryListing(
                  root: '/programs',
                  entries: [ProgramDirectoryEntry(path: 'a.nc', size: 1)],
                )
              : const ProgramDirectoryListing.awaitingConnection(),
        );
      },
      build: () => _buildBloc(
        source: source,
        mockUseCase: mockUseCase,
        mockUserTasks: mockUserTasks,
        mockProfiles: mockProfiles,
      ),
      act: (bloc) async {
        await Future<void>.delayed(Duration.zero);
        bloc.add(const FileManagementLoadDirectory());
      },
      skip: 3,
      expect: () => [
        predicate<FileManagementState>(
          (s) =>
              !s.isLoading &&
              s.directoryAwaitingConnection &&
              !s.directoryUnset &&
              s.entries.isEmpty &&
              s.directoryRoot == null &&
              s.directoryName == null,
        ),
      ],
    );
  });

  /// @spec §spec:memoized-derivations — a listing carries the profile and
  /// the link it was requested under, and a mismatched result is discarded
  group('a listing that finishes late', () {
    const first = ProgramDirectoryListing(
      root: '/first',
      entries: [ProgramDirectoryEntry(path: 'first.nc', size: 1)],
    );
    const second = ProgramDirectoryListing(
      root: '/second',
      entries: [ProgramDirectoryEntry(path: 'second.nc', size: 1)],
    );

    late List<Completer<ProgramDirectoryListing>> listings;
    late StreamController<MachineProfile?> profiles;
    late FakeConnectionStateProvider link;

    setUp(() {
      listings = [];
      profiles = StreamController<MachineProfile?>.broadcast(sync: true);
      link = FakeConnectionStateProvider.opened();
      when(
        () => mockProfiles.activeProfileStream,
      ).thenAnswer((_) => profiles.stream);
      when(source.list).thenAnswer((_) {
        final listing = Completer<ProgramDirectoryListing>();
        listings.add(listing);
        return listing.future;
      });
    });

    tearDown(() => profiles.close());

    FileManagementBloc build() => _buildBloc(
      source: source,
      mockUseCase: mockUseCase,
      mockUserTasks: mockUserTasks,
      mockProfiles: mockProfiles,
      link: link,
    );

    /// The operator switches to [profile].
    void switchTo(MachineProfile profile) {
      when(() => mockProfiles.activeProfile).thenReturn(profile);
      profiles.add(profile);
    }

    test('does not replace the listing of the profile switched to', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      switchTo(_secondProfile);
      await pumpEventQueue();
      expect(listings, hasLength(2));
      listings[1].complete(second);
      await pumpEventQueue();
      listings[0].complete(first);
      await pumpEventQueue();

      expect(bloc.state.directoryRoot, '/second');
      expect(bloc.state.entries.single.path, 'second.nc');
      expect(bloc.state.isLoading, isFalse);
    });

    test('does not report its failure over the newer listing', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      switchTo(_secondProfile);
      await pumpEventQueue();
      listings[1].complete(second);
      await pumpEventQueue();
      listings[0].completeError(const ProgramDirectoryException('gone'));
      await pumpEventQueue();

      expect(bloc.state.directoryRoot, '/second');
      expect(_reported(), isEmpty);
    });

    test('is not shown when its profile changed and nothing newer was '
        'requested', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      // The profile changes, and the stream has not said so yet.
      when(() => mockProfiles.activeProfile).thenReturn(_secondProfile);
      listings.single.complete(first);
      await pumpEventQueue();

      expect(bloc.state.directoryRoot, isNull);
      expect(bloc.state.entries, isEmpty);
      expect(bloc.state.isLoading, isFalse);
    });

    test('is not shown on another link', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      link
        ..emit(const CncDisconnected())
        ..emit(_connected);
      listings.single.complete(first);
      await pumpEventQueue();

      expect(bloc.state.directoryRoot, isNull);
      expect(bloc.state.entries, isEmpty);
      expect(bloc.state.isLoading, isFalse);
    });
  });

  group('select entry fetches, processes, renders (§spec:program-library)', () {
    final file = GCodeFile(
      filename: 'job.ngc',
      content: 'G0 X10\nG1 X20 F500\nG2 X30 I5',
    );
    final lines = file.content.split('\n');
    final expectedSnapshots = GCodeModalStateTracker.buildSnapshots(lines);

    blocTest<FileManagementBloc, FileManagementState>(
      'fetches the entry, processes it, and caches modal snapshots',
      build: () {
        when(() => source.fetch(_entry)).thenAnswer((_) async => file);
        when(() => mockUseCase.selectFile(any())).thenAnswer((_) async {
          repositoryHolds(file);
          return Result.success(SelectFileSuccess(selectedFile: file));
        });
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
        );
      },
      // Skip the initial load's two states.
      skip: 2,
      act: (bloc) => bloc.add(const FileManagementSelectEntry(_entry)),
      expect: () => [
        predicate<FileManagementState>(
          (s) => s.isLoading && s.modalSnapshots.isEmpty,
        ),
        // The fetch ends, and then the selection follows the repository
        // through its own event, the one writer of the selection.
        predicate<FileManagementState>((s) => !s.isLoading && !s.hasSelection),
        predicate<FileManagementState>(
          (s) =>
              !s.isLoading &&
              s.selectedFile == file &&
              s.modalSnapshots.length == expectedSnapshots.length &&
              s.modalSnapshots[0] == expectedSnapshots[0],
        ),
      ],
      verify: (_) {
        // The run flow reads the selected file via FileRepository; the bloc
        // routes selection through the use case, which calls selectFile.
        verify(() => mockUseCase.selectFile(any())).called(1);
      },
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'fetch failure reports a user task and does not select',
      build: () {
        when(
          () => source.fetch(_entry),
        ).thenThrow(const ProgramDirectoryException('boom'));
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
        );
      },
      skip: 2,
      act: (bloc) => bloc.add(const FileManagementSelectEntry(_entry)),
      expect: () => [
        predicate<FileManagementState>((s) => s.isLoading),
        predicate<FileManagementState>((s) => !s.isLoading && !s.hasSelection),
      ],
      verify: (_) {
        verifyNever(() => mockUseCase.selectFile(any()));
        expect(_reported(), hasLength(1));
      },
    );
  });

  /// @spec §spec:derived-state — the file repository owns the selected
  /// program, and the state shows the repository's value
  group('the selection follows the file repository', () {
    final file = GCodeFile(filename: 'job.ngc', content: 'G0 X10\nG1 X20 F500');

    FileManagementBloc build() => _buildBloc(
      source: source,
      mockUseCase: mockUseCase,
      mockUserTasks: mockUserTasks,
      mockProfiles: mockProfiles,
    );

    test('a bloc built over a repository that holds a program shows '
        'it', () async {
      held = file;
      final bloc = build();
      addTearDown(bloc.close);

      expect(bloc.state.selectedFile, same(file));
      expect(bloc.state.modalSnapshots, hasLength(2));
    });

    test('a program the repository comes to hold by another path is '
        'shown, and leaves when the repository drops it', () async {
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      repositoryHolds(file);
      await pumpEventQueue();
      expect(bloc.state.selectedFile, same(file));
      expect(bloc.state.modalSnapshots, hasLength(2));

      repositoryHolds(null);
      await pumpEventQueue();
      expect(bloc.state.selectedFile, isNull);
      expect(bloc.state.modalSnapshots, isEmpty);
    });

    test('a clear the repository refuses leaves the program shown', () async {
      held = file;
      when(() => mockUseCase.clearSelection()).thenAnswer(
        (_) async => const Result.failure(
          FileError(type: .clearFailed, message: 'refused'),
        ),
      );
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(const FileManagementClearSelection());
      await pumpEventQueue();

      expect(bloc.state.selectedFile, same(file));
      expect(bloc.state.isLoading, isFalse);
    });

    test('a selection the repository refuses shows what the repository '
        'holds', () async {
      when(() => source.fetch(_entry)).thenAnswer((_) async => file);
      when(() => mockUseCase.selectFile(any())).thenAnswer(
        (_) async => const Result.failure(
          FileError(type: .selectionFailed, message: 'refused'),
        ),
      );
      final bloc = build();
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(const FileManagementSelectEntry(_entry));
      await pumpEventQueue();

      expect(bloc.state.selectedFile, isNull);
      expect(bloc.state.isLoading, isFalse);
    });
  });

  group('clear selection (§spec:program-library)', () {
    final file = GCodeFile(filename: 'job.ngc', content: 'G0 X10');

    blocTest<FileManagementBloc, FileManagementState>(
      'ClearSelection nulls selectedFile and snapshots',
      build: () {
        held = file;
        when(() => mockUseCase.clearSelection()).thenAnswer((_) async {
          repositoryHolds(null);
          return const Result.success(
            ClearAllFilesResult(filesCleared: true, processorCleared: true),
          );
        });
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
        );
      },
      seed: () => FileManagementState(
        selectedFile: file,
        modalSnapshots: GCodeModalStateTracker.buildSnapshots(['G0 X10']),
      ),
      skip: 2,
      act: (bloc) => bloc.add(const FileManagementClearSelection()),
      expect: () => [
        predicate<FileManagementState>((s) => s.isLoading && s.hasSelection),
        // The clear ends, and then the selection follows the repository
        // through its own event.
        predicate<FileManagementState>((s) => !s.isLoading && s.hasSelection),
        predicate<FileManagementState>(
          (s) => !s.isLoading && !s.hasSelection && s.modalSnapshots.isEmpty,
        ),
      ],
    );
  });

  group('lifecycle guard (§spec:program-library)', () {
    final file = GCodeFile(filename: 'job.ngc', content: 'G0 X10');

    late MockSystemLifecycleCubit mockLifecycle;
    late StreamController<SystemLifecycleState> lifecycleController;

    setUp(() {
      mockLifecycle = MockSystemLifecycleCubit();
      lifecycleController = StreamController<SystemLifecycleState>.broadcast();
      when(
        () => mockLifecycle.stream,
      ).thenAnswer((_) => lifecycleController.stream);
    });

    tearDown(() {
      lifecycleController.close();
    });

    /// @spec §spec:derived-state — the guard is read from the lifecycle at
    /// construction, not only on its next change.
    test('a bloc built while the machine runs does not offer file '
        'changes', () {
      when(() => mockLifecycle.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            activityState: const ActivityExecuting(
              context: ExecutionContext.program,
            ),
          ),
        ),
      );
      final bloc = _buildBloc(
        source: source,
        mockUseCase: mockUseCase,
        mockUserTasks: mockUserTasks,
        mockProfiles: mockProfiles,
        mockLifecycle: mockLifecycle,
      );
      addTearDown(bloc.close);

      expect(bloc.state.canModifyFileList, isFalse);
    });

    blocTest<FileManagementBloc, FileManagementState>(
      'rejects ClearSelection when machine is jogging',
      build: () {
        when(() => mockLifecycle.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityJogging()),
          ),
        );
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
        );
      },
      seed: () => FileManagementState(selectedFile: file),
      skip: 2,
      act: (bloc) => bloc.add(const FileManagementClearSelection()),
      expect: () => <FileManagementState>[],
      verify: (_) {
        verifyNever(() => mockUseCase.clearSelection());
        expect(_reported(), hasLength(1));
        expect(
          _reported().single.description,
          'File manager operation "clear selection" failed: Cannot modify '
          'files while the machine is active. '
          'Try the operation again or check the file status.',
        );
      },
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'canModifyFileList updates when lifecycle transitions to active',
      build: () {
        when(
          () => mockLifecycle.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
        );
      },
      skip: 2,
      act: (bloc) {
        lifecycleController.add(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityExecuting(
                context: ExecutionContext.program,
              ),
            ),
          ),
        );
      },
      expect: () => [
        predicate<FileManagementState>((s) => !s.canModifyFileList),
      ],
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'reloads the directory when the connection becomes operational '
      '(LinuxCNC root resolves from the controller, §spec:program-library)',
      build: () {
        // Created while disconnected: the directory is not resolvable yet, so
        // the constructor's initial load finds nothing.
        when(
          () => mockLifecycle.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
        when(source.list).thenAnswer(
          (_) async => const ProgramDirectoryListing(
            root: '/files',
            entries: [ProgramDirectoryEntry(path: 'sample.nc', size: 10)],
          ),
        );
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
        );
      },
      skip: 2, // initial constructor load (loading + loaded)
      act: (bloc) {
        lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.operational()),
        );
      },
      expect: () => [
        predicate<FileManagementState>((s) => s.isLoading),
        predicate<FileManagementState>(
          (s) => !s.isLoading && s.entries.length == 1 && !s.directoryUnset,
        ),
      ],
      verify: (_) {
        // list() runs once for the initial (disconnected) load and again when
        // the connection becomes operational.
        verify(source.list).called(2);
      },
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'does not reload while staying operational (no false→true edge)',
      build: () {
        when(
          () => mockLifecycle.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
        );
      },
      skip: 2,
      act: (bloc) {
        lifecycleController.add(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityJogging()),
          ),
        );
      },
      verify: (_) {
        // Only the constructor's initial load — no reload on an
        // operational→operational transition.
        verify(source.list).called(1);
      },
    );

    blocTest<FileManagementBloc, FileManagementState>(
      'clears a controller-owned listing and selection on disconnect '
      '(LinuxCNC, §spec:program-library)',
      build: () {
        when(
          () => mockLifecycle.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
        when(source.list).thenAnswer(
          (_) async => const ProgramDirectoryListing(
            root: '/nc_files',
            entries: [ProgramDirectoryEntry(path: 'sample.nc', size: 10)],
            operatorSettable: false,
          ),
        );
        when(() => mockUseCase.clearSelection()).thenAnswer((_) async {
          repositoryHolds(null);
          return const Result.success(
            ClearAllFilesResult(filesCleared: true, processorCleared: true),
          );
        });
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
        );
      },
      skip: 2, // initial load (loading + loaded)
      act: (bloc) async {
        // Let the initial controller-owned load settle so the disconnect gate
        // (directoryOperatorSettable == false) reads the loaded listing.
        await bloc.stream.firstWhere((s) => !s.directoryOperatorSettable);
        lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.disconnected()),
        );
      },
      expect: () => [
        predicate<FileManagementState>(
          (s) =>
              s.entries.isEmpty &&
              !s.hasSelection &&
              s.directoryRoot == null &&
              s.directoryOperatorSettable,
        ),
      ],
      verify: (_) {
        verify(() => mockUseCase.clearSelection()).called(1);
      },
    );

    /// @spec §spec:derived-state — the state shows the selection its owner
    /// holds, whatever a clear returned
    test('a disconnect whose clear the repository refuses keeps the '
        'program shown, and reports the failure', () async {
      final program = GCodeFile(filename: 'sample.nc', content: 'G0 X10');
      held = program;
      when(
        () => mockLifecycle.state,
      ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
      when(source.list).thenAnswer(
        (_) async => const ProgramDirectoryListing(
          root: '/nc_files',
          entries: [ProgramDirectoryEntry(path: 'sample.nc', size: 10)],
          operatorSettable: false,
        ),
      );
      when(() => mockUseCase.clearSelection()).thenAnswer(
        (_) async => const Result.failure(
          FileError(type: .clearFailed, message: 'refused'),
        ),
      );
      final bloc = _buildBloc(
        source: source,
        mockUseCase: mockUseCase,
        mockUserTasks: mockUserTasks,
        mockProfiles: mockProfiles,
        mockLifecycle: mockLifecycle,
      );
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((s) => !s.directoryOperatorSettable);
      clearInteractions(mockUserTasks);

      lifecycleController.add(
        SystemLifecycleState(SystemLifecycle.disconnected()),
      );
      await pumpEventQueue();

      expect(bloc.state.entries, isEmpty);
      // The start gate reads the repository, which still holds the program.
      expect(bloc.state.selectedFile, same(program));
      expect(_reported(), hasLength(1));
    });

    blocTest<FileManagementBloc, FileManagementState>(
      'keeps a local directory and selection on disconnect '
      '(grblHAL, §spec:program-library)',
      build: () {
        when(
          () => mockLifecycle.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
        when(source.list).thenAnswer(
          (_) async => const ProgramDirectoryListing(
            root: '/home/user/jobs',
            entries: [ProgramDirectoryEntry(path: 'sample.nc', size: 10)],
          ),
        );
        return _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
        );
      },
      skip: 2, // initial load (loading + loaded)
      act: (bloc) {
        lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.disconnected()),
        );
      },
      expect: () => <FileManagementState>[],
      verify: (_) {
        // Local directory is independent of the link — no clear on disconnect.
        verifyNever(() => mockUseCase.clearSelection());
      },
    );
  });

  // The loaded program is a projection of the controller's reported open file
  // (LinuxCNC stat.file), not of Rove's own selection
  // (§spec:linuxcnc-program-execution). A program opened on the controller — by
  // the native GUI, a pendant, or re-derived on reconnect — fetches its bytes
  // from nc_files and renders identically to an operator pick. These tests
  // drive the real sequence (controller reports stat.file → Rove fetches +
  // renders) and never stub the local selection to hand the projection bytes.
  group(
    'externally-opened program render (§spec:linuxcnc-program-execution)',
    () {
      const root = '/home/cnc/nc_files';
      const controllerPath = '$root/panel.ngc';
      // The projection derives a directory-relative entry from stat.file; it
      // carries no size (size 0), distinct from the operator-pick entry below.
      const projectedEntry = ProgramDirectoryEntry(path: 'panel.ngc', size: 0);
      const pickedEntry = ProgramDirectoryEntry(path: 'panel.ngc', size: 1024);
      final panelFile = GCodeFile(
        filename: 'panel.ngc',
        content: 'G0 X1\nG1 X2 F100',
      );

      late MockMessageDistributor distributor;
      late StreamController<LoadedProgramUpdate> loadedProgram;
      late MockSystemLifecycleCubit mockLifecycle;
      late StreamController<SystemLifecycleState> lifecycleController;
      late FakeConnectionStateProvider link;

      setUp(() {
        link = FakeConnectionStateProvider.opened();
        distributor = MockMessageDistributor();
        loadedProgram = StreamController<LoadedProgramUpdate>.broadcast();
        when(
          () => distributor.loadedProgramUpdates,
        ).thenAnswer((_) => loadedProgram.stream);

        mockLifecycle = MockSystemLifecycleCubit();
        lifecycleController =
            StreamController<SystemLifecycleState>.broadcast();
        when(
          () => mockLifecycle.stream,
        ).thenAnswer((_) => lifecycleController.stream);
        when(
          () => mockLifecycle.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));

        // The controller owns the LinuxCNC nc_files listing (not settable).
        when(source.list).thenAnswer(
          (_) async => const ProgramDirectoryListing(
            root: root,
            entries: [pickedEntry],
            operatorSettable: false,
          ),
        );
        when(
          () => source.fetch(projectedEntry),
        ).thenAnswer((_) async => panelFile);
        when(
          () => source.fetch(pickedEntry),
        ).thenAnswer((_) async => panelFile);
        when(() => mockUseCase.selectFile(any())).thenAnswer((_) async {
          repositoryHolds(panelFile);
          return Result.success(SelectFileSuccess(selectedFile: panelFile));
        });
        when(() => mockUseCase.clearSelection()).thenAnswer((_) async {
          repositoryHolds(null);
          return const Result.success(
            ClearAllFilesResult(filesCleared: true, processorCleared: true),
          );
        });
      });

      tearDown(() {
        loadedProgram.close();
        lifecycleController.close();
      });

      FileManagementBloc build() => _buildBloc(
        source: source,
        mockUseCase: mockUseCase,
        mockUserTasks: mockUserTasks,
        mockProfiles: mockProfiles,
        mockLifecycle: mockLifecycle,
        messageDistributor: distributor,
        link: link,
      );

      /// @spec §spec:memoized-derivations — a fetch carries the link it was
      /// asked on, and a result of another link is discarded
      test('drops a fetch that finishes on another link', () async {
        final fetch = Completer<GCodeFile>();
        when(
          () => source.fetch(projectedEntry),
        ).thenAnswer((_) => fetch.future);
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        // The link drops and another opens while the fetch is in flight.
        link
          ..emit(const CncDisconnected())
          ..emit(_connected);
        fetch.complete(panelFile);
        await pumpEventQueue();

        verifyNever(() => mockUseCase.selectFile(any()));
        expect(bloc.state.hasSelection, isFalse);
        expect(bloc.state.isLoading, isFalse);
      });

      /// @spec §spec:memoized-derivations — a dropped result leaves no
      /// answer behind it
      test('fetches the open program again after a fetch dropped for a '
          'changed program folder', () async {
        final fetch = Completer<GCodeFile>();
        when(
          () => source.fetch(projectedEntry),
        ).thenAnswer((_) => fetch.future);
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        // The operator points the profile at another folder while the
        // fetch is in flight, on the same link.
        when(() => mockProfiles.activeProfile).thenReturn(_secondProfile);
        fetch.complete(panelFile);
        await pumpEventQueue();
        verifyNever(() => mockUseCase.selectFile(any()));

        when(
          () => source.fetch(projectedEntry),
        ).thenAnswer((_) async => panelFile);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

        verify(() => source.fetch(projectedEntry)).called(2);
      });

      test('keeps a fetch in flight across a profile edit that leaves the '
          'program folder', () async {
        final fetch = Completer<GCodeFile>();
        when(
          () => source.fetch(projectedEntry),
        ).thenAnswer((_) => fetch.future);
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        // A rename: the folder the fetch reads is the same.
        when(() => mockProfiles.activeProfile).thenReturn(
          MachineProfile(
            id: 'renamed',
            name: 'Renamed',
            controllerAddress: 'controller.test',
          ),
        );
        fetch.complete(panelFile);
        await pumpEventQueue();

        expect(bloc.state.selectedFile, panelFile);
      });

      test('fetches again a program picked in the Explorer when the '
          'controller closes and opens it', () async {
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);
        bloc.add(const FileManagementSelectEntry(pickedEntry));
        await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();
        loadedProgram.add(
          const LoadedProgramUpdate(path: '', activity: ActivityIdle()),
        );
        await pumpEventQueue();
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        verify(() => source.fetch(projectedEntry)).called(1);
      });

      test('fetches the open program again after the selection is '
          'cleared', () async {
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

        bloc.add(const FileManagementClearSelection());
        await bloc.stream.firstWhere((s) => !s.hasSelection);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        verify(() => source.fetch(projectedEntry)).called(2);
      });

      // Picking a program in the controller's directory is a command: the
      // controller opens it, and the program the controller then reports
      // open is what renders (§spec:linuxcnc-program-execution, #976).
      group('a pick in the controller-owned directory', () {
        const otherPath = '$root/other.ngc';
        const otherEntry = ProgramDirectoryEntry(path: 'other.ngc', size: 0);
        final otherFile = GCodeFile(filename: 'other.ngc', content: 'G0 X9');
        late MockCommunicationRepository communication;

        setUp(() {
          communication = MockCommunicationRepository();
          when(
            () => communication.sendCommand(any()),
          ).thenAnswer((_) async => true);
          when(
            () => source.fetch(otherEntry),
          ).thenAnswer((_) async => otherFile);
          // The repository holds whichever program is selected.
          when(() => mockUseCase.selectFile(any())).thenAnswer((call) async {
            final request =
                call.positionalArguments.single as SelectFileRequest;
            repositoryHolds(request.file);
            return Result.success(
              SelectFileSuccess(selectedFile: request.file),
            );
          });
        });

        FileManagementBloc buildWithCommands() => _buildBloc(
          source: source,
          mockUseCase: mockUseCase,
          mockUserTasks: mockUserTasks,
          mockProfiles: mockProfiles,
          mockLifecycle: mockLifecycle,
          messageDistributor: distributor,
          link: link,
          communicationRepository: communication,
        );

        /// The bloc, listing the controller's directory with [otherPath]
        /// already open and shown.
        Future<FileManagementBloc> showingOther() async {
          final bloc = buildWithCommands();
          addTearDown(bloc.close);
          await bloc.stream.firstWhere((s) => s.directoryRoot == root);
          loadedProgram.add(
            const LoadedProgramUpdate(
              path: otherPath,
              activity: ActivityIdle(),
            ),
          );
          await bloc.stream.firstWhere(
            (s) => s.selectedFile?.filename == 'other.ngc',
          );
          return bloc;
        }

        test('opens the pick on the controller and fetches nothing', () async {
          final bloc = await showingOther();

          bloc.add(const FileManagementSelectEntry(pickedEntry));
          await pumpEventQueue();

          verify(
            () => communication.sendCommand(
              const ProgramOpenCommand(controllerPath),
            ),
          ).called(1);
          verifyNever(() => source.fetch(pickedEntry));
          expect(bloc.state.selectedFile?.filename, 'other.ngc');
        });

        test('shows the pick once the controller reports it open', () async {
          final bloc = await showingOther();

          bloc.add(const FileManagementSelectEntry(pickedEntry));
          await pumpEventQueue();
          // Reports sent before the controller acted on the open.
          loadedProgram
            ..add(
              const LoadedProgramUpdate(
                path: otherPath,
                activity: ActivityIdle(),
              ),
            )
            ..add(
              const LoadedProgramUpdate(
                path: otherPath,
                activity: ActivityIdle(),
              ),
            );
          await pumpEventQueue();
          expect(bloc.state.selectedFile?.filename, 'other.ngc');

          loadedProgram.add(
            const LoadedProgramUpdate(
              path: controllerPath,
              activity: ActivityIdle(),
            ),
          );
          await bloc.stream.firstWhere(
            (s) => s.selectedFile?.filename == 'panel.ngc',
          );
          verify(() => source.fetch(otherEntry)).called(1);
        });

        test('reports a pick the controller would not open', () async {
          when(
            () => communication.sendCommand(any()),
          ).thenAnswer((_) async => false);
          final bloc = await showingOther();

          bloc.add(const FileManagementSelectEntry(pickedEntry));
          await pumpEventQueue();

          expect(
            _reported().where(
              (task) =>
                  task.id ==
                  UserTaskIds.fileManagerOperationFailedFor('open program'),
            ),
            hasLength(1),
          );
          expect(bloc.state.selectedFile?.filename, 'other.ngc');
        });

        group('while a run holds its program', () {
          late MockProgramExecutionBloc execution;
          late StreamController<ProgramExecutionState> runs;
          final paused = ProgramExecutionPaused(
            programFile: otherFile,
            totalCommands: 1,
            commandsSent: 0,
            commandsAcknowledged: 0,
            startTime: DateTime(2026),
          );
          final stopped = ProgramExecutionStopped(
            programFile: otherFile,
            elapsedTime: const Duration(seconds: 3),
            lineReached: 1,
          );

          setUp(() {
            execution = MockProgramExecutionBloc();
            runs = StreamController<ProgramExecutionState>.broadcast();
            when(() => execution.state).thenReturn(paused);
            when(() => execution.stream).thenAnswer((_) => runs.stream);
          });
          tearDown(() => runs.close());

          Future<FileManagementBloc> holding() async {
            final bloc = _buildBloc(
              source: source,
              mockUseCase: mockUseCase,
              mockUserTasks: mockUserTasks,
              mockProfiles: mockProfiles,
              mockLifecycle: mockLifecycle,
              messageDistributor: distributor,
              link: link,
              communicationRepository: communication,
              programExecution: execution,
            );
            addTearDown(bloc.close);
            await bloc.stream.firstWhere((s) => s.directoryRoot == root);
            return bloc;
          }

          test('refuses a pick and says why', () async {
            final bloc = await holding();

            bloc.add(const FileManagementSelectEntry(pickedEntry));
            await pumpEventQueue();

            verifyNever(() => communication.sendCommand(any()));
            verifyNever(() => source.fetch(pickedEntry));
            final refusals = _reported().where(
              (task) =>
                  task.id ==
                  UserTaskIds.fileManagerOperationFailedFor('select program'),
            );
            expect(refusals, hasLength(1));
            expect(
              refusals.single.description,
              'File manager operation "select program" failed: Stop the job '
              'before choosing another program.. '
              'Try the operation again or check the file status.',
            );
          });

          test('reads as not modifiable until the run ends', () async {
            final bloc = await holding();
            expect(bloc.state.canModifyFileList, isFalse);

            when(() => execution.state).thenReturn(stopped);
            runs.add(stopped);
            await bloc.stream.firstWhere((s) => s.canModifyFileList);
          });

          test('accepts a pick once the run has ended', () async {
            final bloc = await holding();
            when(() => execution.state).thenReturn(stopped);
            runs.add(stopped);
            await bloc.stream.firstWhere((s) => s.canModifyFileList);

            bloc.add(const FileManagementSelectEntry(pickedEntry));
            await pumpEventQueue();

            verify(
              () => communication.sendCommand(
                const ProgramOpenCommand(controllerPath),
              ),
            ).called(1);
          });
        });

        test(
          'fetches the pick itself in a directory the operator sets',
          () async {
            // A listing is the operator's to set unless it says otherwise.
            when(source.list).thenAnswer(
              (_) async => const ProgramDirectoryListing(
                root: root,
                entries: [pickedEntry],
              ),
            );
            final bloc = buildWithCommands();
            addTearDown(bloc.close);
            await bloc.stream.firstWhere((s) => s.directoryRoot == root);

            bloc.add(const FileManagementSelectEntry(pickedEntry));
            await bloc.stream.firstWhere(
              (s) => s.selectedFile?.filename == 'panel.ngc',
            );

            verifyNever(() => communication.sendCommand(any()));
          },
        );
      });

      test('fetches and renders a program the controller opened', () async {
        final bloc = build();
        addTearDown(bloc.close);
        // The directory root must be known before stat.file can resolve.
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);

        // The controller reports an open file Rove did not select.
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );

        await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);
        verify(() => source.fetch(projectedEntry)).called(1);
        // The selection names the open program it holds the bytes of, so a
        // run is projected onto it only while that program is open.
        final request =
            verify(() => mockUseCase.selectFile(captureAny())).captured.single
                as SelectFileRequest;
        expect(request.file.controllerPath, controllerPath);
      });

      test(
        're-derives the loaded program on reconnect with no operator action',
        () async {
          final bloc = build();
          addTearDown(bloc.close);
          await bloc.stream.firstWhere((s) => s.directoryRoot == root);

          // Render once from the controller's open file.
          loadedProgram.add(
            const LoadedProgramUpdate(
              path: controllerPath,
              activity: ActivityIdle(),
            ),
          );
          await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

          // Connection drops: the controller-owned listing and selection clear.
          lifecycleController.add(
            SystemLifecycleState(SystemLifecycle.disconnected()),
          );
          await bloc.stream.firstWhere(
            (s) => s.directoryRoot == null && !s.hasSelection,
          );

          // Reconnect: the listing reloads and the next snapshot re-reports the
          // same open file. Rove re-renders the toolpath with no operator action.
          lifecycleController.add(
            SystemLifecycleState(SystemLifecycle.operational()),
          );
          await bloc.stream.firstWhere((s) => s.directoryRoot == root);
          loadedProgram.add(
            const LoadedProgramUpdate(
              path: controllerPath,
              activity: ActivityIdle(),
            ),
          );
          await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

          // Fetched once before the drop and once after the reconnect.
          verify(() => source.fetch(projectedEntry)).called(2);
        },
      );

      test(
        'an unchanged stat.file does not re-fetch Rove\'s own selection',
        () async {
          final bloc = build();
          addTearDown(bloc.close);
          await bloc.stream.firstWhere((s) => s.directoryRoot == root);

          // Operator selects the file in the Explorer; it renders.
          bloc.add(const FileManagementSelectEntry(pickedEntry));
          await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

          // The controller confirms the open with the same path — inert.
          loadedProgram.add(
            const LoadedProgramUpdate(
              path: controllerPath,
              activity: ActivityIdle(),
            ),
          );
          await pumpEventQueue();

          // Only the operator pick fetched; the snapshot did not re-fetch.
          verify(() => source.fetch(pickedEntry)).called(1);
          verifyNever(() => source.fetch(projectedEntry));
        },
      );

      test(
        'a report of no open program keeps the Explorer selection',
        () async {
          final bloc = build();
          addTearDown(bloc.close);
          await bloc.stream.firstWhere((s) => s.directoryRoot == root);
          bloc.add(const FileManagementSelectEntry(pickedEntry));
          await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

          // The controller reports no program open on every snapshot until a
          // run opens the selection, so the operator's pick stands
          // (§spec:program-library).
          loadedProgram.add(
            const LoadedProgramUpdate(path: '', activity: ActivityIdle()),
          );
          await pumpEventQueue();

          expect(bloc.state.selectedFile, panelFile);
          verify(() => source.fetch(pickedEntry)).called(1);
        },
      );

      test(
        're-fetches a program the controller closes and opens again',
        () async {
          final bloc = build();
          addTearDown(bloc.close);
          await bloc.stream.firstWhere((s) => s.directoryRoot == root);
          loadedProgram.add(
            const LoadedProgramUpdate(
              path: controllerPath,
              activity: ActivityIdle(),
            ),
          );
          await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

          // The file may have changed on the controller between the close and
          // the reopen, so the reopen fetches it again.
          loadedProgram.add(
            const LoadedProgramUpdate(path: '', activity: ActivityIdle()),
          );
          await pumpEventQueue();
          loadedProgram.add(
            const LoadedProgramUpdate(
              path: controllerPath,
              activity: ActivityIdle(),
            ),
          );
          await pumpEventQueue();

          verify(() => source.fetch(projectedEntry)).called(2);
        },
      );

      test('skips a stat.file outside the program directory root', () async {
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);

        // A file outside nc_files is not fetchable through the browse seam.
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: '/tmp/scratch.ngc',
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        verifyNever(() => source.fetch(any()));
        expect(bloc.state.hasSelection, isFalse);
      });

      test('rejects a traversing stat.file that escapes nc_files', () async {
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);

        // The path comes from the controller's status frame; a crafted `..`
        // prefix-matches the root but must not traverse out of nc_files — it
        // would normalize the fetch URL out of the /files/ namespace.
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: '$root/../../etc/passwd',
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        verifyNever(() => source.fetch(any()));
        expect(bloc.state.hasSelection, isFalse);
      });

      /// @spec §spec:derived-state — every link loss forgets the rendered
      /// program, whoever owns the directory.
      test('re-fetches the open program after a reconnect to an operator-'
          'set directory', () async {
        when(source.list).thenAnswer(
          (_) async =>
              const ProgramDirectoryListing(root: root, entries: [pickedEntry]),
        );
        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await bloc.stream.firstWhere((s) => s.selectedFile == panelFile);

        link.emit(const CncDisconnected());
        lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.disconnected()),
        );
        await pumpEventQueue();
        link.emit(_connected);
        lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.operational()),
        );
        await pumpEventQueue();
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        verify(() => source.fetch(projectedEntry)).called(2);
      });

      test('does not re-fetch a persistently un-fetchable program', () async {
        // The controller re-reports stat.file on every multi-Hz snapshot. A
        // path that resolves but cannot be fetched (removed file, checksum
        // mismatch) must be attempted once, not on every tick.
        when(
          () => source.fetch(projectedEntry),
        ).thenThrow(const ProgramDirectoryException('gone'));

        final bloc = build();
        addTearDown(bloc.close);
        await bloc.stream.firstWhere((s) => s.directoryRoot == root);

        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();
        loadedProgram.add(
          const LoadedProgramUpdate(
            path: controllerPath,
            activity: ActivityIdle(),
          ),
        );
        await pumpEventQueue();

        verify(() => source.fetch(projectedEntry)).called(1);
      });
    },
  );

  group('FileManagementState modalSnapshots', () {
    // The overlay keys its rebuild on the snapshots' identity
    // (§spec:widget-rebuild-scope), and copying them on every state change
    // costs work that scales with program size.
    test('keeps its identity across copyWith', () {
      final state = FileManagementState(
        modalSnapshots: GCodeModalStateTracker.buildSnapshots([
          'G0 X0',
          'G1 Y10',
        ]),
      );

      final copied = state.copyWith(isLoading: true, canModifyFileList: false);

      expect(copied.modalSnapshots, same(state.modalSnapshots));
    });

    test('is unmodifiable and detached from its source', () {
      final source = GCodeModalStateTracker.buildSnapshots(['G0 X0']);
      final state = FileManagementState(modalSnapshots: source);

      source.add(source.first);
      expect(state.modalSnapshots, hasLength(1));
      expect(
        () => state.modalSnapshots.add(source.first),
        throwsUnsupportedError,
      );
    });
  });
}
