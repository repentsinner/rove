import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_state_adapter.dart';
import 'package:test/test.dart';

/// @spec §spec:first-vertical-slice, §spec:machine-state-abstraction — LinuxCncStateAdapter maps native snapshots to
/// decomposed domain state; e-stop is distinct from alarm, and
/// machine-level homed derives over all joints.
/// The manual outputs AXIS enables with its manual group: only while the
/// machine is on and the interpreter idle (§spec:capability-provenance).
const _manualOutputs = {
  MachineCapability.canManualSpindle,
  MachineCapability.canManualCoolant,
};

/// The three override capabilities, which AXIS offers in every state.
const _overrides = {
  MachineCapability.canOverrideFeed,
  MachineCapability.canOverrideRapid,
  MachineCapability.canOverrideSpindle,
};

void main() {
  group('LinuxCncStateAdapter.adapt', () {
    group('safety state', () {
      test('task_state ON → SafetyOk', () {
        final (safety, _, _) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('task_state ESTOP → SafetyEStop — distinct from alarm', () {
        final (safety, _, _) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.estop().stat,
        );
        expect(safety, isA<SafetyEStop>());
        expect(safety, isNot(isA<SafetyAlarm>()));
      });

      test('task_state ESTOP_RESET → SafetySleep (de-energized)', () {
        final stat = LinuxCncScenarios.idle().stat
          ..taskState = lcnc.LinuxCncTaskState.estopReset.value
          ..enabled = 0;
        final (safety, _, _) = LinuxCncStateAdapter.adapt(stat);
        expect(safety, isA<SafetySleep>());
      });

      test('task_state OFF → SafetySleep (de-energized)', () {
        final stat = LinuxCncScenarios.idle().stat
          ..taskState = lcnc.LinuxCncTaskState.off.value
          ..enabled = 0;
        final (safety, _, _) = LinuxCncStateAdapter.adapt(stat);
        expect(safety, isA<SafetySleep>());
      });

      test(
        'a tripped limit alone does not change safety (deferred §spec:deferred-scope)',
        () {
          final (safety, _, _) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.onLimit().stat,
          );
          expect(safety, isA<SafetyOk>());
        },
      );
    });

    group('activity state', () {
      test('on + interp idle → ActivityIdle', () {
        final (_, activity, _) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('auto + interp reading → ActivityExecuting(program)', () {
        // running() carries EXEC_WAITING_FOR_MOTION (the recorded vector);
        // clear it to DONE to assert the plain executing case.
        final stat = LinuxCncScenarios.running().stat
          ..execState = lcnc.LinuxCncExecState.done.value;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        expect(
          activity,
          const ActivityExecuting(context: ExecutionContext.program),
        );
      });

      test('mdi + interp reading → ActivityExecuting(mdi)', () {
        final stat = LinuxCncScenarios.running().stat
          ..execState = lcnc.LinuxCncExecState.done.value
          ..taskMode = lcnc.LinuxCncTaskMode.mdi.value;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        expect(
          activity,
          const ActivityExecuting(context: ExecutionContext.mdi),
        );
      });

      test('paused → ActivityHolding', () {
        final stat = LinuxCncScenarios.running().stat
          ..paused = 1
          ..interpState = lcnc.LinuxCncInterpState.paused.value;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        expect(activity, const ActivityHolding(phase: HoldPhase.complete));
      });

      test('joint homing flag → ActivityHoming', () {
        final stat = LinuxCncScenarios.idle().stat;
        stat.joint[1].homing = 1;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        expect(activity, isA<ActivityHoming>());
      });

      test('estop → ActivityIdle (safety carries the condition)', () {
        final (_, activity, _) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.estop().stat,
        );
        expect(activity, isA<ActivityIdle>());
      });

      /// @spec §spec:machine-state-abstraction, §spec:linuxcnc-jog-control —
      /// a jog runs with the interpreter idle, so only the planners' velocity
      /// in manual mode tells it from rest.
      group('jog', () {
        ActivityState activityOf(lcnc.LinuxCncStat stat) {
          final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
          return activity;
        }

        test('teleop axis jog in manual mode → ActivityJogging', () {
          expect(
            activityOf(LinuxCncScenarios.jogging().stat),
            isA<ActivityJogging>(),
          );
        });

        test('free-mode joint jog in manual mode → ActivityJogging', () {
          final stat = LinuxCncScenarios.idle().stat
            ..motionMode = 1; // TRAJ_MODE_FREE
          stat.joint[3].velocity = 0.5;
          expect(activityOf(stat), isA<ActivityJogging>());
        });

        test('the jog ended (velocities back to 0) → ActivityIdle', () {
          final stat = LinuxCncScenarios.jogging().stat;
          stat.axis[0].velocity = 0.0;
          stat.joint[2].velocity = 0.0;
          expect(activityOf(stat), isA<ActivityIdle>());
        });

        test(
          'program motion in auto mode → ActivityExecuting, not jogging',
          () {
            final stat = LinuxCncScenarios.running().stat
              ..execState = lcnc.LinuxCncExecState.done.value;
            stat.joint[2].velocity = 30.0;
            expect(
              activityOf(stat),
              const ActivityExecuting(context: ExecutionContext.program),
            );
          },
        );

        test('MDI motion in MDI mode → ActivityExecuting, not jogging', () {
          final stat = LinuxCncScenarios.running().stat
            ..execState = lcnc.LinuxCncExecState.done.value
            ..taskMode = lcnc.LinuxCncTaskMode.mdi.value;
          stat.joint[2].velocity = 30.0;
          expect(
            activityOf(stat),
            const ActivityExecuting(context: ExecutionContext.mdi),
          );
        });

        test('joint velocity with the interpreter idle in auto mode → '
            'ActivityIdle (no jog outside manual mode)', () {
          final stat = LinuxCncScenarios.idle().stat
            ..taskMode = lcnc.LinuxCncTaskMode.auto.value;
          stat.joint[2].velocity = 0.5;
          expect(activityOf(stat), isA<ActivityIdle>());
        });

        test('homing outranks the moving joint → ActivityHoming', () {
          final stat = LinuxCncScenarios.idle().stat;
          stat.joint[3]
            ..homing = 1
            ..velocity = 0.5;
          expect(activityOf(stat), isA<ActivityHoming>());
        });
      });
    });

    group('wait reason (§road:execution-wait-reason)', () {
      // While the interpreter is reading/waiting, exec_state names WHY the
      // job is not advancing. A WAITING_FOR_* exec_state is a controller
      // WAIT (resume does nothing) — distinct from a deliberate PAUSE,
      // which maps to ActivityHolding (resume continues).
      ActivityState activityFor(int execState) {
        final stat = LinuxCncScenarios.running().stat..execState = execState;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        return activity;
      }

      test('WAITING_FOR_MOTION → ActivityWaiting(motion)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForMotion.value),
          const ActivityWaiting(waitReason: WaitReason.motion),
        );
      });

      test('WAITING_FOR_MOTION_QUEUE → ActivityWaiting(motion)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForMotionQueue.value),
          const ActivityWaiting(waitReason: WaitReason.motion),
        );
      });

      test('WAITING_FOR_MOTION_AND_IO → ActivityWaiting(motion)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForMotionAndIo.value),
          const ActivityWaiting(waitReason: WaitReason.motion),
        );
      });

      test('WAITING_FOR_IO → ActivityWaiting(io)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForIo.value),
          const ActivityWaiting(waitReason: WaitReason.io),
        );
      });

      test('WAITING_FOR_SPINDLE_ORIENTED → ActivityWaiting(spindle)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForSpindleOriented.value),
          const ActivityWaiting(waitReason: WaitReason.spindle),
        );
      });

      test('WAITING_FOR_DELAY → ActivityWaiting(dwell)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForDelay.value),
          const ActivityWaiting(waitReason: WaitReason.dwell),
        );
      });

      test('WAITING_FOR_SYSTEM_CMD → ActivityWaiting(systemCommand)', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.waitingForSystemCmd.value),
          const ActivityWaiting(waitReason: WaitReason.systemCommand),
        );
      });

      test('exec_state DONE while executing → ActivityExecuting', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.done.value),
          const ActivityExecuting(context: ExecutionContext.program),
        );
      });

      test('exec_state ERROR while executing → ActivityExecuting', () {
        expect(
          activityFor(lcnc.LinuxCncExecState.error.value),
          const ActivityExecuting(context: ExecutionContext.program),
        );
      });

      test('paused outranks a WAITING_FOR_* exec_state → ActivityHolding', () {
        // A deliberate pause is the resume-able branch; it must win over a
        // controller wait so the operator sees "Paused", not "Waiting".
        final stat = LinuxCncScenarios.running().stat
          ..paused = 1
          ..interpState = lcnc.LinuxCncInterpState.paused.value
          ..execState = lcnc.LinuxCncExecState.waitingForMotion.value;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        expect(activity, const ActivityHolding(phase: HoldPhase.complete));
      });

      test('idle interp ignores a WAITING_FOR_* exec_state → ActivityIdle', () {
        // exec_state only names a wait while the interpreter is running.
        final stat = LinuxCncScenarios.idle().stat
          ..execState = lcnc.LinuxCncExecState.waitingForMotion.value;
        final (_, activity, _) = LinuxCncStateAdapter.adapt(stat);
        expect(activity, isA<ActivityIdle>());
      });
    });

    group('capabilities', () {
      test(
        'on + enabled + idle + homed → canJog (§spec:linuxcnc-jog-control)',
        () {
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.idle().stat,
          );
          expect(capabilities, contains(MachineCapability.canJog));
        },
      );

      test('on + enabled + idle → canHome (§spec:linuxcnc-jog-control)', () {
        // Home-All is offered whenever the machine can accept a homing
        // cycle — on, enabled, idle — independent of whether it is
        // already homed (re-homing is allowed). The typed homing command
        // now translates to a bridge frame, so the surface is live.
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(capabilities, contains(MachineCapability.canHome));
      });

      test('canHome offered before homing (unhomed, on, idle)', () {
        // The point of Home-All is to reach the homed state, so it must
        // be available while still unhomed.
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.unhomed().stat,
        );
        expect(capabilities, contains(MachineCapability.canHome));
      });

      test('on + enabled + idle + homed → canRunProgram '
          '(§spec:linuxcnc-program-execution)', () {
        // A job needs a known envelope, so canRunProgram is gated on homed
        // — the run controls upload, open, and start the program.
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(capabilities, contains(MachineCapability.canRunProgram));
      });

      test('not homed → no canRunProgram (envelope unknown, '
          '§spec:linuxcnc-program-execution)', () {
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.unhomed().stat,
        );
        expect(capabilities, isNot(contains(MachineCapability.canRunProgram)));
      });

      test('on + enabled + idle + homed → the full operable set '
          '(§spec:linuxcnc-jog-control, §spec:machine-enable-power-control, '
          '§spec:linuxcnc-program-execution)', () {
        // canPowerOff rides alongside the operable capabilities whenever
        // the machine is on; the rest of control parity stays deferred.
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(capabilities, {
          MachineCapability.canJog,
          MachineCapability.canHome,
          MachineCapability.canRunProgram,
          MachineCapability.canSetWorkOffset,
          MachineCapability.canMdi,
          MachineCapability.canPowerOff,
          ..._manualOutputs,
          ..._overrides,
        });
      });

      test('on + enabled + idle + homed → canSetWorkOffset '
          '(§spec:work-coordinate-control)', () {
        // Work-zero and WCS select run through the MDI interpreter, which
        // LinuxCNC permits only from a homed, idle machine.
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(capabilities, contains(MachineCapability.canSetWorkOffset));
      });

      test('not homed → no canSetWorkOffset (MDI needs a homed machine, '
          '§spec:work-coordinate-control)', () {
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.unhomed().stat,
        );
        expect(
          capabilities,
          isNot(contains(MachineCapability.canSetWorkOffset)),
        );
      });

      test('on + enabled + idle + homed → canMdi (§spec:mdi-console)', () {
        // MDI console send runs through the interpreter on the same
        // homed-and-idle gate as work-offset.
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.idle().stat,
        );
        expect(capabilities, contains(MachineCapability.canMdi));
      });

      test('not homed → no canMdi (MDI needs a homed machine, '
          '§spec:mdi-console)', () {
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.unhomed().stat,
        );
        expect(capabilities, isNot(contains(MachineCapability.canMdi)));
      });

      test(
        'not homed → no canJog (envelope/joggable unknown, §spec:linuxcnc-jog-control)',
        () {
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.unhomed().stat,
          );
          expect(capabilities, isNot(contains(MachineCapability.canJog)));
        },
      );

      test('executing (auto/reading) → no canJog, no canHome, but on so '
          'canPowerOff (§spec:machine-enable-power-control)', () {
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.running().stat,
        );
        expect(capabilities, isNot(contains(MachineCapability.canJog)));
        expect(capabilities, isNot(contains(MachineCapability.canHome)));
        expect(capabilities, contains(MachineCapability.canPowerOff));
        expect(capabilities, isNot(contains(MachineCapability.canPowerOn)));
      });

      /// @spec §spec:capability-provenance — the task layer takes a jog
      /// command in ON + MANUAL as an immediate command
      /// (`emctaskmain.cc` `emcTaskPlan`), so a jog may follow a jog, as
      /// grblHAL offers jog in its Jog state. The MDI interpreter and the
      /// homing and manual-output controls wait for rest.
      test('jogging + homed → canJog, power and the overrides', () {
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
          LinuxCncScenarios.jogging().stat,
        );
        expect(capabilities, {
          MachineCapability.canPowerOff,
          MachineCapability.canJog,
          ..._overrides,
        });
      });

      test('jogging unhomed (a joint jog) → power and the overrides', () {
        final stat = LinuxCncScenarios.unhomed().stat;
        stat.joint[3].velocity = 0.5;
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
        expect(capabilities, {MachineCapability.canPowerOff, ..._overrides});
      });

      test('on + homed but not enabled → no operable caps but canPowerOff '
          '(machine still on, §spec:machine-enable-power-control)', () {
        final stat = LinuxCncScenarios.idle().stat..enabled = 0;
        final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
        expect(capabilities, {MachineCapability.canPowerOff, ..._overrides});
      });

      /// @spec §spec:capability-provenance — AXIS's manual group, and the
      /// task layer, which refuses spindle and coolant while not ON
      group('manual spindle and coolant', () {
        test('on + idle, homed or not → offered', () {
          for (final snapshot in [
            LinuxCncScenarios.idle(),
            LinuxCncScenarios.unhomed(),
          ]) {
            final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
              snapshot.stat,
            );
            expect(capabilities, containsAll(_manualOutputs));
          }
        });

        test('e-stop → not offered', () {
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.estop().stat,
          );
          expect(capabilities.intersection(_manualOutputs), isEmpty);
        });

        test('executing MDI → not offered (the manual-mode switch would '
            'abort the MDI command)', () {
          final stat = LinuxCncScenarios.running().stat
            ..taskMode = lcnc.LinuxCncTaskMode.mdi.value;
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
          expect(capabilities.intersection(_manualOutputs), isEmpty);
        });
      });

      /// @spec §spec:capability-provenance — AXIS enables its override
      /// checkbox on any tripped limit, outside the machine-on gate,
      /// because a hard-limit trip takes the machine out of ON
      group('limit override', () {
        test('no limit tripped → not offered', () {
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.idle().stat,
          );
          expect(
            capabilities,
            isNot(contains(MachineCapability.canOverrideLimits)),
          );
        });

        test('limit tripped with the machine off → offered', () {
          final stat = LinuxCncScenarios.onLimit().stat
            ..taskState = lcnc.LinuxCncTaskState.estopReset.value
            ..enabled = 0;
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
          expect(capabilities, {
            MachineCapability.canPowerOn,
            MachineCapability.canOverrideLimits,
            ..._overrides,
          });
        });

        test('limit tripped while the interpreter runs → not offered', () {
          final stat = LinuxCncScenarios.running().stat
            ..limit.setAll(0, const [0, 2, 0, 0, 0, 0, 0, 0, 0]);
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
          expect(
            capabilities,
            isNot(contains(MachineCapability.canOverrideLimits)),
          );
        });
      });

      /// @spec §spec:capability-provenance — pause, resume and stop follow
      /// AXIS (`axis.tcl` `update_state`, `axis.py` `task_pauseresume`),
      /// and the overrides are offered in every state, as AXIS never
      /// disables its sliders and the task layer takes the scale commands
      /// in every state (`emctaskmain.cc` `emcTaskPlan`)
      group('run capabilities', () {
        Set<MachineCapability> capsOf(lcnc.LinuxCncStat stat) =>
            LinuxCncStateAdapter.adapt(stat).$3;

        lcnc.LinuxCncStat running({
          lcnc.LinuxCncTaskMode mode = lcnc.LinuxCncTaskMode.auto,
          lcnc.LinuxCncInterpState interp = lcnc.LinuxCncInterpState.reading,
        }) => LinuxCncScenarios.running().stat
          ..taskMode = mode.value
          ..interpState = interp.value;

        lcnc.LinuxCncStat paused({
          lcnc.LinuxCncTaskMode mode = lcnc.LinuxCncTaskMode.auto,
        }) =>
            running(mode: mode, interp: lcnc.LinuxCncInterpState.paused)
              ..paused = 1;

        lcnc.LinuxCncStat off(lcnc.LinuxCncStat stat) => stat
          ..taskState = lcnc.LinuxCncTaskState.estopReset.value
          ..enabled = 0;

        group('canPause', () {
          test('a program reading or waiting → offered', () {
            for (final interp in [
              lcnc.LinuxCncInterpState.reading,
              lcnc.LinuxCncInterpState.waiting,
            ]) {
              expect(
                capsOf(running(interp: interp)),
                contains(MachineCapability.canPause),
                reason: interp.name,
              );
            }
          });

          test('a program waiting on a condition → offered', () {
            final stat = running()
              ..execState = lcnc.LinuxCncExecState.waitingForIo.value;
            expect(capsOf(stat), contains(MachineCapability.canPause));
          });

          test('an MDI command running → not offered: the switch to auto '
              'mode would abort it', () {
            expect(
              capsOf(running(mode: lcnc.LinuxCncTaskMode.mdi)),
              isNot(contains(MachineCapability.canPause)),
            );
          });

          test('idle, paused, jogging, machine off → not offered', () {
            for (final stat in [
              LinuxCncScenarios.idle().stat,
              paused(),
              LinuxCncScenarios.jogging().stat,
              off(running()),
              LinuxCncScenarios.estop().stat,
            ]) {
              expect(capsOf(stat), isNot(contains(MachineCapability.canPause)));
            }
          });
        });

        group('canResume', () {
          test('a paused program → offered', () {
            expect(capsOf(paused()), contains(MachineCapability.canResume));
          });

          test('a paused MDI command → not offered: the switch to auto '
              'mode would abort it', () {
            expect(
              capsOf(paused(mode: lcnc.LinuxCncTaskMode.mdi)),
              isNot(contains(MachineCapability.canResume)),
            );
          });

          test('running, waiting, idle, machine off → not offered', () {
            for (final stat in [
              running(),
              running(interp: lcnc.LinuxCncInterpState.waiting),
              LinuxCncScenarios.idle().stat,
              off(paused()),
            ]) {
              expect(
                capsOf(stat),
                isNot(contains(MachineCapability.canResume)),
              );
            }
          });
        });

        group('canAbort', () {
          test('the interpreter reading, waiting or paused, in auto or MDI '
              'mode → offered', () {
            for (final stat in [
              running(),
              running(interp: lcnc.LinuxCncInterpState.waiting),
              running(mode: lcnc.LinuxCncTaskMode.mdi),
              paused(),
              paused(mode: lcnc.LinuxCncTaskMode.mdi),
            ]) {
              expect(capsOf(stat), contains(MachineCapability.canAbort));
            }
          });

          test('the interpreter idle → not offered', () {
            for (final stat in [
              LinuxCncScenarios.idle().stat,
              LinuxCncScenarios.unhomed().stat,
              LinuxCncScenarios.jogging().stat,
            ]) {
              expect(capsOf(stat), isNot(contains(MachineCapability.canAbort)));
            }
          });

          test('machine off or in e-stop → not offered', () {
            for (final stat in [
              off(running()),
              LinuxCncScenarios.estop().stat,
            ]) {
              expect(capsOf(stat), isNot(contains(MachineCapability.canAbort)));
            }
          });
        });

        test('overrides → offered in every state', () {
          for (final stat in [
            LinuxCncScenarios.idle().stat,
            LinuxCncScenarios.unhomed().stat,
            LinuxCncScenarios.jogging().stat,
            LinuxCncScenarios.estop().stat,
            off(LinuxCncScenarios.idle().stat),
            running(),
            running(mode: lcnc.LinuxCncTaskMode.mdi),
            paused(),
            LinuxCncScenarios.idle().stat..enabled = 0,
          ]) {
            expect(capsOf(stat), containsAll(_overrides));
          }
        });

        test('canClearAlarm → never offered: LinuxCNC has no unlock', () {
          for (final stat in [
            LinuxCncScenarios.idle().stat,
            LinuxCncScenarios.estop().stat,
            LinuxCncScenarios.onLimit().stat,
            running(),
          ]) {
            expect(
              capsOf(stat),
              isNot(contains(MachineCapability.canClearAlarm)),
            );
          }
        });
      });
    });

    // §spec:machine-enable-power-control: the power capability is advertised on every task_state,
    // including the non-operable ones (estop/estopReset/off) that the
    // §spec:linuxcnc-jog-control operable gate returns empty for. Exactly one power capability
    // is present at all times — canPowerOn off-or-estop, canPowerOff on.
    group(
      'machine-power capabilities (§spec:machine-enable-power-control)',
      () {
        test('e-stop → canPowerOn and the overrides (operator may attempt '
            'power-on)', () {
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.estop().stat,
          );
          expect(capabilities, {MachineCapability.canPowerOn, ..._overrides});
        });

        test('estop_reset → canPowerOn and the overrides', () {
          final stat = LinuxCncScenarios.idle().stat
            ..taskState = lcnc.LinuxCncTaskState.estopReset.value
            ..enabled = 0;
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
          expect(capabilities, {MachineCapability.canPowerOn, ..._overrides});
        });

        test('off → canPowerOn and the overrides', () {
          final stat = LinuxCncScenarios.idle().stat
            ..taskState = lcnc.LinuxCncTaskState.off.value
            ..enabled = 0;
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
          expect(capabilities, {MachineCapability.canPowerOn, ..._overrides});
        });

        test('on → canPowerOff, never canPowerOn', () {
          final (_, _, capabilities) = LinuxCncStateAdapter.adapt(
            LinuxCncScenarios.idle().stat,
          );
          expect(capabilities, contains(MachineCapability.canPowerOff));
          expect(capabilities, isNot(contains(MachineCapability.canPowerOn)));
        });

        test('exactly one power capability is present on every task_state', () {
          final states = <lcnc.LinuxCncTaskState>[
            lcnc.LinuxCncTaskState.estop,
            lcnc.LinuxCncTaskState.estopReset,
            lcnc.LinuxCncTaskState.off,
            lcnc.LinuxCncTaskState.on,
          ];
          for (final state in states) {
            final stat = LinuxCncScenarios.idle().stat..taskState = state.value;
            final (_, _, capabilities) = LinuxCncStateAdapter.adapt(stat);
            final powerCaps = capabilities.where(
              (c) =>
                  c == MachineCapability.canPowerOn ||
                  c == MachineCapability.canPowerOff,
            );
            expect(
              powerCaps,
              hasLength(1),
              reason: 'task_state $state must advertise exactly one power cap',
            );
          }
        });
      },
    );
  });

  group('LinuxCncStateAdapter.isHomed', () {
    test('all four joints homed → true (4 joints over 3 axes)', () {
      final stat = LinuxCncScenarios.idle().stat;
      expect(stat.joints, 4);
      expect(LinuxCncStateAdapter.isHomed(stat), isTrue);
    });

    test('no joint homed → false', () {
      expect(
        LinuxCncStateAdapter.isHomed(LinuxCncScenarios.unhomed().stat),
        isFalse,
      );
    });

    test('three of four joints homed → false (never indexed by axes)', () {
      final stat = LinuxCncScenarios.idle().stat;
      // Joint 3 (Z) unhomed: an axis-count (3) derivation would
      // wrongly report homed.
      stat.homed[3] = 0;
      expect(LinuxCncStateAdapter.isHomed(stat), isFalse);
    });
  });

  group('LinuxCncStateAdapter.toDomainStatus', () {
    /// The status of [snapshot], read as the parser and the connection
    /// read it.
    MachineStatus statusOf(lcnc.StatusSnapshot snapshot) =>
        LinuxCncStateAdapter.toDomainStatus(
          snapshot.stat,
          toolChangePending: LinuxCncStateAdapter.isToolChangePending(snapshot),
        );

    test('idle snapshot → idle', () {
      expect(statusOf(LinuxCncScenarios.idle()), MachineStatus.idle);
    });

    test('running snapshot → running', () {
      expect(statusOf(LinuxCncScenarios.running()), MachineStatus.running);
    });

    test('jogging snapshot → jogging, as grblHAL reports it', () {
      expect(statusOf(LinuxCncScenarios.jogging()), MachineStatus.jogging);
    });

    test('pending tool change → tool, as grblHAL reports it', () {
      expect(statusOf(LinuxCncScenarios.toolChange()), MachineStatus.tool);
    });

    test('estop snapshot → alarm (safety carries the distinction)', () {
      expect(statusOf(LinuxCncScenarios.estop()), MachineStatus.alarm);
    });

    test('off snapshot → sleep', () {
      final snapshot = LinuxCncScenarios.idle()
        ..stat.taskState = lcnc.LinuxCncTaskState.off.value;
      expect(statusOf(snapshot), MachineStatus.sleep);
    });

    test('unknown task_state → unknown', () {
      final snapshot = LinuxCncScenarios.idle()..stat.taskState = 99;
      expect(statusOf(snapshot), MachineStatus.unknown);
    });
  });
}
