import 'package:gcode_core/gcode_core.dart';

import '../entities/machine_configuration.dart';
import '../entities/machine_state.dart';
import '../entities/system_lifecycle.dart';
import '../entities/user_task.dart';
import '../entities/user_task_payload.dart';
import '../value_objects/destination.dart';

/// The machine and setup condition tasks, as pure decisions
/// (§spec:derived-state).
///
/// Each function takes the current facts and returns the tasks whose
/// conditions hold. It holds no state, so no earlier report can outlive
/// its condition. The caller gathers the facts and replaces the tasks it
/// reported before.
abstract final class MachineSetupTaskPolicy {
  /// Returns the alarm task while the link is open and the controller is
  /// in alarm, and the e-stop task while it is in an e-stop.
  ///
  /// [safetyState] is the controller's safety state as the lifecycle
  /// last saw it. An e-stop is presented apart from an alarm
  /// (§spec:machine-state-abstraction): an unlock or homing cannot clear
  /// it.
  ///
  /// While [initializationCommandGated] holds, the backend's
  /// initialization reports the state that blocks it, and this task
  /// would add a second. A grblHAL alarm does not block it, so in alarm
  /// this is the one alarm task (§spec:system-lifecycle).
  static UserTask? alarmTask({
    required SystemPhase phase,
    required SafetyState? safetyState,
    required bool initializationCommandGated,
  }) {
    final linkOpen =
        phase == SystemPhase.initializing || phase == SystemPhase.operational;
    if (!linkOpen || initializationCommandGated) return null;
    return switch (safetyState) {
      SafetyAlarm(:final code) => UserTaskFactory.stateMachineAlarm(code: code),
      final SafetyEStop eStop => UserTaskFactory.stateEStop(eStop),
      _ => null,
    };
  }

  /// Returns the tasks for a controller mode that withholds motion while
  /// the link is open (§spec:machine-state-abstraction).
  ///
  /// [mpgMode] is whether a pendant holds the controller's input, so the
  /// controller reads none of the lines this application sends.
  /// [reportInches] is whether the controller reports positions in
  /// inches, which every position the application plans from reads as
  /// millimetres. A null fact raises no task.
  static List<UserTask> controllerModeTasks({
    required SystemPhase phase,
    bool? mpgMode,
    bool? reportInches,
  }) {
    final linkOpen =
        phase == SystemPhase.initializing || phase == SystemPhase.operational;
    if (!linkOpen) return const [];
    return [
      if (mpgMode ?? false) _pendantMode(),
      if (reportInches ?? false) _inchReports(),
    ];
  }

  static UserTask _pendantMode() => UserTask(
    id: UserTaskIds.machineStatePendantMode,
    type: UserTaskType.warning,
    source: UserTaskSource.machineState,
    title: 'Pendant Has Control',
    description:
        'The controller is in MPG mode and ignores commands from Rove, so '
        'jogging, homing, and running a program are unavailable. Switch '
        'the pendant off MPG mode to control the machine from Rove.',
    defaultAction: dismissAction,
  );

  static UserTask _inchReports() => UserTask(
    id: UserTaskIds.machineStateInchReports,
    type: UserTaskType.warning,
    source: UserTaskSource.machineState,
    title: 'Controller Reports Inches',
    description:
        r'The controller reports positions in inches ($13=1), and Rove '
        'plans motion in millimetres, so jogging and running a program are '
        r'unavailable. Set $13=0 to report in millimetres.',
    defaultAction: dismissAction,
  );

  /// Returns the sanity check tasks that hold for an operational machine.
  ///
  /// A null fact is one the controller or profile has not supplied, and
  /// raises no task. [g92Offset] and [toolChangePosition] are the G92 and
  /// G30 fixture offsets, [toolNumber] is zero when no tool is loaded,
  /// [toolChangeMode] is the controller's configured mode, and
  /// [toolSetter] is the active profile's tool setter destination.
  /// [machineUnitsReported] is false when the controller reports no units
  /// for its lengths, and null for a backend whose lengths need none.
  static List<UserTask> sanityTasks({
    required SystemPhase phase,
    bool? machineUnitsReported,
    Point? g92Offset,
    Point? toolChangePosition,
    double? toolLengthOffset,
    int? toolNumber,
    ToolChangeMode? toolChangeMode,
    WellKnownDestination? toolSetter,
  }) {
    if (phase != SystemPhase.operational) return const [];

    // In these modes the controller runs its own probe sequence at a
    // tool change and takes the tool setter location from G59.3.
    final autonomous =
        toolChangeMode == ToolChangeMode.semiAutomatic ||
        toolChangeMode == ToolChangeMode.automatic;
    final setterPositionMissing =
        toolSetter != null &&
        toolSetter.enabled &&
        toolSetter.coordinates == null;

    return [
      if (machineUnitsReported == false) _machineUnitsUnknown(),
      if (g92Offset != null && !_isZero(g92Offset)) _g92Offset(g92Offset),
      // G28 has no such task: its all-zero default is also the
      // recommended value.
      if (toolChangePosition != null && _isZero(toolChangePosition))
        _toolChangePositionNotSet(),
      if (toolLengthOffset != null &&
          toolLengthOffset != 0.0 &&
          toolNumber == 0)
        _toolLengthOffsetWithoutTool(toolLengthOffset),
      if (autonomous) _autonomousToolChangeMode(toolChangeMode!),
      if (setterPositionMissing) _toolSetterPositionMissing(),
      if (setterPositionMissing && autonomous)
        _g593ImportAvailable(toolChangeMode!),
    ];
  }

  static bool _isZero(Point offset) =>
      offset.x == 0.0 && offset.y == 0.0 && offset.z == 0.0;

  /// Fractional places of a coordinate in task text: the DRO's precision
  /// (`CncLayoutConstants.coordinatePrecision`). Rounding the payload too
  /// keeps float noise below it from making a new task occurrence.
  static const int _coordinatePlaces = 3;

  static String _coordinate(double value) =>
      value.toStringAsFixed(_coordinatePlaces);

  static UserTask _g92Offset(Point offset) => UserTask(
    id: UserTaskIds.sanityG92Offset,
    type: UserTaskType.info,
    source: UserTaskSource.sanityCheck,
    title: 'G92 Offset Active',
    description:
        'A G92 coordinate offset is active '
        '(X=${_coordinate(offset.x)}, Y=${_coordinate(offset.y)}, '
        'Z=${_coordinate(offset.z)}). '
        'G92 applies a global shift across all work coordinate systems. '
        'If unintentional, clear it with G92.1.',
    payload: CoordinateOffsetPayload(
      x: double.parse(_coordinate(offset.x)),
      y: double.parse(_coordinate(offset.y)),
      z: double.parse(_coordinate(offset.z)),
    ),
    defaultAction: dismissAction,
    additionalActions: const [
      UserTaskAction(
        id: 'clear_g92',
        label: 'Clear (G92.1)',
        type: UserTaskActionType.applicationAction,
        applicationActionId: ApplicationActionId.clearG92Offset,
      ),
    ],
  );

  static UserTask _toolChangePositionNotSet() => UserTask(
    id: UserTaskIds.sanityToolChangePosition,
    type: UserTaskType.info,
    source: UserTaskSource.sanityCheck,
    title: 'Tool Change Position Not Set',
    description:
        'Tool Change (G30) position is all-zero, which typically '
        'means it was never set. Jog to your preferred tool change '
        'location and set it with G30.1.',
    defaultAction: dismissAction,
  );

  /// Warns that the controller's lengths have no known scale
  /// (§spec:linuxcnc-backend), so Rove shows no position and refuses jogs.
  static UserTask _machineUnitsUnknown() => UserTask(
    id: UserTaskIds.sanityMachineUnitsUnknown,
    type: UserTaskType.warning,
    source: UserTaskSource.sanityCheck,
    title: 'Controller Units Unknown',
    description:
        'The controller did not report its linear units, so Rove shows no '
        'position and will not jog. Update the controller bridge, then '
        'reconnect.',
    defaultAction: dismissAction,
  );

  static UserTask _toolLengthOffsetWithoutTool(double offset) => UserTask(
    id: UserTaskIds.sanityTloWithoutTool,
    type: UserTaskType.info,
    source: UserTaskSource.sanityCheck,
    title: 'Stale Tool Length Offset',
    description:
        'A tool length offset of ${_coordinate(offset)} is active but no '
        'tool is loaded '
        '(T0). This may be left over from a previous session. '
        'Verify the TLO is intentional before running a program.',
    payload: ToolLengthOffsetPayload(offset: double.parse(_coordinate(offset))),
    defaultAction: dismissAction,
  );

  /// Warns that the controller probes on its own at a tool change
  /// (§spec:probing-tool-length). That bypasses sender-side
  /// pre-visualization, double-tap accuracy, and dust shoe integration.
  static UserTask _autonomousToolChangeMode(ToolChangeMode mode) {
    final modeLabel = mode.displayName;
    return UserTask(
      id: UserTaskIds.probeSettingsAutonomousMode,
      type: UserTaskType.warning,
      source: UserTaskSource.sanityCheck,
      title: 'Tool Change Mode: $modeLabel',
      description:
          'The controller is set to $modeLabel tool change mode, which '
          'performs autonomous probe sequences. Rove requires manual mode '
          'for sender-side probe control with pre-visualization and '
          'double-tap accuracy. Change \$341 to 1 (Manual) in controller '
          'settings.',
      payload: ToolChangeModePayload(mode: mode),
      defaultAction: dismissAction,
    );
  }

  /// Warns that tool changes cannot navigate to the tool setter
  /// (§spec:named-destinations).
  static UserTask _toolSetterPositionMissing() => UserTask(
    id: UserTaskIds.tlsPositionMissing,
    type: UserTaskType.warning,
    source: UserTaskSource.sanityCheck,
    title: 'Tool Setter Position Not Configured',
    description:
        'The Tool Setter destination is enabled but has no '
        'coordinates configured. Set the Tool Setter position in '
        'Settings so Rove can navigate to it during tool changes.',
    defaultAction: dismissAction,
  );

  static UserTask _g593ImportAvailable(ToolChangeMode mode) => UserTask(
    id: UserTaskIds.tlsG593ImportAvailable,
    type: UserTaskType.info,
    source: UserTaskSource.sanityCheck,
    title: 'G59.3 Tool Setter Import Available',
    description:
        'The controller uses G59.3 as the tool setter location '
        '(${mode.displayName} tool change mode). Rove can '
        'import these coordinates into the Tool Setter '
        'destination.',
    payload: ToolChangeModePayload(mode: mode),
    defaultAction: dismissAction,
  );
}
