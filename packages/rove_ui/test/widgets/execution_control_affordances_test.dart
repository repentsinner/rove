import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/execution_control_affordances.dart';

/// The run capabilities a controller offers while it can pause, resume
/// and abort.
const _offered = {
  MachineCapability.canPause,
  MachineCapability.canResume,
  MachineCapability.canAbort,
};

/// The controls with the controller offering [capabilities], every run
/// capability unless a test withholds one.
ExecutionControlAffordances resolve({
  required ActivityState? activity,
  required ProgramExecutionState exec,
  Set<MachineCapability> capabilities = _offered,
}) => resolveExecutionControls(
  activity: activity,
  exec: exec,
  capabilities: capabilities,
);

void main() {
  final file = GCodeFile(filename: 'test.nc', content: 'G0 X0\n');
  ProgramExecutionAborting aborting() => ProgramExecutionAborting(
    programFile: file,
    startTime: DateTime(2026),
    controllerMessage: 'Requested tool 2 not found in the tool table',
  );

  group('resolveExecutionControls (§spec:program-execution)', () {
    test('executing motion → feed-hold + stop, running mode', () {
      final a = resolve(
        activity: const ActivityExecuting(context: ExecutionContext.program),
        exec: const ProgramExecutionIdle(),
      );
      expect(a.mode, RunControlMode.running);
      expect(a.canFeedHold, isTrue);
      expect(a.canStop, isTrue);
    });

    test('holding a run → resume + stop', () {
      final a = resolve(
        activity: const ActivityHolding(phase: HoldPhase.complete),
        exec: ProgramExecutionPaused(
          programFile: file,
          totalCommands: 1,
          commandsSent: 1,
          commandsAcknowledged: 0,
          startTime: DateTime(2026),
        ),
      );
      expect(a.mode, RunControlMode.resume);
      expect(a.canResume, isTrue);
      expect(a.canStop, isTrue);
      expect(a.canFeedHold, isFalse);
    });

    test('holding motion no run tracks → resume names the controller', () {
      // The hold belongs to motion Rove did not start, or to a run whose
      // link closed, so Resume says it acts on the controller.
      final a = resolve(
        activity: const ActivityHolding(phase: HoldPhase.complete),
        exec: const ProgramExecutionIdle(),
      );
      expect(a.mode, RunControlMode.resumeController);
      expect(a.canResume, isTrue);
      expect(a.canStop, isTrue);
      expect(a.canFeedHold, isFalse);
    });

    // The controls follow the execution policy (§spec:program-execution
    // "Run Control Routing"): Stop is offered exactly when a Stop would be
    // sent, and Resume exactly when a Resume would.
    group('agree with the policy', () {
      ProgramExecutionRunning running() => ProgramExecutionRunning(
        programFile: file,
        totalCommands: 1,
        commandsSent: 1,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
      );
      ProgramExecutionPaused paused() => ProgramExecutionPaused(
        programFile: file,
        totalCommands: 1,
        commandsSent: 1,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
      );
      final stopping = ProgramExecutionStopping(
        programFile: file,
        stopTime: DateTime(2026),
      );

      test('a run in progress offers Stop whatever the controller last '
          'reported', () {
        for (final exec in [running(), paused(), aborting()]) {
          for (final activity in const <ActivityState?>[
            ActivityIdle(),
            ActivityJogging(),
            null,
          ]) {
            expect(
              resolve(activity: activity, exec: exec).canStop,
              isTrue,
              reason: '${exec.runtimeType}, $activity',
            );
          }
        }
      });

      test('a stop in flight offers neither Stop nor Resume', () {
        for (final activity in const <ActivityState>[
          ActivityExecuting(context: ExecutionContext.program),
          ActivityHolding(phase: HoldPhase.complete),
        ]) {
          final a = resolve(activity: activity, exec: stopping);
          expect(a.canStop, isFalse, reason: '$activity');
          expect(a.canResume, isFalse, reason: '$activity');
          expect(a.mode, RunControlMode.stopping);
        }
      });

      test('an unconfirmed stop offers Stop again and no Resume', () {
        final a = resolve(
          activity: const ActivityHolding(phase: HoldPhase.complete),
          exec: ProgramExecutionStopped(
            programFile: file,
            elapsedTime: Duration.zero,
            confirmed: false,
          ),
        );
        expect(a.canStop, isTrue);
        expect(a.canResume, isFalse);
      });
    });

    test('a hold still decelerating → stop only, no resume yet', () {
      // grblHAL ignores a cycle start until the hold completes, so a
      // Resume offered then would do nothing.
      final a = resolve(
        activity: const ActivityHolding(phase: HoldPhase.decelerating),
        exec: const ProgramExecutionIdle(),
      );
      expect(a.mode, RunControlMode.running);
      expect(a.canResume, isFalse);
      expect(a.canStop, isTrue);
      expect(a.canFeedHold, isFalse);
    });

    test(
      'interpreter abort while motion still executing keeps feed-hold + stop',
      () {
        // The whole point: the program FSM is Aborting, but motion is still
        // draining (Executing), so the controls follow motion, not the FSM.
        final a = resolve(
          activity: const ActivityExecuting(context: ExecutionContext.program),
          exec: aborting(),
        );
        expect(a.mode, RunControlMode.running);
        expect(a.canFeedHold, isTrue);
        expect(a.canStop, isTrue);
      },
    );

    test('abort drained to idle → no motion controls, reset offered', () {
      final a = resolve(
        activity: const ActivityIdle(),
        exec: ProgramExecutionError(
          programFile: file,
          startTime: DateTime(2026),
        ),
      );
      expect(a.canFeedHold, isFalse);
      expect(a.canStop, isFalse);
      expect(a.mode, RunControlMode.start);
    });

    test('tool change → confirm mode, stoppable', () {
      final a = resolve(
        activity: const ActivityToolChanging(),
        exec: const ProgramExecutionIdle(),
      );
      expect(a.mode, RunControlMode.toolChange);
      expect(a.canStop, isTrue);
    });

    test('waiting → stoppable, running mode', () {
      final a = resolve(
        activity: const ActivityWaiting(waitReason: WaitReason.io),
        exec: const ProgramExecutionIdle(),
      );
      expect(a.mode, RunControlMode.running);
      expect(a.canStop, isTrue);
    });

    /// @spec §spec:capability-provenance — each control takes its enabled
    /// state from the capability its command needs
    group('read the capabilities', () {
      ProgramExecutionRunning running() => ProgramExecutionRunning(
        programFile: file,
        totalCommands: 1,
        commandsSent: 1,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
      );
      const moving = <ActivityState>[
        ActivityExecuting(context: ExecutionContext.program),
        ActivityExecuting(context: ExecutionContext.mdi),
        ActivityWaiting(waitReason: WaitReason.motion),
        ActivityWaiting(waitReason: WaitReason.io),
        ActivityWaiting(waitReason: WaitReason.dwell),
      ];

      test('Pause is offered while the machine runs exactly when the '
          'controller offers canPause', () {
        for (final activity in moving) {
          for (final exec in [const ProgramExecutionIdle(), running()]) {
            expect(
              resolve(activity: activity, exec: exec).canFeedHold,
              isTrue,
              reason: '$activity, ${exec.runtimeType}',
            );
            expect(
              resolve(
                activity: activity,
                exec: exec,
                capabilities: const {
                  MachineCapability.canResume,
                  MachineCapability.canAbort,
                },
              ).canFeedHold,
              isFalse,
              reason: '$activity, ${exec.runtimeType}',
            );
          }
        }
      });

      test('a machine at rest offers no Pause, whatever the controller '
          'offers', () {
        for (final exec in [const ProgramExecutionIdle(), running()]) {
          expect(
            resolve(activity: const ActivityIdle(), exec: exec).canFeedHold,
            isFalse,
          );
        }
      });

      test('Resume of a completed hold is offered exactly when the '
          'controller offers canResume', () {
        const held = ActivityHolding(phase: HoldPhase.complete);
        for (final exec in [const ProgramExecutionIdle(), running()]) {
          expect(resolve(activity: held, exec: exec).canResume, isTrue);
          final withheld = resolve(
            activity: held,
            exec: exec,
            capabilities: const {
              MachineCapability.canPause,
              MachineCapability.canAbort,
            },
          );
          expect(withheld.canResume, isFalse);
          expect(withheld.mode, RunControlMode.running);
        }
      });

      test('with no run, Stop is offered exactly when the controller '
          'offers canAbort', () {
        for (final activity in [
          ...moving,
          const ActivityHolding(phase: HoldPhase.complete),
          const ActivityToolChanging(),
        ]) {
          expect(
            resolve(
              activity: activity,
              exec: const ProgramExecutionIdle(),
            ).canStop,
            isTrue,
            reason: '$activity',
          );
          expect(
            resolve(
              activity: activity,
              exec: const ProgramExecutionIdle(),
              capabilities: const {
                MachineCapability.canPause,
                MachineCapability.canResume,
              },
            ).canStop,
            isFalse,
            reason: '$activity',
          );
        }
      });

      test('a run in progress offers Stop with no capability at all', () {
        for (final activity in const <ActivityState?>[
          ActivityIdle(),
          ActivityExecuting(context: ExecutionContext.program),
          null,
        ]) {
          expect(
            resolve(
              activity: activity,
              exec: running(),
              capabilities: const {},
            ).canStop,
            isTrue,
            reason: '$activity',
          );
        }
      });
    });

    test('stopping transient → no interruptible control', () {
      // A Stop is in flight; the operator must not be able to race it with
      // feed-hold/resume even while motion still drains.
      final a = resolve(
        activity: const ActivityExecuting(context: ExecutionContext.program),
        exec: ProgramExecutionStopping(
          programFile: file,
          stopTime: DateTime(2026),
        ),
      );
      expect(a.mode, RunControlMode.stopping);
      expect(a.canFeedHold, isFalse);
      expect(a.canResume, isFalse);
      expect(a.canStop, isFalse);
    });

    test('starting transient → hourglass mode, motion not yet begun', () {
      // Program-sourced: Start issued, motion executor still Idle.
      final a = resolve(
        activity: const ActivityIdle(),
        exec: ProgramExecutionStarting(
          programFile: file,
          startTime: DateTime(2026),
        ),
      );
      expect(a.mode, RunControlMode.starting);
      expect(a.canFeedHold, isFalse);
    });

    test('idle / disconnected → start mode, reset offered', () {
      for (final activity in [const ActivityIdle(), null]) {
        final a = resolve(
          activity: activity,
          exec: const ProgramExecutionIdle(),
        );
        expect(a.mode, RunControlMode.start);
        expect(a.canFeedHold, isFalse);
        expect(a.canStop, isFalse);
      }
    });
  });
}
