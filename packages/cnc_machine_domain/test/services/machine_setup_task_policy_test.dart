import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

const List<SafetyState> _safetyStates = [
  SafetyOk(),
  SafetyAlarm(),
  SafetyAlarm(code: 9),
  SafetyEStop(recovery: EStopRecovery.reset),
];

final Point _zero = Point.xyz(0.0, 0.0, 0.0);
final Point _nonZero = Point.xyz(0.0, 0.0, 12.5);

/// A fixture offset not yet reported, reported as zero, and reported as
/// set.
final List<Point?> _offsets = [null, _zero, _nonZero];

/// A tool length offset not yet reported, zero, and non-zero.
const List<double?> _toolLengthOffsets = [null, 0.0, 1.5];

/// A tool number not yet reported, no tool, and a loaded tool.
const List<int?> _toolNumbers = [null, 0, 3];

/// No mode reported, and each tool change mode.
const List<ToolChangeMode?> _toolChangeModes = [null, ...ToolChangeMode.values];

const WellKnownDestination _disabledSetter = WellKnownDestination(
  kind: WellKnownDestinationKind.toolSetter,
  label: 'Tool Setter',
);

const WellKnownDestination _enabledSetterWithoutPosition = WellKnownDestination(
  kind: WellKnownDestinationKind.toolSetter,
  label: 'Tool Setter',
  enabled: true,
);

final WellKnownDestination _enabledSetterWithPosition = WellKnownDestination(
  kind: WellKnownDestinationKind.toolSetter,
  label: 'Tool Setter',
  enabled: true,
  coordinates: _nonZero,
);

/// No active profile, and each state of the profile's tool setter.
final List<WellKnownDestination?> _toolSetters = [
  null,
  _disabledSetter,
  _enabledSetterWithoutPosition,
  _enabledSetterWithPosition,
];

bool _autonomous(ToolChangeMode? mode) =>
    mode == ToolChangeMode.semiAutomatic || mode == ToolChangeMode.automatic;

bool _isZero(Point offset) =>
    offset.x == 0.0 && offset.y == 0.0 && offset.z == 0.0;

void main() {
  group('MachineSetupTaskPolicy.alarmTask', () {
    test('holds exactly while an open link is in alarm and ungated', () {
      for (final phase in SystemPhase.values) {
        for (final safetyState in <SafetyState?>[null, ..._safetyStates]) {
          for (final gated in [false, true]) {
            final task = MachineSetupTaskPolicy.alarmTask(
              phase: phase,
              safetyState: safetyState,
              initializationCommandGated: gated,
            );

            final linkOpen =
                phase == SystemPhase.initializing ||
                phase == SystemPhase.operational;
            final expectedId = !linkOpen || gated
                ? null
                : switch (safetyState) {
                    SafetyAlarm() => UserTaskIds.stateMachineAlarm,
                    SafetyEStop() => UserTaskIds.stateEStop,
                    _ => null,
                  };
            expect(
              task?.id,
              expectedId,
              reason: 'phase=$phase safety=$safetyState gated=$gated',
            );
          }
        }
      }
    });

    group('in an e-stop', () {
      UserTask eStopTask({
        EStopRecovery recovery = EStopRecovery.reset,
        bool? inputAsserted,
        SystemPhase phase = SystemPhase.operational,
      }) => MachineSetupTaskPolicy.alarmTask(
        phase: phase,
        safetyState: SafetyEStop(
          recovery: recovery,
          inputAsserted: inputAsserted,
        ),
        initializationCommandGated: false,
      )!;

      test('offers no unlock or homing, and is not dismissible', () {
        for (final recovery in EStopRecovery.values) {
          for (final inputAsserted in [null, false, true]) {
            final task = eStopTask(
              recovery: recovery,
              inputAsserted: inputAsserted,
            );

            expect(
              task.actions.map((action) => action.command),
              everyElement(
                isNot(anyOf(isA<UnlockCommand>(), isA<HomingCommand>())),
              ),
            );
            expect(task.dismissible, isFalse);
            expect(
              task.actions.map((action) => action.type),
              isNot(contains(UserTaskActionType.dismiss)),
            );
          }
        }
      });

      test('tells the operator to release the switch only while the input '
          'is asserted', () {
        expect(eStopTask(inputAsserted: true).description, contains('Release'));
        // LinuxCNC starts in a software e-stop and does not report the
        // input; grblHAL reports a released input.
        for (final inputAsserted in [null, false]) {
          final task = eStopTask(inputAsserted: inputAsserted);
          expect(task.description, isNot(contains('Release')));
          expect(task.description, contains('in e-stop'));
        }
      });

      // grblHAL holds an e-stop alarm through the release of the switch
      // and clears it on a reset.
      test('resets the controller when a reset clears it', () {
        final action = eStopTask().defaultAction;

        expect(action.type, UserTaskActionType.machineCommand);
        expect(action.command, isA<SoftResetCommand>());
      });

      // LinuxCNC folds the e-stop reset into enabling the machine
      // (§spec:machine-enable-power-control). The backend names it, so it
      // holds before the lifecycle reports any capability.
      test('enables the machine when enabling clears it, in every open '
          'phase', () {
        for (final phase in [
          SystemPhase.initializing,
          SystemPhase.operational,
        ]) {
          final action = eStopTask(
            recovery: EStopRecovery.enable,
            phase: phase,
          ).defaultAction;

          expect(action.type, UserTaskActionType.applicationAction);
          expect(
            action.applicationActionId,
            ApplicationActionId.enableMachine,
            reason: '$phase',
          );
        }
      });
    });

    test('carries the alarm code the controller reports', () {
      final task = MachineSetupTaskPolicy.alarmTask(
        phase: SystemPhase.operational,
        safetyState: const SafetyAlarm(code: 9),
        initializationCommandGated: false,
      );

      expect(task?.id, UserTaskIds.stateMachineAlarm);
      expect(task?.source, UserTaskSource.machineState);
      expect(task?.payload, const AlarmPayload(alarmCode: 9));
    });

    /// @spec §spec:code-aware-recovery — The task offers the recovery
    /// action valid for the alarm code, and both when the code is unknown.
    test('offers the recovery action valid for the alarm code', () {
      List<String> actionIds(int? code) => MachineSetupTaskPolicy.alarmTask(
        phase: SystemPhase.operational,
        safetyState: SafetyAlarm(code: code),
        initializationCommandGated: false,
      )!.actions.map((action) => action.id).toList();

      // Codes after which the position is lost.
      for (final code in [1, 3, 6, 7, 8, 9, 11]) {
        expect(actionIds(code), ['home_alarm'], reason: 'code=$code');
      }
      for (final code in [2, 4, 5, 10, 12, 13, 14]) {
        expect(actionIds(code), ['unlock_alarm'], reason: 'code=$code');
      }
      expect(actionIds(null), containsAll(['home_alarm', 'unlock_alarm']));
    });
  });

  group('MachineSetupTaskPolicy.controllerModeTasks', () {
    test('raises the pendant task while the link is open', () {
      for (final phase in [SystemPhase.initializing, SystemPhase.operational]) {
        final tasks = MachineSetupTaskPolicy.controllerModeTasks(
          phase: phase,
          mpgMode: true,
        );

        expect(tasks.map((task) => task.id), [
          UserTaskIds.machineStatePendantMode,
        ], reason: phase.name);
      }
    });

    test('raises nothing while the link is closed', () {
      for (final phase in [SystemPhase.disconnected, SystemPhase.connecting]) {
        final tasks = MachineSetupTaskPolicy.controllerModeTasks(
          phase: phase,
          mpgMode: true,
          reportInches: true,
        );

        expect(tasks, isEmpty, reason: phase.name);
      }
    });
  });

  group('MachineSetupTaskPolicy.sanityTasks', () {
    test('each task holds exactly while its condition holds', () {
      for (final phase in SystemPhase.values) {
        for (final g92 in _offsets) {
          for (final g30 in _offsets) {
            for (final tlo in _toolLengthOffsets) {
              for (final toolNumber in _toolNumbers) {
                for (final toolChangeMode in _toolChangeModes) {
                  for (final toolSetter in _toolSetters) {
                    final ids = MachineSetupTaskPolicy.sanityTasks(
                      phase: phase,
                      g92Offset: g92,
                      toolChangePosition: g30,
                      toolLengthOffset: tlo,
                      toolNumber: toolNumber,
                      toolChangeMode: toolChangeMode,
                      toolSetter: toolSetter,
                    ).map((task) => task.id).toSet();

                    final operational = phase == SystemPhase.operational;
                    final positionMissing =
                        toolSetter != null &&
                        toolSetter.enabled &&
                        toolSetter.coordinates == null;
                    final expected = {
                      if (operational && g92 != null && !_isZero(g92))
                        UserTaskIds.sanityG92Offset,
                      if (operational && g30 != null && _isZero(g30))
                        UserTaskIds.sanityToolChangePosition,
                      if (operational &&
                          tlo != null &&
                          tlo != 0.0 &&
                          toolNumber == 0)
                        UserTaskIds.sanityTloWithoutTool,
                      if (operational && _autonomous(toolChangeMode))
                        UserTaskIds.probeSettingsAutonomousMode,
                      if (operational && positionMissing)
                        UserTaskIds.tlsPositionMissing,
                      if (operational &&
                          positionMissing &&
                          _autonomous(toolChangeMode))
                        UserTaskIds.tlsG593ImportAvailable,
                    };
                    expect(
                      ids,
                      expected,
                      reason:
                          'phase=$phase g92=$g92 g30=$g30 tlo=$tlo '
                          'tool=$toolNumber '
                          'mode=$toolChangeMode '
                          'setter=$toolSetter',
                    );
                  }
                }
              }
            }
          }
        }
      }
    });

    /// @spec §spec:closed-set-value-typing
    test('each task carries the value its condition turns on', () {
      final tasks = MachineSetupTaskPolicy.sanityTasks(
        phase: SystemPhase.operational,
        toolChangePosition: _zero,
        toolLengthOffset: 1.5,
        toolNumber: 0,
        toolChangeMode: ToolChangeMode.automatic,
        toolSetter: _enabledSetterWithoutPosition,
      );

      expect(
        {for (final task in tasks) task.id: task.payload},
        {
          UserTaskIds.sanityToolChangePosition: null,
          UserTaskIds.sanityTloWithoutTool: const ToolLengthOffsetPayload(
            offset: 1.5,
          ),
          UserTaskIds.probeSettingsAutonomousMode: const ToolChangeModePayload(
            mode: ToolChangeMode.automatic,
          ),
          UserTaskIds.tlsPositionMissing: null,
          UserTaskIds.tlsG593ImportAvailable: const ToolChangeModePayload(
            mode: ToolChangeMode.automatic,
          ),
        },
      );
    });

    test('every task belongs to the sanity check source', () {
      final tasks = MachineSetupTaskPolicy.sanityTasks(
        phase: SystemPhase.operational,
        g92Offset: _nonZero,
        toolChangePosition: _zero,
        toolLengthOffset: 1.5,
        toolNumber: 0,
        toolChangeMode: ToolChangeMode.semiAutomatic,
        toolSetter: _enabledSetterWithoutPosition,
      );

      expect(tasks, hasLength(6));
      expect(tasks.map((task) => task.source).toSet(), {
        UserTaskSource.sanityCheck,
      });
    });

    /// @spec §spec:probing-tool-length — Warn when the controller probes
    /// on its own.
    test('the tool change mode task names the mode and the setting', () {
      for (final (mode, label) in [
        (ToolChangeMode.semiAutomatic, 'Semi-Automatic'),
        (ToolChangeMode.automatic, 'Automatic'),
      ]) {
        final task = MachineSetupTaskPolicy.sanityTasks(
          phase: SystemPhase.operational,
          toolChangeMode: mode,
        ).single;

        expect(task.id, UserTaskIds.probeSettingsAutonomousMode);
        expect(task.type, UserTaskType.warning);
        expect(task.title, contains(label));
        expect(task.description, contains(r'$341'));
        expect(task.payload, ToolChangeModePayload(mode: mode));
      }
    });

    test('the G92 task shows the offset at the DRO precision', () {
      // A scaled inch offset carries float noise below a micron.
      final task = MachineSetupTaskPolicy.sanityTasks(
        phase: SystemPhase.operational,
        g92Offset: Point.xyz(2.5400000000000005, 0.0, -1.0),
      ).single;

      expect(task.description, contains('X=2.540, Y=0.000, Z=-1.000'));
      expect(
        task.payload,
        const CoordinateOffsetPayload(x: 2.54, y: 0.0, z: -1.0),
      );
    });

    test('the tool length offset task shows the offset at the DRO '
        'precision', () {
      // A scaled inch offset carries float noise below a micron.
      final task = MachineSetupTaskPolicy.sanityTasks(
        phase: SystemPhase.operational,
        toolLengthOffset: 2.5400000000000005,
        toolNumber: 0,
      ).single;

      expect(task.description, contains('offset of 2.540 is active'));
      expect(task.payload, const ToolLengthOffsetPayload(offset: 2.54));
    });

    test('the G92 task offers to clear the offset', () {
      final task = MachineSetupTaskPolicy.sanityTasks(
        phase: SystemPhase.operational,
        g92Offset: _nonZero,
      ).single;

      expect(
        task.payload,
        const CoordinateOffsetPayload(x: 0.0, y: 0.0, z: 12.5),
      );
      expect(
        task.additionalActions.single.applicationActionId,
        ApplicationActionId.clearG92Offset,
      );
    });
  });
}
