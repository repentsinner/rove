import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

// ── Mocks ────────────────────────────────────────────────────────────

/// The profile repository as guidance reads it: the profiles and the
/// active profile it holds, and the emissions that say they changed.
class MockProfileRepository extends Mock implements ProfileRepository {
  final _profiles = StreamController<List<MachineProfile>>.broadcast();
  final _activeProfile = StreamController<MachineProfile?>.broadcast();

  @override
  Stream<List<MachineProfile>> get profilesStream => _profiles.stream;

  @override
  Stream<MachineProfile?> get activeProfileStream => _activeProfile.stream;

  /// Holds [profiles] with [active] as the active profile.
  void hold(List<MachineProfile> profiles, MachineProfile? active) {
    when(() => this.profiles).thenReturn(profiles);
    when(() => activeProfile).thenReturn(active);
  }

  /// Holds [profiles] and [active], and emits that they changed.
  void change(List<MachineProfile> profiles, MachineProfile? active) {
    hold(profiles, active);
    _profiles.add(profiles);
    _activeProfile.add(active);
  }

  Future<void> dispose() async {
    await _profiles.close();
    await _activeProfile.close();
  }
}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {
  final _controller = StreamController<SystemLifecycleState>.broadcast();

  @override
  Stream<SystemLifecycleState> get stream => _controller.stream;

  void emitState(SystemLifecycleState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockFileManagementBloc extends Mock implements FileManagementBloc {
  final _controller = StreamController<FileManagementState>.broadcast();

  @override
  Stream<FileManagementState> get stream => _controller.stream;

  void emitState(FileManagementState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockPreRunValidationCubit extends Mock implements PreRunValidationCubit {
  final _controller = StreamController<PreRunValidationState>.broadcast();

  @override
  Stream<PreRunValidationState> get stream => _controller.stream;

  void emitState(PreRunValidationState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

/// The program [seedReadyExceptValidation] selects.
final _selected = GCodeFile(filename: 'test.gcode', content: 'G0 X0');

class FakeMachineProfile {
  static MachineProfile create({
    String id = 'test-id',
    String name = 'Test CNC',
    String controllerAddress = 'ws://192.168.1.100:81',
  }) {
    return MachineProfile(
      id: id,
      name: name,
      controllerAddress: controllerAddress,
    );
  }
}

// ── Tests ────────────────────────────────────────────────────────────

void main() {
  setUpAll(() {
    registerFallbackValue(<UserTask>[]);
  });
  late MockProfileRepository profileRepo;
  late MockSystemLifecycleCubit lifecycleCubit;
  late MockFileManagementBloc fileBloc;
  late MockPreRunValidationCubit validationCubit;
  late MockUserTasksRepository userTasksRepo;

  setUp(() {
    profileRepo = MockProfileRepository();
    lifecycleCubit = MockSystemLifecycleCubit();
    fileBloc = MockFileManagementBloc();
    validationCubit = MockPreRunValidationCubit();
    userTasksRepo = MockUserTasksRepository();

    // Default initial states
    profileRepo.hold(const [], null);
    when(
      () => lifecycleCubit.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
    when(() => fileBloc.state).thenReturn(FileManagementState());
    // Idle validation is clean — does not hold the ladder below Ready.
    when(
      () => validationCubit.state,
    ).thenReturn(PreRunValidationIdle(program: _selected));
  });

  tearDown(() async {
    await profileRepo.dispose();
    await lifecycleCubit.dispose();
    await fileBloc.dispose();
    await validationCubit.dispose();
  });

  /// The guidance tasks the cubit last handed to the repository.
  List<UserTask> handedOver() => List.of(
    verify(
          () => userTasksRepo.replaceConditionTasks(
            .guidance,
            captureAny(),
            session: any(named: 'session'),
          ),
        ).captured.last
        as Iterable<UserTask>,
  );

  GuidanceCubit createCubit() {
    return GuidanceCubit(
      profileRepository: profileRepo,
      systemLifecycleCubit: lifecycleCubit,
      fileManagementBloc: fileBloc,
      preRunValidationCubit: validationCubit,
      userTasksRepository: userTasksRepo,
    );
  }

  /// All non-validation preconditions satisfied: active profile, operational
  /// machine, file selected. Validation state then decides Ready vs held.
  void seedReadyExceptValidation() {
    profileRepo.hold([
      FakeMachineProfile.create(),
    ], FakeMachineProfile.create());
    when(() => lifecycleCubit.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canRunProgram},
        ),
      ),
    );
    when(() => fileBloc.state).thenReturn(
      FileManagementState(
        entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
        selectedFile: _selected,
      ),
    );
  }

  group('GuidanceCubit', () {
    /// @spec §spec:derived-state — the ladder reads one selection: the
    /// program the file state shows is the program the verdict must cover
    test('the verdict is judged against the program the file state '
        'shows', () {
      seedReadyExceptValidation();
      final shown = GCodeFile(filename: 'shown.gcode', content: 'G0 X1');
      when(() => fileBloc.state).thenReturn(
        FileManagementState(
          entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
          selectedFile: shown,
        ),
      );
      when(
        () => validationCubit.state,
      ).thenReturn(PreRunValidationIdle(program: shown));

      final cubit = createCubit();
      addTearDown(cubit.close);

      expect(cubit.state, isA<GuidanceReady>());
    });

    group('profile preconditions (rungs 1-2)', () {
      test('emits NeedsProfile before the profiles load', () {
        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsProfile>());

        cubit.close();
      });

      test('emits NeedsProfile when the repository holds none', () {
        profileRepo.hold(const [], null);

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsProfile>());

        cubit.close();
      });

      test('emits NeedsActiveProfile when profiles exist but none active', () {
        profileRepo.hold([FakeMachineProfile.create()], null);

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsActiveProfile>());

        cubit.close();
      });

      test('transitions from NeedsProfile to NeedsActiveProfile', () async {
        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceNeedsProfile>());

        profileRepo.change([FakeMachineProfile.create()], null);

        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceNeedsActiveProfile>());

        await cubit.close();
      });
    });

    group('connection preconditions (rungs 3-4)', () {
      test('emits NeedsConnection when disconnected with active profile', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsConnection>());

        cubit.close();
      });

      test('emits Initializing when connecting', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.connecting(),
            profileName: 'Test CNC',
          ),
        );

        final cubit = createCubit();

        expect(
          cubit.state,
          isA<GuidanceInitializing>().having(
            (s) => s.isConnecting,
            'isConnecting',
            true,
          ),
        );

        cubit.close();
      });

      test('emits Initializing when initializing', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.initializing(),
            profileName: 'Test CNC',
          ),
        );

        final cubit = createCubit();

        expect(
          cubit.state,
          isA<GuidanceInitializing>().having(
            (s) => s.isConnecting,
            'isConnecting',
            false,
          ),
        );

        cubit.close();
      });
    });

    group('machine state preconditions (rungs 5-7)', () {
      test('emits NeedsAlarmRecovery when machine is alarmed', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyAlarm(code: 11),
            ),
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsAlarmRecovery>());
        final state = cubit.state as GuidanceNeedsAlarmRecovery;
        expect(state.alarmCode, 11);

        cubit.close();
      });

      test('emits NeedsHoming when machine is homing', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityHoming()),
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsHoming>());

        cubit.close();
      });

      test('running program emits ActiveJob (terminal rung)', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityExecuting(
                context: ExecutionContext.program,
              ),
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();

        // Running a job is the terminal rung — all preconditions passed.
        expect(cubit.state, isA<GuidanceActiveJob>());

        cubit.close();
      });

      test('featureActive (jogging) blocks with WaitingForIdle', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityJogging()),
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceWaitingForIdle>());

        cubit.close();
      });

      test('hold during program emits ActiveJob', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityHolding(phase: HoldPhase.complete),
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceActiveJob>());

        cubit.close();
      });

      test('tool change emits ActiveJob', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityToolChanging(),
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceActiveJob>());

        cubit.close();
      });

      test('emits WaitingForIdle when machine is in restricted state', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyDoor(substate: DoorSubstate.holding),
            ),
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceWaitingForIdle>());

        cubit.close();
      });
    });

    group('file preconditions (rungs 8-9)', () {
      test('emits NeedsFile when idle but no files loaded', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(FileManagementState());

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsFile>());

        cubit.close();
      });

      test('emits NeedsFileSelection when files loaded but none selected', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceNeedsFileSelection>());

        cubit.close();
      });
    });

    group('ready state', () {
      test('emits Ready when all preconditions satisfied', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceReady>());

        cubit.close();
      });

      test('stops short of Ready while the controller owes its '
          'configuration', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {MachineCapability.canRunProgram},
            ),
            initializationOwed: true,
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceLoadingSettings>());
        cubit.close();
      });
    });

    group('validation gate (§spec:guidance)', () {
      final blockingReport = ValidationReport(
        errors: const [
          ValidationError(
            lineIndex: 18,
            commandText: 'M6 T2',
            errorCode: -1,
            description: 'Requested tool 2 not found in the tool table',
            severity: ValidationSeverity.blocking,
            stage: ValidationStage.interpreter,
          ),
        ],
      );

      test('holds at BlockedOnValidation (not Ready) on blocking findings', () {
        seedReadyExceptValidation();
        when(() => validationCubit.state).thenReturn(
          PreRunValidationCompleted(program: _selected, report: blockingReport),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceBlockedOnValidation>());

        cubit.close();
      });

      test('reports no guidance task while blocked on validation', () {
        seedReadyExceptValidation();
        when(() => validationCubit.state).thenReturn(
          PreRunValidationCompleted(program: _selected, report: blockingReport),
        );

        final cubit = createCubit();

        // The independent validation error task owns the surface; guidance
        // emits no task (and certainly not "Ready to Cut").
        expect(handedOver(), isEmpty);

        cubit.close();
      });

      test('holds at Validating (not Ready) while validation runs', () {
        seedReadyExceptValidation();
        when(() => validationCubit.state).thenReturn(
          PreRunValidationRunning(
            program: _selected,
            activeStage: ValidationStage.envelope,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceValidating>());

        cubit.close();
      });

      test('holds at Validating while the selected program is read', () {
        seedReadyExceptValidation();
        when(
          () => validationCubit.state,
        ).thenReturn(const PreRunValidationReading());

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceValidating>());

        cubit.close();
      });

      test('holds at BlockedOnValidation when the verdict is for another '
          'program', () {
        seedReadyExceptValidation();
        when(() => validationCubit.state).thenReturn(
          PreRunValidationCompleted(
            program: GCodeFile(filename: 'other.gcode', content: 'G0 X0'),
            report: ValidationReport.empty,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceBlockedOnValidation>());

        cubit.close();
      });

      test('holds at BlockedOnValidation when the selected program could '
          'not be read', () {
        seedReadyExceptValidation();
        when(
          () => validationCubit.state,
        ).thenReturn(PreRunValidationUnreadable(_selected));

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceBlockedOnValidation>());

        cubit.close();
      });

      test('reaches Ready when validation completes clean', () {
        seedReadyExceptValidation();
        when(() => validationCubit.state).thenReturn(
          PreRunValidationCompleted(
            program: _selected,
            report: ValidationReport.empty,
          ),
        );

        final cubit = createCubit();

        expect(cubit.state, isA<GuidanceReady>());

        cubit.close();
      });

      test(
        'transitions Validating → BlockedOnValidation as result arrives',
        () async {
          seedReadyExceptValidation();
          validationCubit.emitState(
            PreRunValidationRunning(
              program: _selected,
              activeStage: ValidationStage.envelope,
            ),
          );

          final cubit = createCubit();
          expect(cubit.state, isA<GuidanceValidating>());

          validationCubit.emitState(
            PreRunValidationCompleted(
              program: _selected,
              report: blockingReport,
            ),
          );
          await Future<void>.delayed(Duration.zero);

          expect(cubit.state, isA<GuidanceBlockedOnValidation>());

          await cubit.close();
        },
      );
    });

    group('reactive updates', () {
      test('transitions through ladder as inputs change', () async {
        // Start at NeedsProfile
        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceNeedsProfile>());

        // Add profiles → NeedsConnection (disconnected)
        profileRepo.change([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceNeedsConnection>());

        // Connect → NeedsFile (idle, no files)
        lifecycleCubit.emitState(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceNeedsFile>());

        // Load file → NeedsFileSelection
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        fileBloc.emitState(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceNeedsFileSelection>());

        // Select file → Ready
        fileBloc.emitState(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceReady>());

        // Start job → ActiveJob (terminal rung)
        lifecycleCubit.emitState(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityExecuting(
                context: ExecutionContext.program,
              ),
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceActiveJob>());

        await cubit.close();
      });

      test('reverts to higher rung when input regresses', () async {
        // Start with everything satisfied
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceReady>());

        // Machine enters alarm → NeedsAlarmRecovery
        lifecycleCubit.emitState(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyAlarm(code: 1),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<GuidanceNeedsAlarmRecovery>());

        await cubit.close();
      });
    });

    group('UserTask reporting', () {
      test('reports guidance task for active rung', () {
        final cubit = createCubit();

        expect(handedOver().single.id, UserTaskIds.sessionNeedsProfile);

        cubit.close();
      });

      test('reports Ready to Cut task for Ready state', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceReady>());

        final captured = handedOver();
        final task = captured.single;
        expect(task.id, UserTaskIds.sessionReady);
        expect(task.title, 'Ready to Cut');
        expect(
          task.defaultAction.applicationActionId,
          ApplicationActionId.startJob,
        );

        cubit.close();
      });

      test('reported task has correct source', () {
        final cubit = createCubit();

        final captured = handedOver();

        expect(captured, isNotEmpty);
        final task = captured.single;
        expect(task.source, UserTaskSource.guidance);

        cubit.close();
      });
    });

    group('readiness guidance UserTasks', () {
      test('NeedsAlarmRecovery surfaces UserTask with alarm code and '
          'recovery action', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyAlarm(code: 11),
            ),
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceNeedsAlarmRecovery>());

        final captured = handedOver();
        expect(captured, isNotEmpty);
        final task = captured.single;
        expect(task.id, UserTaskIds.sessionNeedsAlarmRecovery);
        expect(task.source, UserTaskSource.guidance);
        expect(task.actions, isNotEmpty);
        // Alarm 11 is homing-required, so the recovery is homing, which
        // goes through the homing workflow and its gate (§spec:homing).
        expect(task.actions, [homeAlarmAction]);
        expect(task.payload, const AlarmPayload(alarmCode: 11));
        expect(task.actions.any((a) => a.command != null), isFalse);

        cubit.close();
      });

      test('NeedsAlarmRecovery with non-homing alarm offers unlock action', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        // Alarm 2 = softLimit → not homing required → unlock
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyAlarm(code: 2),
            ),
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceNeedsAlarmRecovery>());

        final captured = handedOver();
        expect(captured, isNotEmpty);
        final task = captured.single;
        expect(task.id, UserTaskIds.sessionNeedsAlarmRecovery);
        expect(task.actions.any((a) => a.command is UnlockCommand), isTrue);

        cubit.close();
      });

      test('NeedsAlarmRecovery with null alarm code offers both actions', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(safetyState: const SafetyAlarm()),
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceNeedsAlarmRecovery>());

        final captured = handedOver();
        expect(captured, isNotEmpty);
        final task = captured.single;
        expect(task.id, UserTaskIds.sessionNeedsAlarmRecovery);
        expect(task.actions.length, 2);
        expect(task.payload, isNull);

        cubit.close();
      });

      test('NeedsHoming does not surface UserTask (status bar only)', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityHoming()),
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceNeedsHoming>());

        // Homing is non-actionable — no UserTask reported.
        expect(handedOver(), isEmpty);

        cubit.close();
      });

      test('WaitingForIdle (jogging) does not surface UserTask '
          '(status bar only)', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityJogging()),
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceWaitingForIdle>());

        // Feature-active jogging is non-actionable — no UserTask reported.
        expect(handedOver(), isEmpty);

        cubit.close();
      });

      test('ActiveJob does not surface a UserTask', () {
        final file = GCodeFile(filename: 'test.gcode', content: 'G0 X0');
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityExecuting(
                context: ExecutionContext.program,
              ),
            ),
          ),
        );
        when(() => fileBloc.state).thenReturn(
          FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
            selectedFile: file,
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceActiveJob>());

        // Active job is the terminal rung — no UserTask warning.
        expect(handedOver(), isEmpty);

        cubit.close();
      });

      test('WaitingForIdle (restricted/door) does not surface a UserTask', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyDoor(substate: DoorSubstate.holding),
            ),
          ),
        );

        final cubit = createCubit();
        expect(cubit.state, isA<GuidanceWaitingForIdle>());

        // Restricted states don't get a UserTask — they're handled
        // by dedicated machine state cubits (door, sleep, etc.)
        expect(handedOver(), isEmpty);

        cubit.close();
      });
    });

    group('Check mode in operational', () {
      test('emits NeedsFile when in Check mode (featureReady)', () {
        profileRepo.hold([
          FakeMachineProfile.create(),
        ], FakeMachineProfile.create());
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityChecking(),
            ),
          ),
        );

        final cubit = createCubit();

        // Check mode is featureReady, so we proceed to file checks
        expect(cubit.state, isA<GuidanceNeedsFile>());

        cubit.close();
      });
    });
  });
}
