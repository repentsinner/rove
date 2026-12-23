import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:rove_backend_grblhal/src/grblhal_state_adapter.dart';
import 'package:test/test.dart';

/// @spec §spec:machine-state-abstraction — GrblhalStateAdapter maps MachineStatus → decomposed state.
/// The three override capabilities, which grblHAL takes as one family of
/// real-time bytes.
const _overrides = {
  MachineCapability.canOverrideFeed,
  MachineCapability.canOverrideRapid,
  MachineCapability.canOverrideSpindle,
};

/// The capabilities that send the controller a line.
const _lineCapabilities = {
  MachineCapability.canJog,
  MachineCapability.canRunProgram,
  MachineCapability.canHome,
  MachineCapability.canMdi,
  MachineCapability.canSetWorkOffset,
  MachineCapability.canClearAlarm,
};

/// A state as a report names it, such as `Hold:1`.
String _stateName(
  grblhal.MachineStatus status,
  grblhal.StatusSubcode? subcode,
) => switch (subcode) {
  grblhal.AlarmSubcode(:final alarmCode) => '${status.name}:${alarmCode.code}',
  grblhal.HoldSubcode(:final phase) => '${status.name}:${phase.code}',
  grblhal.DoorSubcode(:final phase) => '${status.name}:${phase.code}',
  _ => status.name,
};

void main() {
  group('GrblhalStateAdapter.adapt', () {
    group('safety state', () {
      test('idle → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.idle,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('running → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.running,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('hold → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('jogging → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.jogging,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('homing → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.homing,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('check → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.check,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('tool → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.tool,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('alarm → SafetyAlarm with no subcode', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
        );
        expect(safety, isA<SafetyAlarm>());
        expect((safety as SafetyAlarm).code, isNull);
      });

      test('alarm with AlarmSubcode → SafetyAlarm with code', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
          subcode: const grblhal.AlarmSubcode(grblhal.GrblAlarmCode.hardLimit),
        );
        expect(safety, isA<SafetyAlarm>());
        expect(
          (safety as SafetyAlarm).code,
          grblhal.GrblAlarmCode.hardLimit.code,
        );
      });

      // grblHAL reports an emergency stop as alarm 10. Neither an unlock
      // nor homing clears it, so it is the domain's e-stop.
      test('alarm with the e-stop alarm code → SafetyEStop, and no '
          'unlock or homing', () {
        final (safety, _, capabilities) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
          subcode: const grblhal.AlarmSubcode(grblhal.GrblAlarmCode.eStop),
        );
        expect(safety, isA<SafetyEStop>());
        expect(capabilities, isNot(contains(MachineCapability.canClearAlarm)));
        expect(capabilities, isNot(contains(MachineCapability.canHome)));
      });

      test('alarm with the e-stop input asserted → SafetyEStop, whatever '
          'the code', () {
        final (safety, _, capabilities) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
          subcode: const grblhal.AlarmSubcode(
            grblhal.GrblAlarmCode.homingRequired,
          ),
          eStopInput: true,
        );
        expect(
          safety,
          const SafetyEStop(recovery: EStopRecovery.reset, inputAsserted: true),
        );
        expect(capabilities, isEmpty);
      });

      test('door with no subcode → SafetyDoor holding', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.door,
        );
        expect(safety, isA<SafetyDoor>());
        expect((safety as SafetyDoor).substate, DoorSubstate.holding);
      });

      /// @spec §spec:capability-provenance — the door phase is the number
      /// grblHAL reports after `Door:` (`report.c`,
      /// `report_realtime_status`), its parking state (`system.h`,
      /// `parking_state_t`)
      for (final (phase, substate) in [
        (grblhal.DoorPhase.closed, DoorSubstate.closed),
        (grblhal.DoorPhase.ajar, DoorSubstate.holding),
        (grblhal.DoorPhase.retracting, DoorSubstate.retracting),
        (grblhal.DoorPhase.cancel, DoorSubstate.parking),
        (grblhal.DoorPhase.resuming, DoorSubstate.parking),
      ]) {
        test('door:${phase.code} (${phase.name}) → SafetyDoor '
            '${substate.name}', () {
          final (safety, _, _) = GrblhalStateAdapter.adapt(
            grblhal.MachineStatus.door,
            subcode: grblhal.DoorSubcode(phase),
          );
          expect(safety, SafetyDoor(substate: substate));
        });
      }

      test('sleep → SafetySleep', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.sleep,
        );
        expect(safety, isA<SafetySleep>());
      });

      test('error → SafetyAlarm with null code', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.error,
        );
        expect(safety, isA<SafetyAlarm>());
        expect((safety as SafetyAlarm).code, isNull);
      });

      test('unknown → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.unknown,
        );
        expect(safety, isA<SafetyOk>());
      });

      test('paused → SafetyOk', () {
        final (safety, _, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.paused,
        );
        expect(safety, isA<SafetyOk>());
      });
    });

    group('activity state', () {
      test('idle → ActivityIdle', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.idle,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('running → ActivityExecuting(program)', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.running,
        );
        expect(activity, isA<ActivityExecuting>());
        expect(
          (activity as ActivityExecuting).context,
          ExecutionContext.program,
        );
      });

      test('hold with no subcode → ActivityHolding(complete)', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
        );
        expect(activity, isA<ActivityHolding>());
        expect((activity as ActivityHolding).phase, HoldPhase.complete);
      });

      test('hold:0 (complete) → ActivityHolding(complete)', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
          subcode: const grblhal.HoldSubcode(grblhal.HoldPhase.complete),
        );
        expect(activity, isA<ActivityHolding>());
        expect((activity as ActivityHolding).phase, HoldPhase.complete);
      });

      test('hold:1 (inProgress) → ActivityHolding(decelerating)', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
          subcode: const grblhal.HoldSubcode(grblhal.HoldPhase.inProgress),
        );
        expect(activity, isA<ActivityHolding>());
        expect((activity as ActivityHolding).phase, HoldPhase.decelerating);
      });

      test('jogging → ActivityJogging', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.jogging,
        );
        expect(activity, isA<ActivityJogging>());
      });

      test('homing → ActivityHoming', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.homing,
        );
        expect(activity, isA<ActivityHoming>());
      });

      test('check → ActivityChecking', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.check,
        );
        expect(activity, isA<ActivityChecking>());
      });

      test('tool → ActivityToolChanging', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.tool,
        );
        expect(activity, isA<ActivityToolChanging>());
      });

      test('alarm → ActivityIdle', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('door → ActivityIdle', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.door,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('sleep → ActivityIdle', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.sleep,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('error → ActivityIdle', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.error,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('unknown → ActivityIdle', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.unknown,
        );
        expect(activity, isA<ActivityIdle>());
      });

      test('paused → ActivityHolding(complete)', () {
        final (_, activity, _) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.paused,
        );
        expect(activity, isA<ActivityHolding>());
        expect((activity as ActivityHolding).phase, HoldPhase.complete);
      });
    });

    group('capabilities', () {
      test('idle → full capabilities', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.idle,
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canJog,
            MachineCapability.canRunProgram,
            MachineCapability.canMdi,
            MachineCapability.canSetWorkOffset,
            MachineCapability.canHome,
            MachineCapability.canOverrideFeed,
            MachineCapability.canOverrideRapid,
            MachineCapability.canOverrideSpindle,
          ]),
        );
        expect(caps, isNot(contains(MachineCapability.canResume)));
        expect(caps, isNot(contains(MachineCapability.canClearAlarm)));
      });

      test('running → overrides + pause + abort', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.running,
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canPause,
            MachineCapability.canAbort,
            MachineCapability.canOverrideFeed,
            MachineCapability.canOverrideRapid,
            MachineCapability.canOverrideSpindle,
          ]),
        );
        expect(caps, isNot(contains(MachineCapability.canJog)));
        expect(caps, isNot(contains(MachineCapability.canRunProgram)));
        expect(caps, isNot(contains(MachineCapability.canResume)));
        // Console stays available while running (§spec:mdi-console): grbl
        // buffers operator text until the parser frees.
        expect(caps, contains(MachineCapability.canMdi));
      });

      test('hold:1 (inProgress/decelerating) → abort only', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
          subcode: const grblhal.HoldSubcode(grblhal.HoldPhase.inProgress),
        );
        expect(caps, contains(MachineCapability.canAbort));
        expect(caps, contains(MachineCapability.canOverrideFeed));
        expect(caps, contains(MachineCapability.canOverrideRapid));
        expect(caps, contains(MachineCapability.canOverrideSpindle));
        // Cannot resume while decelerating
        expect(caps, isNot(contains(MachineCapability.canResume)));
      });

      test('hold:0 (complete) → resume + abort', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
          subcode: const grblhal.HoldSubcode(grblhal.HoldPhase.complete),
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canResume,
            MachineCapability.canAbort,
            MachineCapability.canOverrideFeed,
            MachineCapability.canOverrideRapid,
            MachineCapability.canOverrideSpindle,
          ]),
        );
        // Console stays available while held (§spec:mdi-console).
        expect(caps, contains(MachineCapability.canMdi));
      });

      test('hold with no subcode → resume + abort (defaults to complete)', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.hold,
        );
        expect(caps, contains(MachineCapability.canResume));
        expect(caps, contains(MachineCapability.canAbort));
        expect(caps, contains(MachineCapability.canMdi));
      });

      test('alarm → clearAlarm + home, no console (§spec:mdi-console)', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canClearAlarm,
            MachineCapability.canHome,
          ]),
        );
        expect(caps, isNot(contains(MachineCapability.canJog)));
        expect(caps, isNot(contains(MachineCapability.canRunProgram)));
        expect(caps, isNot(contains(MachineCapability.canPause)));
        expect(caps, isNot(contains(MachineCapability.canResume)));
        // Command-blocked: console disabled.
        expect(caps, isNot(contains(MachineCapability.canMdi)));
      });

      /// @spec §spec:capability-provenance — grblHAL refuses G-code lines
      /// in Jog state with error 8 (`protocol.c`) and accepts a further
      /// `$J=` there (`system.c`, `jog`)
      test('jogging → abort + overrides + jog, no console', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.jogging,
        );
        expect(caps, contains(MachineCapability.canAbort));
        expect(caps, contains(MachineCapability.canOverrideFeed));
        expect(caps, contains(MachineCapability.canOverrideRapid));
        expect(caps, contains(MachineCapability.canOverrideSpindle));
        expect(caps, isNot(contains(MachineCapability.canRunProgram)));
        expect(caps, contains(MachineCapability.canJog));
        expect(caps, isNot(contains(MachineCapability.canMdi)));
      });

      test('homing → abort, no console (§spec:mdi-console)', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.homing,
        );
        expect(caps, contains(MachineCapability.canAbort));
        expect(caps, isNot(contains(MachineCapability.canJog)));
        expect(caps, isNot(contains(MachineCapability.canRunProgram)));
        // No parser available during homing: console disabled.
        expect(caps, isNot(contains(MachineCapability.canMdi)));
      });

      /// @spec §spec:capability-provenance — grblHAL accepts `$H` only in
      /// Idle or Alarm (`system.c`, `home`)
      test('check → runProgram + mdi, no home', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.check,
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canRunProgram,
            MachineCapability.canMdi,
          ]),
        );
        expect(caps, isNot(contains(MachineCapability.canHome)));
      });

      /// @spec §spec:capability-provenance — in Tool state grblHAL reads no
      /// input until the sender acknowledges the change (`CMD_TOOL_ACK`,
      /// `stream.c`), which Rove does not send, so a console line would
      /// run only after resume
      test('tool → resume + abort, no console', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.tool,
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canResume,
            MachineCapability.canAbort,
          ]),
        );
        expect(caps, isNot(contains(MachineCapability.canJog)));
        expect(caps, isNot(contains(MachineCapability.canRunProgram)));
        expect(caps, isNot(contains(MachineCapability.canMdi)));
      });

      test(
        'door → clearAlarm (to close door), no console (§spec:mdi-console)',
        () {
          final (_, _, caps) = GrblhalStateAdapter.adapt(
            grblhal.MachineStatus.door,
          );
          // Door state: limited capabilities
          expect(caps, isNot(contains(MachineCapability.canJog)));
          expect(caps, isNot(contains(MachineCapability.canRunProgram)));
          // Command-blocked: console disabled.
          expect(caps, isNot(contains(MachineCapability.canMdi)));
        },
      );

      test('sleep → no capability that sends a line', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.sleep,
        );
        expect(caps.intersection(_lineCapabilities), isEmpty);
      });

      test('error → clearAlarm', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.error,
        );
        expect(caps, contains(MachineCapability.canClearAlarm));
        expect(caps, isNot(contains(MachineCapability.canJog)));
      });

      test('unknown → empty capabilities', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.unknown,
        );
        expect(caps, isEmpty);
      });

      test('paused → resume + abort + overrides', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.paused,
        );
        expect(
          caps,
          containsAll([
            MachineCapability.canResume,
            MachineCapability.canAbort,
            MachineCapability.canOverrideFeed,
            MachineCapability.canOverrideRapid,
            MachineCapability.canOverrideSpindle,
          ]),
        );
        // Paused routes through _holdCapabilities — console stays available.
        expect(caps, contains(MachineCapability.canMdi));
      });
    });

    /// @spec §spec:capability-provenance — each real-time capability is
    /// offered in the states where grblHAL core acts on its command
    group('run capabilities', () {
      Set<MachineCapability> capsOf(
        grblhal.MachineStatus status, [
        grblhal.StatusSubcode? subcode,
      ]) => GrblhalStateAdapter.adapt(status, subcode: subcode).$3;

      const holdDone = grblhal.HoldSubcode(grblhal.HoldPhase.complete);
      const holdPending = grblhal.HoldSubcode(grblhal.HoldPhase.inProgress);
      const doorClosed = grblhal.DoorSubcode(grblhal.DoorPhase.closed);
      const doorAjar = grblhal.DoorSubcode(grblhal.DoorPhase.ajar);
      const homingRequired = grblhal.AlarmSubcode(
        grblhal.GrblAlarmCode.homingRequired,
      );

      /// The soft reset is taken in every state while the e-stop input is
      /// released (`protocol.c`, `protocol_enqueue_realtime_command`).
      group('canAbort', () {
        for (final (status, subcode)
            in <(grblhal.MachineStatus, grblhal.StatusSubcode?)>[
              (grblhal.MachineStatus.idle, null),
              (grblhal.MachineStatus.running, null),
              (grblhal.MachineStatus.hold, holdDone),
              (grblhal.MachineStatus.hold, holdPending),
              (grblhal.MachineStatus.paused, null),
              (grblhal.MachineStatus.jogging, null),
              (grblhal.MachineStatus.homing, null),
              (grblhal.MachineStatus.check, null),
              (grblhal.MachineStatus.tool, null),
              (grblhal.MachineStatus.alarm, null),
              (grblhal.MachineStatus.alarm, homingRequired),
              (
                grblhal.MachineStatus.alarm,
                const grblhal.AlarmSubcode(grblhal.GrblAlarmCode.hardLimit),
              ),
              (grblhal.MachineStatus.error, null),
              (grblhal.MachineStatus.door, doorAjar),
              (grblhal.MachineStatus.door, doorClosed),
              (grblhal.MachineStatus.sleep, null),
            ]) {
          test('${_stateName(status, subcode)} → offered', () {
            expect(
              capsOf(status, subcode),
              contains(MachineCapability.canAbort),
            );
          });
        }

        test('unknown → not offered: no report says the input is free', () {
          expect(
            capsOf(grblhal.MachineStatus.unknown),
            isNot(contains(MachineCapability.canAbort)),
          );
        });

        test('e-stop → not offered', () {
          final (_, _, caps) = GrblhalStateAdapter.adapt(
            grblhal.MachineStatus.alarm,
            subcode: const grblhal.AlarmSubcode(grblhal.GrblAlarmCode.eStop),
          );
          expect(caps, isEmpty);
        });
      });

      /// A feed hold is acted on by the Idle and Cycle handlers alone
      /// (`state_machine.c`, `state_idle`, `state_cycle`), and Jog refuses
      /// the Hold state (`state_set`).
      group('canPause', () {
        test('idle and running → offered', () {
          for (final status in [
            grblhal.MachineStatus.idle,
            grblhal.MachineStatus.running,
          ]) {
            expect(capsOf(status), contains(MachineCapability.canPause));
          }
        });

        test('every other state → not offered', () {
          for (final status in grblhal.MachineStatus.values.where(
            (s) =>
                s != grblhal.MachineStatus.idle &&
                s != grblhal.MachineStatus.running,
          )) {
            expect(
              capsOf(status),
              isNot(contains(MachineCapability.canPause)),
              reason: status.name,
            );
          }
        });
      });

      /// A cycle start is acted on by a completed hold, a closed door
      /// (`state_machine.c`, `state_await_resume`) and a tool change
      /// (`state_await_toolchanged`).
      group('canResume', () {
        test('hold complete, tool, door closed → offered', () {
          for (final (status, subcode)
              in <(grblhal.MachineStatus, grblhal.StatusSubcode?)>[
                (grblhal.MachineStatus.hold, holdDone),
                (grblhal.MachineStatus.hold, null),
                (grblhal.MachineStatus.paused, null),
                (grblhal.MachineStatus.tool, null),
                (grblhal.MachineStatus.door, doorClosed),
              ]) {
            expect(
              capsOf(status, subcode),
              contains(MachineCapability.canResume),
              reason: _stateName(status, subcode),
            );
          }
        });

        test('a hold still decelerating → not offered', () {
          expect(
            capsOf(grblhal.MachineStatus.hold, holdPending),
            isNot(contains(MachineCapability.canResume)),
          );
        });

        test('a door ajar, moving, or of no reported phase → not offered', () {
          for (final subcode in <grblhal.StatusSubcode?>[
            null,
            doorAjar,
            const grblhal.DoorSubcode(grblhal.DoorPhase.retracting),
            const grblhal.DoorSubcode(grblhal.DoorPhase.cancel),
            const grblhal.DoorSubcode(grblhal.DoorPhase.resuming),
          ]) {
            expect(
              capsOf(grblhal.MachineStatus.door, subcode),
              isNot(contains(MachineCapability.canResume)),
              reason: '$subcode',
            );
          }
        });

        test('idle, running, jogging, homing, check, alarm, sleep → not '
            'offered', () {
          for (final status in [
            grblhal.MachineStatus.idle,
            grblhal.MachineStatus.running,
            grblhal.MachineStatus.jogging,
            grblhal.MachineStatus.homing,
            grblhal.MachineStatus.check,
            grblhal.MachineStatus.alarm,
            grblhal.MachineStatus.sleep,
            grblhal.MachineStatus.unknown,
          ]) {
            expect(
              capsOf(status),
              isNot(contains(MachineCapability.canResume)),
              reason: status.name,
            );
          }
        });
      });

      /// The override bytes are queued in every state and applied by the
      /// real-time executor (`protocol.c`, `protocol_exec_rt_system`),
      /// which the homing cycle and a critical alarm do not run.
      group('overrides', () {
        for (final (status, subcode)
            in <(grblhal.MachineStatus, grblhal.StatusSubcode?)>[
              (grblhal.MachineStatus.idle, null),
              (grblhal.MachineStatus.running, null),
              (grblhal.MachineStatus.hold, holdDone),
              (grblhal.MachineStatus.hold, holdPending),
              (grblhal.MachineStatus.paused, null),
              (grblhal.MachineStatus.jogging, null),
              (grblhal.MachineStatus.check, null),
              (grblhal.MachineStatus.tool, null),
              (grblhal.MachineStatus.door, doorAjar),
              (grblhal.MachineStatus.door, null),
              (grblhal.MachineStatus.sleep, null),
              (grblhal.MachineStatus.alarm, homingRequired),
            ]) {
          test('${_stateName(status, subcode)} → offered', () {
            expect(capsOf(status, subcode), containsAll(_overrides));
          });
        }

        test('homing → not offered: the cycle queues them until it ends', () {
          expect(
            capsOf(grblhal.MachineStatus.homing).intersection(_overrides),
            isEmpty,
          );
        });

        test('an alarm the controller blocks on → not offered', () {
          for (final code in [
            grblhal.GrblAlarmCode.hardLimit,
            grblhal.GrblAlarmCode.softLimit,
            grblhal.GrblAlarmCode.motorFault,
            grblhal.GrblAlarmCode.expanderException,
          ]) {
            expect(
              capsOf(
                grblhal.MachineStatus.alarm,
                grblhal.AlarmSubcode(code),
              ).intersection(_overrides),
              isEmpty,
              reason: code.name,
            );
          }
        });

        test('an alarm of no reported code → not offered', () {
          expect(
            capsOf(grblhal.MachineStatus.alarm).intersection(_overrides),
            isEmpty,
          );
        });

        test('error and unknown → not offered', () {
          for (final status in [
            grblhal.MachineStatus.error,
            grblhal.MachineStatus.unknown,
          ]) {
            expect(capsOf(status).intersection(_overrides), isEmpty);
          }
        });
      });

      /// `$X` acts only in an alarm (`system.c`, `disable_lock`).
      test('canClearAlarm → alarm and error alone', () {
        for (final status in grblhal.MachineStatus.values) {
          final offered =
              status == grblhal.MachineStatus.alarm ||
              status == grblhal.MachineStatus.error;
          expect(
            capsOf(status).contains(MachineCapability.canClearAlarm),
            offered,
            reason: status.name,
          );
        }
      });

      test('a pendant leaves the real-time capabilities and withholds '
          'the unlock', () {
        final (_, _, caps) = GrblhalStateAdapter.adapt(
          grblhal.MachineStatus.alarm,
          subcode: homingRequired,
          pendantHoldsInput: true,
        );
        expect(caps, contains(MachineCapability.canAbort));
        expect(caps, containsAll(_overrides));
        expect(caps, isNot(contains(MachineCapability.canClearAlarm)));
      });
    });

    group('exhaustiveness', () {
      test('every MachineStatus value is handled', () {
        for (final status in grblhal.MachineStatus.values) {
          expect(
            () => GrblhalStateAdapter.adapt(status),
            returnsNormally,
            reason: '$status must be handled',
          );
        }
      });

      test('result always has three components', () {
        for (final status in grblhal.MachineStatus.values) {
          final result = GrblhalStateAdapter.adapt(status);
          expect(result.$1, isA<SafetyState>());
          expect(result.$2, isA<ActivityState>());
          expect(result.$3, isA<Set<MachineCapability>>());
        }
      });
    });
  });
}
