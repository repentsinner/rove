import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:machine-state-abstraction — Machine State Abstraction
void main() {
  group('SafetyState', () {
    group('SafetyOk', () {
      test('equality', () {
        expect(const SafetyOk(), equals(const SafetyOk()));
      });

      test('props are empty', () {
        expect(const SafetyOk().props, isEmpty);
      });
    });

    group('SafetyAlarm', () {
      test('equality with same code', () {
        expect(const SafetyAlarm(code: 1), equals(const SafetyAlarm(code: 1)));
      });

      test('inequality with different code', () {
        expect(
          const SafetyAlarm(code: 1),
          isNot(equals(const SafetyAlarm(code: 2))),
        );
      });

      test('equality with null code', () {
        expect(const SafetyAlarm(), equals(const SafetyAlarm()));
      });

      test('inequality null vs non-null code', () {
        expect(const SafetyAlarm(), isNot(equals(const SafetyAlarm(code: 1))));
      });

      test('props contain code', () {
        expect(const SafetyAlarm(code: 5).props, [5]);
      });
    });

    group('SafetyEStop', () {
      test('equality', () {
        expect(
          const SafetyEStop(recovery: EStopRecovery.reset),
          equals(const SafetyEStop(recovery: EStopRecovery.reset)),
        );
      });

      test('props are the recovery and the input', () {
        expect(
          const SafetyEStop(
            recovery: EStopRecovery.reset,
            inputAsserted: true,
          ).props,
          [EStopRecovery.reset, true],
        );
      });
    });

    group('SafetyDoor', () {
      test('equality with same substate', () {
        expect(
          const SafetyDoor(substate: DoorSubstate.holding),
          equals(const SafetyDoor(substate: DoorSubstate.holding)),
        );
      });

      test('inequality with different substate', () {
        expect(
          const SafetyDoor(substate: DoorSubstate.holding),
          isNot(equals(const SafetyDoor(substate: DoorSubstate.closed))),
        );
      });

      test('props contain substate', () {
        expect(const SafetyDoor(substate: DoorSubstate.parking).props, [
          DoorSubstate.parking,
        ]);
      });
    });

    group('SafetySleep', () {
      test('equality', () {
        expect(const SafetySleep(), equals(const SafetySleep()));
      });

      test('props are empty', () {
        expect(const SafetySleep().props, isEmpty);
      });
    });

    test('sealed subtypes are exhaustive', () {
      // Verify all five safety states can be created and are distinct.
      final states = <SafetyState>[
        const SafetyOk(),
        const SafetyAlarm(code: 1),
        const SafetyEStop(recovery: EStopRecovery.reset),
        const SafetyDoor(substate: DoorSubstate.holding),
        const SafetySleep(),
      ];
      expect(states.toSet(), hasLength(5));
    });

    test('different subtypes are not equal', () {
      expect(const SafetyOk(), isNot(equals(const SafetyAlarm())));
      expect(
        const SafetyOk(),
        isNot(equals(const SafetyEStop(recovery: EStopRecovery.reset))),
      );
      expect(const SafetyOk(), isNot(equals(const SafetySleep())));
      expect(
        const SafetyOk(),
        isNot(equals(const SafetyDoor(substate: DoorSubstate.holding))),
      );
    });
  });

  group('DoorSubstate', () {
    test('has exactly four values', () {
      expect(DoorSubstate.values, hasLength(4));
    });

    test('values are holding, closed, retracting, parking', () {
      expect(DoorSubstate.values, [
        DoorSubstate.holding,
        DoorSubstate.closed,
        DoorSubstate.retracting,
        DoorSubstate.parking,
      ]);
    });
  });

  group('ActivityState', () {
    group('ActivityIdle', () {
      test('equality', () {
        expect(const ActivityIdle(), equals(const ActivityIdle()));
      });

      test('props are empty', () {
        expect(const ActivityIdle().props, isEmpty);
      });
    });

    group('ActivityExecuting', () {
      test('equality with same context', () {
        expect(
          const ActivityExecuting(context: ExecutionContext.program),
          equals(const ActivityExecuting(context: ExecutionContext.program)),
        );
      });

      test('inequality with different context', () {
        expect(
          const ActivityExecuting(context: ExecutionContext.program),
          isNot(equals(const ActivityExecuting(context: ExecutionContext.mdi))),
        );
      });

      test('props contain context', () {
        expect(const ActivityExecuting(context: ExecutionContext.mdi).props, [
          ExecutionContext.mdi,
        ]);
      });
    });

    group('ActivityHolding', () {
      test('equality with same phase', () {
        expect(
          const ActivityHolding(phase: HoldPhase.complete),
          equals(const ActivityHolding(phase: HoldPhase.complete)),
        );
      });

      test('inequality with different phase', () {
        expect(
          const ActivityHolding(phase: HoldPhase.decelerating),
          isNot(equals(const ActivityHolding(phase: HoldPhase.complete))),
        );
      });

      test('props contain phase', () {
        expect(const ActivityHolding(phase: HoldPhase.decelerating).props, [
          HoldPhase.decelerating,
        ]);
      });
    });

    group('ActivityJogging', () {
      test('equality', () {
        expect(const ActivityJogging(), equals(const ActivityJogging()));
      });
    });

    group('ActivityHoming', () {
      test('equality', () {
        expect(const ActivityHoming(), equals(const ActivityHoming()));
      });
    });

    group('ActivityChecking', () {
      test('equality', () {
        expect(const ActivityChecking(), equals(const ActivityChecking()));
      });
    });

    group('ActivityToolChanging', () {
      test('equality', () {
        expect(
          const ActivityToolChanging(),
          equals(const ActivityToolChanging()),
        );
      });
    });

    group('ActivityWaiting', () {
      test('equality with same reason', () {
        expect(
          const ActivityWaiting(reason: 'M66'),
          equals(const ActivityWaiting(reason: 'M66')),
        );
      });

      test('inequality with different reason', () {
        expect(
          const ActivityWaiting(reason: 'M66'),
          isNot(equals(const ActivityWaiting(reason: 'other'))),
        );
      });

      test('equality with null reason', () {
        expect(const ActivityWaiting(), equals(const ActivityWaiting()));
      });

      test('props contain reason', () {
        expect(const ActivityWaiting(reason: 'M66').props, ['M66', null]);
      });

      test('equality with same waitReason', () {
        expect(
          const ActivityWaiting(waitReason: WaitReason.motion),
          equals(const ActivityWaiting(waitReason: WaitReason.motion)),
        );
      });

      test('inequality with different waitReason', () {
        expect(
          const ActivityWaiting(waitReason: WaitReason.motion),
          isNot(equals(const ActivityWaiting(waitReason: WaitReason.io))),
        );
      });

      test('props contain waitReason', () {
        expect(const ActivityWaiting(waitReason: WaitReason.spindle).props, [
          null,
          WaitReason.spindle,
        ]);
      });
    });

    test('sealed subtypes are exhaustive', () {
      final states = <ActivityState>[
        const ActivityIdle(),
        const ActivityExecuting(context: ExecutionContext.program),
        const ActivityHolding(phase: HoldPhase.complete),
        const ActivityJogging(),
        const ActivityHoming(),
        const ActivityChecking(),
        const ActivityToolChanging(),
        const ActivityWaiting(),
      ];
      expect(states.toSet(), hasLength(8));
    });

    test('different subtypes are not equal', () {
      expect(const ActivityIdle(), isNot(equals(const ActivityJogging())));
      expect(const ActivityIdle(), isNot(equals(const ActivityHoming())));
      expect(const ActivityIdle(), isNot(equals(const ActivityChecking())));
      expect(const ActivityIdle(), isNot(equals(const ActivityToolChanging())));
    });
  });

  group('WaitReason', () {
    test('has exactly five values', () {
      expect(WaitReason.values, hasLength(5));
    });

    test('values are motion, io, spindle, dwell, systemCommand', () {
      expect(WaitReason.values, [
        WaitReason.motion,
        WaitReason.io,
        WaitReason.spindle,
        WaitReason.dwell,
        WaitReason.systemCommand,
      ]);
    });

    test('each value carries an operator-facing label', () {
      expect(WaitReason.motion.label, 'Waiting for motion');
      expect(WaitReason.io.label, 'Waiting for I/O');
      expect(WaitReason.spindle.label, 'Waiting for spindle');
      expect(WaitReason.dwell.label, 'Dwell');
      expect(WaitReason.systemCommand.label, 'Waiting for system command');
    });
  });

  group('HoldPhase', () {
    test('has exactly two values', () {
      expect(HoldPhase.values, hasLength(2));
    });

    test('values are decelerating, complete', () {
      expect(HoldPhase.values, [HoldPhase.decelerating, HoldPhase.complete]);
    });
  });

  group('ExecutionContext', () {
    test('has exactly two values', () {
      expect(ExecutionContext.values, hasLength(2));
    });

    test('values are program, mdi', () {
      expect(ExecutionContext.values, [
        ExecutionContext.program,
        ExecutionContext.mdi,
      ]);
    });
  });

  group('MachineCapability', () {
    test('has exactly 17 values', () {
      expect(MachineCapability.values, hasLength(17));
    });

    test('all expected values exist', () {
      expect(MachineCapability.values, [
        MachineCapability.canJog,
        MachineCapability.canRunProgram,
        MachineCapability.canMdi,
        MachineCapability.canPause,
        MachineCapability.canResume,
        MachineCapability.canAbort,
        MachineCapability.canOverrideFeed,
        MachineCapability.canOverrideRapid,
        MachineCapability.canOverrideSpindle,
        MachineCapability.canClearAlarm,
        MachineCapability.canHome,
        MachineCapability.canSetWorkOffset,
        MachineCapability.canPowerOn,
        MachineCapability.canPowerOff,
        MachineCapability.canManualSpindle,
        MachineCapability.canManualCoolant,
        MachineCapability.canOverrideLimits,
      ]);
    });

    test('Set<MachineCapability> supports contains checks', () {
      const capabilities = {
        MachineCapability.canJog,
        MachineCapability.canHome,
      };
      expect(capabilities.contains(MachineCapability.canJog), isTrue);
      expect(capabilities.contains(MachineCapability.canRunProgram), isFalse);
    });

    test('empty set represents no capabilities', () {
      const capabilities = <MachineCapability>{};
      expect(capabilities.contains(MachineCapability.canJog), isFalse);
    });
  });
}
