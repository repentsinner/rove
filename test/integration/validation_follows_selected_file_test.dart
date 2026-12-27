import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/file_repository_impl.dart';
import 'package:rove_infrastructure/src/repositories/gcode_processor_repository_impl.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart' show indexLineErrors;

import '../utils/test_mocks.dart';

const _travel = 200.0;

/// Reaches X-250, outside [_travel]: a blocking envelope finding an
/// override lifts.
const _outsideEnvelope = 'G90 G21\nG1 X-250 Y-10 Z-5 F100';

/// Stays inside [_travel].
const _insideEnvelope = 'G90 G21\nG1 X-10 Y-10 Z-5 F100';

/// Holds no G-code operation, so it cannot be read as a program.
const _unreadable = '(nothing to run)';

final _operational = SystemLifecycleState(
  SystemLifecycleOperational(
    capabilities: const {MachineCapability.canRunProgram},
  ),
);

/// Records the program each start hands it, so a test reads which program
/// a start would have streamed. It refuses the run unless [accepts] is set,
/// and then plans a sender-paced run of the program's lines.
class _RecordingRunner implements ProgramRunner {
  final List<GCodeFile> started = [];
  bool accepts = false;

  @override
  Future<Result<ProgramRunPlan, ProgramError>> start(GCodeFile file) async {
    started.add(file);
    if (!accepts) {
      return const Result.failure(
        ProgramError(type: .executionFailed, message: 'recorded'),
      );
    }
    final lines = file.content.split('\n');
    _status = const RunRunning();
    return Result.success(
      ProgramRunPlan(
        program: file,
        totalCommands: lines.length,
        progress: const Stream.empty(),
        programLines: lines,
        commandToMotionIndex: const {},
        totalMotionCommands: 0,
        reportedLines: const ReportedLines.ofFile(),
      ),
    );
  }

  // A sender's run is running as its start returns, and the tests here
  // end there.
  RunStatus _status = const RunNotRunning();

  @override
  RunStatus get status => _status;

  @override
  Stream<RunStatus> get statusChanges => const Stream.empty();

  @override
  ProgramRunPlan? get plan => null;

  @override
  void observeMachine({
    required SafetyState safety,
    required ActivityState activity,
  }) {}

  @override
  void runEnded() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The real file repository, with a hold a test can place on the next
/// selection: the selection is made, and the call returns once the hold is
/// released.
class _HeldFileRepository extends FileRepositoryImpl {
  Completer<void>? hold;

  @override
  Future<bool> selectFile(GCodeFile file) async {
    final selected = await super.selectFile(file);
    final held = hold;
    hold = null;
    if (held != null) await held.future;
    return selected;
  }
}

/// The validation verdict and its override follow the selected program
/// (§spec:pre-run-validation, §spec:derived-state). The file repository,
/// the processor, the file and execution use cases, the validation cubit,
/// the execution bloc, the configuration cubit, and the task repository are
/// the real components. The lifecycle is a stand-in that reports an
/// operational machine.
void main() {
  late _HeldFileRepository files;

  /// Replaces the parser of the processor, for a test of a parser that
  /// throws. Null parses with the real parser.
  GCodePath Function(String content)? parseOverride;

  /// Holds each parse until it completes, or null while each ends at once.
  Completer<void>? parseHold;
  late GCodeProcessor processor;
  late FileManagementUseCase fileUseCase;
  late UserTasksRepositoryImpl tasks;
  late MachineConfigurationCubit configuration;
  late PreRunValidationGate gate;
  late ProgramRunBloc bloc;
  late PreRunValidationCubit validation;
  late _RecordingRunner runner;
  late MockMachineCoordinatesCubit coordinates;

  setUpAll(() {
    registerFallbackValue(MessageOrigin.system);
    registerFallbackValue(const ProgramDirectoryEntry(path: '', size: 0));
  });

  setUp(() {
    files = _HeldFileRepository();
    parseOverride = null;
    parseHold = null;
    processor = GCodeProcessor(
      parse: (content, distance, units) async {
        await parseHold?.future;
        return parseOverride?.call(content) ??
            GCodeParser(
              startDistanceMode: distance,
              startUnits: units,
            ).parseString(content);
      },
    );
    fileUseCase = FileManagementUseCase(
      fileRepository: files,
      gCodeProcessorRepository: GCodeProcessorRepositoryImpl(processor),
    );
    tasks = UserTasksRepositoryImpl();
    runner = _RecordingRunner();

    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(_operational);
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

    final distributor = MockMachineMessageDistributor();
    when(
      () => distributor.configurationUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.configurationSettingUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.interpreterReadLineUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.errorUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.loadedProgramUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => const Stream.empty());
    configuration = MachineConfigurationCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );
    configuration.updateConfiguration(
      MachineConfiguration(
        settings: {
          for (final index in [130, 131, 132])
            index: ConfigurationEntry(index: index, value: '$_travel'),
        },
      ),
    );

    final communication = MockCommunicationRepository();
    when(
      communication.getConnectionBackend,
    ).thenAnswer((_) async => ControllerBackend.grblHal);
    when(() => communication.controllerStartCount).thenReturn(0);

    final performance = MockMachinePerformanceCubit();
    when(() => performance.state).thenReturn(const MachinePerformanceInitial());
    when(() => performance.stream).thenAnswer((_) => const Stream.empty());
    final metadata = MockAlarmErrorMetadataCubit();
    when(() => metadata.state).thenReturn(const AlarmErrorMetadataInitial());

    coordinates = MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(const MachineCoordinatesInitial());
    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());

    gate = PreRunValidationGate();
    bloc = ProgramRunBloc(
      programExecutionUseCase: ProgramExecutionUseCase(
        communicationRepository: communication,
        fileRepository: files,
        runners: {ProgramPacing.sender: runner},
      ),
      userTasksRepository: tasks,
      eventJournal: EventJournal(),
      machinePerformanceCubit: performance,
      systemLifecycleCubit: lifecycle,
      alarmErrorMetadataCubit: metadata,
      machineConfigurationCubit: configuration,
      jogActivity: JogActivity(
        GrblOriginRouter(
          openLinkGeneration: () =>
              FakeConnectionStateProvider.opened().openLinkGeneration,
        ),
      ),
      preRunValidationGate: gate,
      machineCoordinatesCubit: coordinates,
    );
    validation = PreRunValidationCubit(
      gCodeProcessingService: processor,
      systemLifecycleCubit: lifecycle,
      machineConfigCubit: configuration,
      machineCoordinatesCubit: coordinates,
      programRunBloc: bloc,
      envelopeChecker: EnvelopeViolationChecker(),
      userTasksRepository: tasks,
      preRunValidationGate: gate,
    );
  });

  tearDown(() async {
    await validation.close();
    await bloc.close();
    await configuration.close();
    processor.dispose();
    files.dispose();
    tasks.dispose();
  });

  GCodeFile program(String name, String content) => GCodeFile.fromContent(
    filename: name,
    content: content,
    path: '/programs/$name',
  );

  Future<void> select(GCodeFile file) async {
    await fileUseCase.selectFile(SelectFileRequest(file: file));
    await pumpEventQueue();
  }

  /// Requests a start and returns the program it handed the runner, or
  /// null when the start was refused.
  Future<GCodeFile?> start() async {
    final before = runner.started.length;
    bloc.add(const ProgramRunStartRequested());
    await pumpEventQueue();
    return runner.started.length > before ? runner.started.last : null;
  }

  UserTask? task(String id) {
    for (final task in tasks.getCurrentUserTasks()) {
      if (task.id == id) return task;
    }
    return null;
  }

  final a = program('a.ngc', _outsideEnvelope);
  final b = program('b.ngc', _insideEnvelope);
  final unreadable = program('b.ngc', _unreadable);

  group('an override on one program', () {
    setUp(() async {
      await select(a);
      validation.setOverride(true);
      await pumpEventQueue();
    });

    test('lets that program start', () async {
      expect(validation.state.overridden, isTrue);
      expect(await start(), a);
    });

    test('does not start another program the repository holds selected '
        'before it is read', () async {
      await files.selectFile(b);

      expect(await start(), isNull);
    });

    test('does not start a program that could not be read', () async {
      await select(unreadable);

      expect(validation.state.overridden, isFalse);
      expect(validation.state.hasBlockingErrors, isFalse);
      expect(await start(), isNull);
      final unreadableTask = task(UserTaskIds.validationProgramUnreadable);
      expect(unreadableTask, isNotNull);
      expect(unreadableTask!.dismissible, isFalse);
    });

    test('is gone when the same path is read again with other '
        'bytes', () async {
      final edited = a.copyWith(content: '$_outsideEnvelope\nG0 X0');

      await select(edited);

      expect(validation.state.hasBlockingErrors, isTrue);
      expect(validation.state.overridden, isFalse);
      expect(await start(), isNull);
    });
  });

  test('reading a new program clears the previous verdict at '
      'once', () async {
    await select(a);
    final seen = <PreRunValidationState>[];
    final sub = validation.stream.listen(seen.add);

    await select(b);
    await sub.cancel();

    expect(seen.first, isA<PreRunValidationReading>());
    expect(validation.state.program, b);
  });

  test('of two selections in flight, the newer is validated and '
      'started', () async {
    final first = fileUseCase.selectFile(SelectFileRequest(file: a));
    final second = fileUseCase.selectFile(SelectFileRequest(file: b));
    await Future.wait([first, second]);
    await pumpEventQueue();

    expect(processor.currentFile, b);
    expect(validation.state.program, b);
    expect(validation.state.hasBlockingErrors, isFalse);
    expect(await start(), b);
  });

  /// A file bloc whose directory source answers each fetch with the
  /// completer [fetches] holds for the entry.
  FileManagementBloc fileBlocFetching(
    Map<ProgramDirectoryEntry, Completer<GCodeFile>> fetches,
  ) {
    final source = MockProgramDirectorySource();
    when(
      source.list,
    ).thenAnswer((_) async => const ProgramDirectoryListing(root: '/programs'));
    when(
      () => source.fetch(any()),
    ).thenAnswer((call) => fetches[call.positionalArguments.first]!.future);
    final profiles = MockProfileRepository();
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream.empty());
    final fileBloc = FileManagementBloc(
      programDirectorySource: source,
      fileManagementUseCase: fileUseCase,
      userTasksRepository: tasks,
      eventJournal: EventJournal(),
      profileRepository: profiles,
      link: FakeConnectionStateProvider.opened(),
    );
    addTearDown(fileBloc.close);
    return fileBloc;
  }

  final entryA = ProgramDirectoryEntry(path: a.filename, size: 0);
  final entryB = ProgramDirectoryEntry(path: b.filename, size: 0);

  test('a fetch that completes after a newer selection does not select '
      'its program', () async {
    final fetches = {
      entryA: Completer<GCodeFile>(),
      entryB: Completer<GCodeFile>(),
    };
    final fileBloc = fileBlocFetching(fetches);
    await pumpEventQueue();

    fileBloc.add(FileManagementSelectEntry(entryA));
    await pumpEventQueue();
    fileBloc.add(FileManagementSelectEntry(entryB));
    await pumpEventQueue();
    fetches[entryB]!.complete(b);
    await pumpEventQueue();
    fetches[entryA]!.complete(a);
    await pumpEventQueue();

    expect(files.selectedFile, b);
    expect(fileBloc.state.selectedFile, b);
    expect(validation.state.program, b);
    expect(await start(), b);
  });

  test('a running program is the one its verdict names, so the overlay '
      'marks its findings', () async {
    final fetches = {entryA: Completer<GCodeFile>()};
    final fileBloc = fileBlocFetching(fetches);
    final hints = InlayHintSettingsCubit();
    addTearDown(hints.close);
    final overlay = GCodeOverlayViewCubit(
      fileManagementBloc: fileBloc,
      programRunBloc: bloc,
      inlayHintSettingsCubit: hints,
    );
    addTearDown(overlay.close);
    await pumpEventQueue();

    fileBloc.add(FileManagementSelectEntry(entryA));
    await pumpEventQueue();
    fetches[entryA]!.complete(a);
    await pumpEventQueue();
    validation.setOverride(true);
    await pumpEventQueue();
    runner.accepts = true;
    bloc.add(const ProgramRunStartRequested());
    await pumpEventQueue();

    final verdict = validation.state as PreRunValidationCompleted;
    expect(bloc.state, isA<ProgramRunning>());
    expect(verdict.report.hasBlockingErrors, isTrue);
    // Identity, because the overlay keys its error index by identity: a
    // start path that copied the program would leave the run unmarked.
    expect(overlay.state.program, same(verdict.program));
    expect(
      indexLineErrors(
        report: verdict.report,
        validated: verdict.program,
        shown: overlay.state.program,
      ),
      isNotEmpty,
    );
  });

  test('a fetch that completes after the link is lost selects '
      'nothing', () async {
    final fetches = {entryA: Completer<GCodeFile>()};
    final fileBloc = fileBlocFetching(fetches);
    await pumpEventQueue();

    fileBloc.add(FileManagementSelectEntry(entryA));
    await pumpEventQueue();
    fileBloc.add(const FileManagementConnectionLost());
    await pumpEventQueue();
    fetches[entryA]!.complete(a);
    await pumpEventQueue();

    expect(files.selectedFile, isNull);
    expect(fileBloc.state.selectedFile, isNull);
    expect(processor.currentFile, isNull);
  });

  test('a selection made while an older one is still being committed '
      'is the one processed, validated and started', () async {
    final hold = Completer<void>();
    files.hold = hold;
    final older = fileUseCase.selectFile(SelectFileRequest(file: a));
    await pumpEventQueue();

    await fileUseCase.selectFile(SelectFileRequest(file: b));
    hold.complete();
    await pumpEventQueue();
    await older;
    await pumpEventQueue();

    expect(files.selectedFile, b);
    expect(processor.currentFile, b);
    expect(validation.state.program, b);
    expect(await start(), b);
  });

  test('a selection made while an older one is still being parsed '
      'supersedes it', () async {
    final hold = Completer<void>();
    parseHold = hold;
    final older = fileUseCase.selectFile(SelectFileRequest(file: a));
    await pumpEventQueue();
    parseHold = null;

    await fileUseCase.selectFile(SelectFileRequest(file: b));
    hold.complete();
    final result = await older;
    await pumpEventQueue();

    expect(result.value, isA<SelectFileSuperseded>());
    expect(processor.currentFile, b);
    expect(validation.state.program, b);
    expect(await start(), b);
  });

  test('a parser that throws an error leaves the program unreadable', () async {
    parseOverride = (_) => throw StateError('parser fault');

    await select(b);

    expect(processor.isProcessing, isFalse);
    expect(validation.state, isA<PreRunValidationUnreadable>());
    expect(task(UserTaskIds.validationProgramUnreadable), isNotNull);
    expect(await start(), isNull);
  });

  test('a program that could not be read, read again cleanly, '
      'starts', () async {
    await select(unreadable);
    expect(await start(), isNull);

    await select(b);

    expect(task(UserTaskIds.validationProgramUnreadable), isNull);
    expect(await start(), b);
  });

  test('a start that reads a work offset the verdict was not computed for '
      'is refused', () async {
    await select(b);
    expect(validation.state.hasBlockingErrors, isFalse);

    // The coordinates cubit holds an offset that puts the program outside
    // the travel, and its notification has not reached the validation.
    when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: null,
        machinePosition: null,
        workCoordinateOffsets: Point.xyz(-_travel, 0, 0),
      ),
    );

    expect(await start(), isNull);
  });
}
