import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  // @spec §spec:guidance — the session readiness ladder decides its rung
  // from the profiles, the lifecycle, the file state and the validation
  // verdict, top to bottom, with no cubit built.
  group('guidanceRung', () {
    final profile = MachineProfile(
      id: 'p',
      name: 'Bench',
      controllerAddress: 'ws://controller.invalid:81',
    );
    final program = GCodeFile(filename: 'part.gcode', content: 'G0 X0');
    final operational = SystemLifecycleState(
      SystemLifecycle.operational(
        capabilities: const {MachineCapability.canRunProgram},
      ),
    );
    final selected = FileManagementState(
      entries: const [ProgramDirectoryEntry(path: 'part.ngc', size: 0)],
      selectedFile: program,
    );

    GuidanceState rung({
      MachineProfile? activeProfile,
      bool hasProfiles = true,
      SystemLifecycleState? lifecycle,
      FileManagementState? files,
      PreRunValidationState? validation,
    }) => guidanceRung(
      activeProfile: activeProfile,
      hasProfiles: hasProfiles,
      lifecycleState: lifecycle ?? operational,
      files: files ?? selected,
      validation: validation ?? PreRunValidationIdle(program: program),
    );

    test('asks for a profile when none exists', () {
      expect(rung(hasProfiles: false), const GuidanceNeedsProfile());
    });

    test('asks to pick a profile when some exist but none is active', () {
      expect(rung(), const GuidanceNeedsActiveProfile());
    });

    test('asks to connect while disconnected', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(SystemLifecycle.disconnected()),
        ),
        const GuidanceNeedsConnection(profileName: 'Bench'),
      );
    });

    test('asks for alarm recovery while the controller is in alarm', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(safetyState: const SafetyAlarm()),
          ),
        ),
        isA<GuidanceNeedsAlarmRecovery>(),
      );
    });

    test('asks for a file when the library is empty', () {
      expect(
        rung(activeProfile: profile, files: FileManagementState()),
        const GuidanceNeedsFile(),
      );
    });

    test('holds below ready while validation runs', () {
      expect(
        rung(
          activeProfile: profile,
          validation: PreRunValidationRunning(
            program: program,
            activeStage: ValidationStage.envelope,
          ),
        ),
        const GuidanceValidating(),
      );
    });

    test('blocks on a verdict for another program', () {
      expect(
        rung(
          activeProfile: profile,
          validation: PreRunValidationIdle(
            program: GCodeFile(filename: 'other.gcode', content: 'G0 X1'),
          ),
        ),
        const GuidanceBlockedOnValidation(),
      );
    });

    test('reports the active job while a program runs', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityExecuting(
                context: ExecutionContext.program,
              ),
            ),
          ),
        ),
        const GuidanceActiveJob(),
      );
    });

    test('reports the handshake while connecting', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(SystemLifecycle.connecting()),
        ),
        const GuidanceInitializing(profileName: 'Bench', isConnecting: true),
      );
    });

    test('reports initialization while initializing', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(SystemLifecycle.initializing()),
        ),
        const GuidanceInitializing(profileName: 'Bench'),
      );
    });

    test('waits for homing while the machine homes', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityHoming()),
          ),
        ),
        const GuidanceNeedsHoming(),
      );
    });

    test('waits for idle while a jog drives the machine', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityJogging()),
          ),
        ),
        const GuidanceWaitingForIdle(isFeatureActive: true),
      );
    });

    test('waits for idle while the door restricts the machine', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyDoor(substate: DoorSubstate.holding),
            ),
          ),
        ),
        const GuidanceWaitingForIdle(),
      );
    });

    test('asks for a selection when files are listed and none is '
        'selected', () {
      expect(
        rung(
          activeProfile: profile,
          files: FileManagementState(
            entries: const [ProgramDirectoryEntry(path: 'part.ngc', size: 0)],
          ),
        ),
        const GuidanceNeedsFileSelection(),
      );
    });

    test('holds below ready while the selected program is read', () {
      expect(
        rung(
          activeProfile: profile,
          validation: const PreRunValidationReading(),
        ),
        const GuidanceValidating(),
      );
    });

    test('reports the active job while a program holds', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityHolding(phase: HoldPhase.complete),
            ),
          ),
        ),
        const GuidanceActiveJob(),
      );
    });

    test('reports the active job during a tool change', () {
      expect(
        rung(
          activeProfile: profile,
          lifecycle: SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityToolChanging(),
            ),
          ),
        ),
        const GuidanceActiveJob(),
      );
    });

    test('is ready when every precondition holds', () {
      expect(rung(activeProfile: profile), const GuidanceReady());
    });
  });
}
