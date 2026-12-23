/// Typed machine-state scenarios for adapter and conformance tests.
///
/// Values model the reference machine (4 joints / 3 axes, tandem-Y
/// gantry, YYXZ joint order) in LinuxCNC's native vocabulary and
/// mirror the bridge test states (`bridge/linuxcnc_ws/tests/
/// states.py`) and the sim config (`bridge/linuxcnc_ws/
/// conformance_ci/sim_machine.inc`) — one shape
/// everywhere (SPEC §spec:sim-development-loop). The conformance vector test pins the two
/// suites to the same wire (SPEC §spec:wire-protocol).
library;

import 'dart:convert';

import 'linuxcnc_protocol.dart';

export 'src/hostile_inputs.dart';

/// Canned [StatusSnapshot] scenarios in LinuxCNC's native vocabulary.
abstract final class LinuxCncScenarios {
  /// Messages drained from the error channel in [withErrors].
  static List<LinuxCncErrorMessage> drainedErrors() => [
    LinuxCncErrorMessage(
      kind: LinuxCncErrorKind.operatorError,
      text: 'joint 1 on limit switch error',
    ),
    LinuxCncErrorMessage(
      kind: LinuxCncErrorKind.nmlText,
      text: 'Probe tripped during non-probe move.',
    ),
  ];

  /// Machine on, homed, manual mode, no program loaded.
  static StatusSnapshot idle() => _snapshot(_idleStat());

  /// Program executing in auto mode, spindle on.
  static StatusSnapshot running() => _snapshot(_runningStat());

  /// A teleop jog of X in manual mode, the interpreter idle: the X axis's
  /// teleop planner moves at [velocity] machine units a second and joint
  /// 2 (X in YYXZ order) follows it.
  static StatusSnapshot jogging({double velocity = -0.02}) {
    final stat = _idleStat()
      ..motionMode =
          3 // TRAJ_MODE_TELEOP
      ..currentVel = velocity.abs();
    stat.axis[0] = _axis(minLimit: -1235.0, velocity: velocity);
    stat.joint[2] = _joint(
      minLimit: -1235.0,
      maxLimit: 0.0,
      velocity: velocity,
    );
    return _snapshot(stat);
  }

  /// Machine in e-stop.
  static StatusSnapshot estop() => _snapshot(
    _idleStat()
      ..taskState = LinuxCncTaskState.estop.value
      ..estop = 1
      ..enabled = 0,
  );

  /// Machine on but no joint homed.
  static StatusSnapshot unhomed() {
    final stat = _idleStat()
      ..homed.setAll(0, const [0, 0, 0, 0, 0, 0, 0, 0, 0]);
    for (final joint in stat.joint) {
      joint.homed = 0;
    }
    return _snapshot(stat);
  }

  /// Joint 1 tripped its max hard limit (limit mask bit 2).
  static StatusSnapshot onLimit() => _snapshot(
    _idleStat()..limit.setAll(0, const [0, 2, 0, 0, 0, 0, 0, 0, 0]),
  );

  /// Running, with [drainedErrors] and the machine [definition] in the
  /// reply — the fat case the conformance `status.json` vector pins.
  static StatusSnapshot withErrors() => _snapshot(_runningStat())
    ..errors.addAll(drainedErrors())
    ..definition = definition()
    ..parameterEpoch = statusParameterEpoch;

  /// The parameter epoch [withErrors] carries.
  static const int statusParameterEpoch = 7;

  /// The G55 offset, its rotation, and the stored G30 position
  /// [parameters] carries, X Y Z A B C U V W in machine units.
  static const List<double> g55Offset = [
    12.5,
    -3.25,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
  ];
  static const double g55Rotation = 30.0;
  static const List<double> storedG30 = [
    -100.0,
    -50.0,
    -10.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
  ];

  /// The bridge's stored parameters: G55 set and rotated, the other work
  /// systems and G28 at zero, and G30 stored, on a millimetre machine.
  /// [workOffsets] replaces the nine work offsets, [g28] and [g30] the
  /// stored positions; the conformance `parameters.json` vector pins the
  /// defaults.
  static ParametersReply parameters({
    List<List<double>>? workOffsets,
    List<double>? g28,
    List<double>? g30,
    double linearUnits = 1.0,
  }) => ParametersReply(
    type: 'parameters',
    workOffsets: [
      for (final (index, offset)
          in (workOffsets ??
                  [
                    for (var system = 0; system < _workSystems; system++)
                      system == _g55 ? g55Offset : _unset,
                  ])
              .indexed)
        WorkOffsetParameters(
          offset: offset,
          rotation: workOffsets == null && index == _g55 ? g55Rotation : 0.0,
        ),
    ],
    g28: g28 ?? _unset,
    g30: g30 ?? storedG30,
    linearUnits: linearUnits,
  );

  static const int _workSystems = 9;
  static const int _g55 = 1;
  static const List<double> _unset = [
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
  ];

  /// A running program stalled on an M6 manual tool change: the snapshot
  /// carries a pending [ToolChangeRequest] for tool [toolNumber]
  /// (§spec:linuxcnc-display-supplant).
  static StatusSnapshot toolChange({int toolNumber = 7}) =>
      _snapshot(_runningStat())
        ..toolChange = ToolChangeRequest(pending: true, toolNumber: toolNumber);

  /// The sim machine's definition: 100 mm/s per linear axis and
  /// trajectory (`conformance_ci/sim_machine.inc`). The bridge attaches
  /// it to the first snapshot of each connection (SPEC §spec:linuxcnc-jog-control, §spec:machine-definition-status-split).
  static LinuxCncMachineDefinition definition() => LinuxCncMachineDefinition(
    axisMaxVelocity: const [100.0, 100.0, 100.0],
    trajMaxVelocity: 100.0,
  );

  /// Every kind of frame the bridge sends, as wire text: the real lines a
  /// parser totality test damages (§spec:seam-correctness-testing).
  static List<String> wireFrames() => [
    for (final frame in [
      BridgeHello(
        type: 'hello',
        server: 'linuxcnc-ws',
        serverVersion: '0.1.0',
        linuxcncVersion: '2.9.8',
        protocolVersions: const [1],
      ),
      VersionSelected(type: 'version_selected', protocolVersion: 1),
      idle(),
      running(),
      estop(),
      unhomed(),
      onLimit(),
      withErrors(),
      toolChange(),
      CommandAck(type: 'command_ack', command: 'home', serial: 1),
      BridgeError(type: 'error', error: 'bad_request', detail: 'no type'),
    ])
      jsonEncode(frame.toProto3Json()),
  ];

  static StatusSnapshot _snapshot(LinuxCncStat stat) =>
      StatusSnapshot(type: 'status', stat: stat);

  static LinuxCncStat _idleStat() => LinuxCncStat(
    actualPosition: [-12.5, -3.25, -40.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    position: [-12.5, -3.25, -40.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    g5xOffset: [-1100.0, -1200.0, -20.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    g5xIndex: 1,
    g92Offset: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    toolOffset: [0.0, 0.0, -42.6, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    taskState: LinuxCncTaskState.on.value,
    taskMode: LinuxCncTaskMode.manual.value,
    interpState: LinuxCncInterpState.idle.value,
    execState: 2, // EXEC_DONE
    motionMode: 1, // TRAJ_MODE_FREE
    state: 1, // RCS_DONE
    estop: 0,
    enabled: 1,
    paused: 0,
    homed: [1, 1, 1, 1, 0, 0, 0, 0, 0],
    limit: [0, 0, 0, 0, 0, 0, 0, 0, 0],
    axisMask: 7,
    joints: 4,
    spindles: 1,
    axis: [
      _axis(minLimit: -1235.0),
      _axis(minLimit: -1235.0),
      _axis(minLimit: -150.0),
      _axis(),
      _axis(),
      _axis(),
      _axis(),
      _axis(),
      _axis(),
    ],
    // YYXZ joint order: 0/1 = tandem-Y gantry, 2 = X, 3 = Z.
    joint: [
      _joint(minLimit: -1235.0, maxLimit: 0.0),
      _joint(minLimit: -1235.0, maxLimit: 0.0),
      _joint(minLimit: -1235.0, maxLimit: 0.0),
      _joint(minLimit: -150.0, maxLimit: 0.0),
    ],
    spindle: [_spindle()],
    feedrate: 1.0,
    rapidrate: 1.0,
    flood: 0,
    mist: 0,
    currentLine: 0,
    motionLine: 0,
    readLine: 0,
    queue: 0,
    queueFull: false,
    optionalStop: false,
    // The interpreter's modal state at rest after bring-up: slot 0 is the
    // sequence number, each other G slot a group's code times ten, -1 a
    // group with none (G1 G17 G40 G21 G90 G94 G54 G49 G99 G64 G97 G91.1 G8
    // G92.2; M5 M9 M48 M53; F800 S0).
    gcodes: const [
      12, 10, -1, 170, 400, 210, 900, 940, 540, 490, 990, 640, -1, 970, //
      911, 80, 922,
    ],
    mcodes: const [12, -1, 5, -1, 9, -1, 48, -1, 53, 0],
    settings: const [12.0, 800.0, 0.0, 0.05, 0.05],
    file: '',
    echoSerialNumber: 41,
    linearUnits: 1.0,
    angularUnits: 1.0,
    iniFilename: '/home/cnc/linuxcnc/configs/gantry/gantry.ini',
  );

  static LinuxCncStat _runningStat() {
    final stat = _idleStat()
      ..actualPosition.setAll(0, const [
        -210.4,
        -95.0,
        -12.7,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
      ])
      ..position.setAll(0, const [
        -210.5,
        -95.0,
        -12.7,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
      ])
      ..taskMode = LinuxCncTaskMode.auto.value
      ..interpState = LinuxCncInterpState.reading.value
      ..execState =
          3 // EXEC_WAITING_FOR_MOTION — matches the recorded status.json vector
      ..motionMode =
          2 // TRAJ_MODE_COORD
      ..state =
          2 // RCS_EXEC
      ..feedrate = 0.85
      // Actual trajectory velocity, machine units/second (mm here):
      // 34 mm/s → the DRO reads 2040 mm/min.
      ..currentVel = 34.0
      ..currentLine = 128
      ..motionLine = 124
      // Interpreter reads ahead: readLine (131) leads currentLine (128)
      // and motionLine (124). queue is the planner depth.
      ..readLine = 131
      ..queue = 47
      ..queueFull = false
      ..optionalStop = false
      ..file = '/home/cnc/nc_files/panel.ngc'
      ..echoSerialNumber = 57;
    stat.spindle[0] = _spindle(
      speed: 18000.0,
      direction: 1,
      enabled: 1,
      brake: 0,
    );
    return stat;
  }

  static LinuxCncAxisStat _axis({
    double minLimit = 0.0,
    double maxLimit = 0.0,
    double velocity = 0.0,
  }) => LinuxCncAxisStat(
    minPositionLimit: minLimit,
    maxPositionLimit: maxLimit,
    velocity: velocity,
  );

  static LinuxCncJointStat _joint({
    required double minLimit,
    required double maxLimit,
    int homed = 1,
    double velocity = 0.0,
  }) => LinuxCncJointStat(
    homed: homed,
    homing: 0,
    inpos: 1,
    enabled: 1,
    fault: 0,
    jointType: 1,
    units: 1.0,
    velocity: velocity,
    minPositionLimit: minLimit,
    maxPositionLimit: maxLimit,
    minHardLimit: 0,
    maxHardLimit: 0,
    minSoftLimit: 0,
    maxSoftLimit: 0,
    overrideLimits: 0,
  );

  static LinuxCncSpindleStat _spindle({
    double speed = 0.0,
    int direction = 0,
    int enabled = 0,
    int brake = 1,
  }) => LinuxCncSpindleStat(
    speed: speed,
    direction: direction,
    enabled: enabled,
    brake: brake,
    override: 1.0,
    overrideEnabled: 1,
    orientFault: 0,
    orientState: 0,
  );
}
