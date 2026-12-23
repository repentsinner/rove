import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:system-lifecycle, §spec:machine-state-abstraction — System Lifecycle state machine with decomposed state
void main() {
  group('SystemPhase', () {
    test('has exactly four values', () {
      expect(SystemPhase.values, hasLength(4));
    });

    test('values are disconnected, connecting, initializing, operational', () {
      expect(SystemPhase.values, [
        SystemPhase.disconnected,
        SystemPhase.connecting,
        SystemPhase.initializing,
        SystemPhase.operational,
      ]);
    });
  });

  group('ModeClassification', () {
    test('has exactly three values', () {
      expect(ModeClassification.values, hasLength(3));
    });

    test('values are featureReady, featureActive, restricted', () {
      expect(ModeClassification.values, [
        ModeClassification.featureReady,
        ModeClassification.featureActive,
        ModeClassification.restricted,
      ]);
    });
  });

  group('SystemLifecycle.classifyFromDecomposed', () {
    test('ok + idle is featureReady', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityIdle(),
        ),
        ModeClassification.featureReady,
      );
    });

    test('ok + checking is featureReady', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityChecking(),
        ),
        ModeClassification.featureReady,
      );
    });

    test('ok + executing is featureActive', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityExecuting(context: ExecutionContext.program),
        ),
        ModeClassification.featureActive,
      );
    });

    test('ok + jogging is featureActive', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityJogging(),
        ),
        ModeClassification.featureActive,
      );
    });

    test('ok + holding is featureActive', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityHolding(phase: HoldPhase.complete),
        ),
        ModeClassification.featureActive,
      );
    });

    test('ok + toolChanging is featureActive', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityToolChanging(),
        ),
        ModeClassification.featureActive,
      );
    });

    test('ok + homing is restricted', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyOk(),
          const ActivityHoming(),
        ),
        ModeClassification.restricted,
      );
    });

    test('alarm + idle is restricted', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyAlarm(code: 1),
          const ActivityIdle(),
        ),
        ModeClassification.restricted,
      );
    });

    test('door + idle is restricted', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetyDoor(substate: DoorSubstate.holding),
          const ActivityIdle(),
        ),
        ModeClassification.restricted,
      );
    });

    test('sleep + idle is restricted', () {
      expect(
        SystemLifecycle.classifyFromDecomposed(
          const SafetySleep(),
          const ActivityIdle(),
        ),
        ModeClassification.restricted,
      );
    });
  });

  group('SystemLifecycle constructors', () {
    test('disconnected() has disconnected phase, no state', () {
      final lifecycle = SystemLifecycle.disconnected();
      expect(lifecycle.phase, SystemPhase.disconnected);
      expect(lifecycle.safetyState, isNull);
      expect(lifecycle.activityState, isNull);
      expect(lifecycle.modeClassification, isNull);
      expect(lifecycle.alarmCode, isNull);
    });

    test('connecting() has connecting phase, no state', () {
      final lifecycle = SystemLifecycle.connecting();
      expect(lifecycle.phase, SystemPhase.connecting);
      expect(lifecycle.safetyState, isNull);
      expect(lifecycle.activityState, isNull);
    });

    test('initializing() has initializing phase, no state', () {
      final lifecycle = SystemLifecycle.initializing();
      expect(lifecycle.phase, SystemPhase.initializing);
      expect(lifecycle.safetyState, isNull);
      expect(lifecycle.activityState, isNull);
    });

    test('operational() defaults to ok/idle', () {
      final lifecycle = SystemLifecycle.operational(
        capabilities: const {
          MachineCapability.canJog,
          MachineCapability.canRunProgram,
          MachineCapability.canMdi,
          MachineCapability.canHome,
          MachineCapability.canOverrideFeed,
          MachineCapability.canOverrideRapid,
          MachineCapability.canOverrideSpindle,
        },
      );
      expect(lifecycle.phase, SystemPhase.operational);
      expect(lifecycle.safetyState, isA<SafetyOk>());
      expect(lifecycle.activityState, isA<ActivityIdle>());
      expect(lifecycle.modeClassification, ModeClassification.featureReady);
      expect(lifecycle.alarmCode, isNull);
    });

    test('operational with alarm safety has alarm code', () {
      final lifecycle = SystemLifecycle.operational(
        safetyState: const SafetyAlarm(code: 1),
      );
      expect(lifecycle.safetyState, isA<SafetyAlarm>());
      expect(lifecycle.alarmCode, 1);
      expect(lifecycle.modeClassification, ModeClassification.restricted);
    });

    test('operational with non-alarm safety has null alarm code', () {
      final lifecycle = SystemLifecycle.operational(
        capabilities: const {
          MachineCapability.canJog,
          MachineCapability.canRunProgram,
          MachineCapability.canMdi,
          MachineCapability.canHome,
          MachineCapability.canOverrideFeed,
          MachineCapability.canOverrideRapid,
          MachineCapability.canOverrideSpindle,
        },
      );
      expect(lifecycle.alarmCode, isNull);
    });
  });

  group('SystemLifecycle.isOperational', () {
    test('true for operational phase', () {
      expect(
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
        ).isOperational,
        isTrue,
      );
    });

    test('true for operational alarm', () {
      expect(
        SystemLifecycle.operational(
          safetyState: const SafetyAlarm(code: 1),
        ).isOperational,
        isTrue,
      );
    });

    test('false for disconnected', () {
      expect(SystemLifecycle.disconnected().isOperational, isFalse);
    });

    test('false for connecting', () {
      expect(SystemLifecycle.connecting().isOperational, isFalse);
    });

    test('false for initializing', () {
      expect(SystemLifecycle.initializing().isOperational, isFalse);
    });
  });

  group('SystemLifecycle.isLinkOpen', () {
    test('false before a controller is attached', () {
      expect(SystemLifecycle.disconnected().isLinkOpen, isFalse);
      expect(SystemLifecycle.connecting().isLinkOpen, isFalse);
    });

    test('true once a controller is attached', () {
      expect(SystemLifecycle.initializing().isLinkOpen, isTrue);
      expect(SystemLifecycle.operational().isLinkOpen, isTrue);
    });
  });

  group('SystemLifecycle.isPositionReliable', () {
    group('pre-operational phases are unreliable', () {
      test('disconnected', () {
        expect(SystemLifecycle.disconnected().isPositionReliable, isFalse);
      });
      test('connecting', () {
        expect(SystemLifecycle.connecting().isPositionReliable, isFalse);
      });
      test('initializing', () {
        expect(SystemLifecycle.initializing().isPositionReliable, isFalse);
      });
    });

    group('operational non-alarm states', () {
      test('idle is reliable', () {
        expect(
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
          ).isPositionReliable,
          isTrue,
        );
      });

      test('executing is reliable', () {
        expect(
          SystemLifecycle.operational(
            activityState: const ActivityExecuting(
              context: ExecutionContext.program,
            ),
          ).isPositionReliable,
          isTrue,
        );
      });

      test('holding is reliable', () {
        expect(
          SystemLifecycle.operational(
            activityState: const ActivityHolding(phase: HoldPhase.complete),
          ).isPositionReliable,
          isTrue,
        );
      });

      test('homing is unreliable', () {
        expect(
          SystemLifecycle.operational(
            activityState: const ActivityHoming(),
          ).isPositionReliable,
          isFalse,
        );
      });
    });

    group('alarm codes that lose position', () {
      for (final code in [1, 3, 6, 7, 8, 9, 11]) {
        test('alarm $code loses position', () {
          final lifecycle = SystemLifecycle.operational(
            safetyState: SafetyAlarm(code: code),
          );
          expect(lifecycle.isPositionReliable, isFalse);
        });
      }
    });

    group('alarm codes that retain position', () {
      for (final code in [
        2,
        4,
        5,
        10,
        12,
        13,
        14,
        15,
        16,
        17,
        18,
        19,
        20,
        21,
      ]) {
        test('alarm $code retains position', () {
          final lifecycle = SystemLifecycle.operational(
            safetyState: SafetyAlarm(code: code),
          );
          expect(lifecycle.isPositionReliable, isTrue);
        });
      }
    });

    // A code the table does not know says nothing about the position.
    test('alarm with an unknown code is unreliable', () {
      final lifecycle = SystemLifecycle.operational(
        safetyState: const SafetyAlarm(code: 99),
      );
      expect(lifecycle.isPositionReliable, isFalse);
    });

    // An e-stop can stop the axes mid-move and lose steps.
    test('e-stop is unreliable', () {
      final lifecycle = SystemLifecycle.operational(
        safetyState: const SafetyEStop(recovery: EStopRecovery.reset),
      );
      expect(lifecycle.isPositionReliable, isFalse);
    });

    test('alarm with no code is unreliable', () {
      final lifecycle = SystemLifecycle.operational(
        safetyState: const SafetyAlarm(),
      );
      expect(lifecycle.isPositionReliable, isFalse);
    });
  });

  group('SystemLifecycle equality', () {
    test('same phase disconnected are equal', () {
      expect(
        SystemLifecycle.disconnected(),
        equals(SystemLifecycle.disconnected()),
      );
    });

    test('same operational state are equal', () {
      expect(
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
        equals(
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
    });

    test('different phases are not equal', () {
      expect(
        SystemLifecycle.disconnected(),
        isNot(equals(SystemLifecycle.connecting())),
      );
    });

    test('different operational states are not equal', () {
      expect(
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
        isNot(
          equals(
            SystemLifecycle.operational(
              activityState: const ActivityExecuting(
                context: ExecutionContext.program,
              ),
            ),
          ),
        ),
      );
    });

    test('same alarm with same code are equal', () {
      expect(
        SystemLifecycle.operational(safetyState: const SafetyAlarm(code: 1)),
        equals(
          SystemLifecycle.operational(safetyState: const SafetyAlarm(code: 1)),
        ),
      );
    });

    test('same alarm with different codes are not equal', () {
      expect(
        SystemLifecycle.operational(safetyState: const SafetyAlarm(code: 1)),
        isNot(
          equals(
            SystemLifecycle.operational(
              safetyState: const SafetyAlarm(code: 2),
            ),
          ),
        ),
      );
    });
  });

  /// @spec §spec:profile-readiness — the binding to a profile is fixed for
  /// the live session
  group('SystemLifecycle.mayChangeActiveProfile', () {
    test('holds only while disconnected', () {
      final lifecycles = {
        SystemLifecycle.disconnected(): true,
        SystemLifecycle.connecting(): false,
        SystemLifecycle.initializing(): false,
        SystemLifecycle.operational(): false,
        SystemLifecycle.operational(safetyState: const SafetyAlarm(code: 1)):
            false,
      };
      expect(lifecycles.keys.map((l) => l.phase).toSet(), SystemPhase.values);

      for (final MapEntry(key: lifecycle, value: expected)
          in lifecycles.entries) {
        expect(
          lifecycle.mayChangeActiveProfile,
          expected,
          reason: '$lifecycle',
        );
      }
    });
  });
}
