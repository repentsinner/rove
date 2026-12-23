import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:logging/logging.dart';

import 'linuxcnc_configuration_adapter.dart';
import 'linuxcnc_home_request.dart';
import 'linuxcnc_state_adapter.dart';

/// LinuxCNC backend message parser at the §spec:backend-seam seam — peer of
/// [GrblHalBackendParser].
///
/// Maps bridge frames (ProtoJSON snapshots, §spec:wire-protocol) to typed domain
/// [MachineUpdate]s via [LinuxCncStateAdapter] and
/// [LinuxCncConfigurationAdapter]. Every snapshot is full state
/// (§spec:bridge-daemon), so each one yields status, coordinates, and envelope
/// updates; duplicate snapshots collapse downstream through cubit
/// state equality.
final _log = Logger('LinuxCncBackendParser');

class LinuxCncBackendParser implements BackendMessageParser {
  /// [link] owns the generation the machine definition is held under.
  LinuxCncBackendParser({required ConnectionStateProvider link})
    : _definition = LinkHeld(link),
      _parameterEpoch = LinkHeld(link);

  /// The machine definition of the open link. The bridge sends it only on
  /// a connection's first snapshot (§spec:linuxcnc-jog-control,
  /// §spec:machine-definition-status-split), and the configuration cubit
  /// replaces its state with each update, so every later snapshot's
  /// configuration carries the held one. It is keyed by the link
  /// generation, so a link whose first snapshot carries no definition
  /// reads none (§spec:derived-state).
  final LinkHeld<lcnc.LinuxCncMachineDefinition> _definition;

  /// Whether the last snapshot reported its units; a change to unknown is
  /// logged once rather than on every snapshot.
  bool _unitsReported = true;

  /// Backend-neutral console messages contributed by this backend
  /// (§spec:mdi-console). The operator/error messages drained from the
  /// bridge error channel render as console lines so a rejected MDI line
  /// shows feedback rather than vanishing.
  final StreamController<ConsoleMessage> _consoleController =
      StreamController<ConsoleMessage>.broadcast();

  @override
  Stream<ConsoleMessage> get consoleMessages => _consoleController.stream;

  @override
  List<MachineUpdate> parse(ControllerMessage message) {
    final frame = lcnc.LinuxCncMessageParser.parse(message.content);
    if (frame is lcnc.BridgeHello) {
      // The hello reaches the distributor on the shared protocol stream
      // (the session's handshake reads it too, on its own
      // subscription). Map it to the existing system-info updates so the
      // Status panel renders the real LinuxCNC version and bridge
      // identity from state Rove already holds — no new wire surface
      // (§spec:linuxcnc-system-info).
      return _mapHello(frame);
    }
    if (frame == null) {
      // Not a bridge frame: report it, so a damaged frame is visible
      // above the seam (§spec:seam-correctness-testing).
      return [UnrecognizedMessageUpdate(content: message.content)];
    }
    if (frame is lcnc.ParametersReply) return _mapParameters(frame);
    if (_homeAnswer(frame) case final answer?) return [answer];
    if (frame is! lcnc.StatusSnapshot) {
      // Other handshake frames (version_selected) are consumed by the
      // handshake; other command acks and errors carry no
      // distributable state yet (control parity deferred,
      // §spec:deferred-scope).
      return const [];
    }
    if (frame.hasDefinition()) {
      _definition.hold(frame.definition);
    }
    // A pending manual tool change (§spec:linuxcnc-display-supplant) is
    // snapshot-level handshake state, not a stat field, so it is read here
    // and overrides the stat-derived activity below.
    final toolChangePending = LinuxCncStateAdapter.isToolChangePending(frame);
    return [
      ..._mapStat(frame.stat, toolChangePending: toolChangePending),
      ..._mapErrors(frame.errors),
      ..._mapSampledValues(frame),
      ?_parametersStale(frame.parameterEpoch),
    ];
  }

  /// The parameter epoch of the last snapshot on the open link. The
  /// bridge moves it whenever the controller may have changed a stored
  /// parameter, whoever caused it, and leaves it for its own read.
  final LinkHeld<int> _parameterEpoch;

  /// Names the stored offsets and positions stale when the snapshot's
  /// [epoch] moved from the last one on the link, so the refresh asks the
  /// bridge for them again (§spec:derived-state). A link's first snapshot
  /// names nothing: the hello already owes the offsets.
  FactsStaleUpdate? _parametersStale(int epoch) {
    final previous = _parameterEpoch.open;
    _parameterEpoch.hold(epoch);
    if (previous == null || previous == epoch) return null;
    return const FactsStaleUpdate(offsets: true);
  }

  /// Map the bridge's stored parameters to the updates grblHAL's `$#`
  /// answer produces: one [FixtureOffsetUpdate] per work system, G54 to
  /// G59.3, and one each for the stored G28 and G30 positions, in
  /// millimetres (§spec:linuxcnc-backend). The reply always answers the
  /// offsets query, last, as grblHAL's `ok` does after its lines. A reply
  /// in unknown units, or one whose lists the bridge could not read,
  /// answers with no offsets, so the values the app holds stand.
  ///
  /// Only the refresh sends the parameters request, so the answer is the
  /// refresh's own (§spec:derived-state).
  List<MachineUpdate> _mapParameters(lcnc.ParametersReply reply) {
    final mmPerUnit = reply.millimetresPerMachineUnit;
    return [
      for (final (index, system) in reply.workOffsets.indexed)
        if (_axisPoint(system.offset, mmPerUnit) case final offset?)
          FixtureOffsetUpdate(
            gCodeNumber: index <= _g59Index
                ? _g54GCodeNumber + index
                : _g59GCodeNumber,
            subNumber: index <= _g59Index ? null : index - _g59Index,
            offset: offset,
          ),
      if (_axisPoint(reply.g28, mmPerUnit) case final g28?)
        FixtureOffsetUpdate(gCodeNumber: _g28GCodeNumber, offset: g28),
      if (_axisPoint(reply.g30, mmPerUnit) case final g30?)
        FixtureOffsetUpdate(gCodeNumber: _g30GCodeNumber, offset: g30),
      const QueryAnsweredUpdate(ControllerQuery.offsets),
    ];
  }

  static const int _g54GCodeNumber = 54;
  static const int _g59GCodeNumber = 59;
  static const int _g28GCodeNumber = 28;
  static const int _g30GCodeNumber = 30;

  /// The index of G59 among the work systems; G59.1 to G59.3 follow it
  /// and carry 59 with their sub-index.
  static const int _g59Index = 5;

  /// What [frame] says of the home command of an attempt, null when it
  /// answers anything else (§spec:homing).
  ///
  /// The bridge answers a keyed home once the command has completed and no
  /// joint is homing, after the snapshot that shows the outcome: a
  /// completion ack when it ran, an error when the controller refused it.
  /// The dispatch ack says nothing of the outcome.
  static HomeCommandAnswered? _homeAnswer(Object frame) {
    switch (frame) {
      case lcnc.CommandAck(completed: true, :final requestId):
        final attempt = LinuxCncHomeRequest.attemptOf(requestId);
        if (attempt == null) return null;
        return HomeCommandAnswered(accepted: true, attempt: attempt);
      case lcnc.BridgeError(:final requestId):
        final attempt = LinuxCncHomeRequest.attemptOf(requestId);
        if (attempt == null) return null;
        return HomeCommandAnswered(
          accepted: false,
          reason: frame.hasDetail() ? frame.detail : null,
          attempt: attempt,
        );
      default:
        return null;
    }
  }

  /// Surface the display-rate samples of the operator's pinned HAL nodes
  /// (§spec:live-introspection, Full-rate value sampling). Emitted only
  /// when the bridge sampled something — an empty map means nothing
  /// HAL-backed is pinned, so there is nothing to refresh.
  List<MachineUpdate> _mapSampledValues(lcnc.StatusSnapshot frame) {
    if (frame.sampledValues.isEmpty) return const [];
    return [
      PinnedSampleUpdate(values: Map<String, String>.from(frame.sampledValues)),
    ];
  }

  /// Map the bridge hello to backend-neutral system-info updates
  /// (§spec:linuxcnc-system-info). The LinuxCNC version feeds the
  /// firmware-version field; the bridge identity and versions populate
  /// the System Info section. Reuses the grblHAL-shaped update types so
  /// the existing distributor routing and [MachineSystemInfoCubit]
  /// subscriptions carry it without change.
  List<MachineUpdate> _mapHello(lcnc.BridgeHello hello) {
    return [
      FirmwareWelcomeUpdate(
        welcomeMessage: 'LinuxCNC ${hello.linuxcncVersion}',
        firmwareVersion: hello.linuxcncVersion,
      ),
      SystemInfoUpdate(
        systemInfo: {
          'LinuxCNC Version': hello.linuxcncVersion,
          'Server': hello.server,
          'Server Version': hello.serverVersion,
        },
      ),
    ];
  }

  List<MachineUpdate> _mapStat(
    lcnc.LinuxCncStat stat, {
    required bool toolChangePending,
  }) {
    final (safety, baseActivity, capabilities) = LinuxCncStateAdapter.adapt(
      stat,
    );
    // A pending M6 manual tool change supplants the stat-derived activity
    // (the interpreter stalls in WAITING_FOR_IO, which alone reads as a
    // generic wait): surface ActivityToolChanging so the run controls show
    // the Confirm Tool Change affordance (§spec:linuxcnc-display-supplant).
    final activity = toolChangePending
        ? const ActivityToolChanging()
        : baseActivity;
    final mmPerUnit = stat.millimetresPerMachineUnit;
    _noteUnits(stat, reported: mmPerUnit != null);
    final machinePosition = _axisPoint(stat.actualPosition, mmPerUnit);
    final offsets = _workOffsets(stat, mmPerUnit);
    final g92 = _axisPoint(stat.g92Offset, mmPerUnit);
    final tool = _axisPoint(stat.toolOffset, mmPerUnit);
    final executingLine = _cursorLine(stat);

    return [
      // Without units no length in this snapshot has a scale to
      // millimetres, so positions, offsets, the envelope, and the feed stay
      // out of it (§spec:linuxcnc-backend).
      MachineUnitsUpdate(reported: mmPerUnit != null),
      StatusUpdate(
        status: LinuxCncStateAdapter.toDomainStatus(
          stat,
          toolChangePending: toolChangePending,
        ),
        safetyState: safety,
        activityState: activity,
        capabilities: capabilities,
        isHomed: LinuxCncStateAdapter.isHomed(stat),
      ),
      if (machinePosition != null)
        CoordinateUpdate(
          machinePosition: machinePosition,
          workPosition: offsets != null
              ? Point.create(
                  x: machinePosition.x - offsets.x,
                  y: machinePosition.y - offsets.y,
                  z: machinePosition.z - offsets.z,
                )
              : null,
          workCoordinateOffsets: offsets,
          // g5x_index: G54=1 … G59=6; domain systemNumber is 0-based.
          workCoordinateSystem: stat.g5xIndex >= 1
              ? WorkCoordinateSystem(systemNumber: stat.g5xIndex - 1)
              : null,
        ),
      // The G92 and tool length offsets, which the work offset above folds
      // in, also reach the setup tasks on their own (§spec:derived-state).
      // They go out on every snapshot, so a cleared offset clears its task.
      // grblHAL reports both from `$#`.
      if (g92 != null)
        FixtureOffsetUpdate(gCodeNumber: _g92GCodeNumber, offset: g92),
      if (tool != null) TloOffsetUpdate(offset: tool.z),
      ?_modalState(stat),
      if (LinuxCncConfigurationAdapter.toDomain(stat) case final config?)
        ConfigurationUpdate(
          configuration: config,
          definition: LinuxCncConfigurationAdapter.toDomainDefinition(
            stat,
            _definition.open,
          ),
        ),
      // The execution cursor, the read frontier, and the open program go out
      // on every snapshot, null or empty when the controller reports none
      // (§spec:linuxcnc-program-execution). Skipping the empty case would
      // leave the last reported value standing after the controller dropped
      // it. LineNumberUpdate carries a 1-based line; the program execution
      // bloc maps it to a 0-based file index.
      LineNumberUpdate(
        lineNumber: executingLine,
        held: _heldDrained(stat, toolChangePending: toolChangePending),
        optionalStop: stat.optionalStop,
      ),
      // The read frontier leads the executing line and drives the
      // end-of-file completion test.
      InterpreterReadLineUpdate(
        readLine: _positiveLine(stat.interpreterReadLine),
      ),
      // The loaded program is a projection of `stat.file`, not of Rove's own
      // selection, so a program the native GUI or a pendant opens or closes
      // surfaces here, and one re-derived on reconnect too.
      LoadedProgramUpdate(path: stat.file, activity: activity),
      ?_overrides(stat),
      ..._feedSpindle(stat, mmPerUnit),
      _safetyProjection(stat),
    ];
  }

  /// The interpreter's modal state as the [CodesUpdate] grblHAL's `$G`
  /// answer produces, so the controller fact cache holds it under the same
  /// rules (§spec:derived-state). The F and S words join the G words, as
  /// grblHAL reports them. LinuxCNC reports the modal state with every
  /// snapshot, so a changed mode surfaces on the next poll without a
  /// query. Null when the snapshot carries no active codes, so the modal
  /// state stays unknown.
  static CodesUpdate? _modalState(lcnc.LinuxCncStat stat) {
    final gCodes = stat.activeGCodes;
    if (gCodes == null) return null;
    final feed = stat.interpreterFeedRate;
    final speed = stat.interpreterSpindleSpeed;
    return CodesUpdate(
      activeCodes: ActiveCodes(
        gCodes: [
          ...gCodes,
          if (feed != null) 'F${_wordValue(feed)}',
          if (speed != null) 'S${_wordValue(speed)}',
        ],
        mCodes: stat.activeMCodes,
      ),
    );
  }

  /// [value] as a G-code word's number: whole numbers without a decimal
  /// point, as grblHAL writes `F0` and `S0`.
  static String _wordValue(double value) =>
      value == value.truncateToDouble() && value.isFinite
      ? value.toInt().toString()
      : value.toString();

  /// Map the stat snapshot to the DRO's live feed and spindle readout
  /// (§spec:digital-readout). grblHAL fills these from its `FS:` realtime
  /// field; LinuxCNC has no equivalent, so the actual feed comes from
  /// `current_vel` and the spindle RPM from the per-spindle commanded
  /// `speed`. Both emit every snapshot so the DRO returns to 0 at idle.
  List<MachineUpdate> _feedSpindle(lcnc.LinuxCncStat stat, double? mmPerUnit) {
    // The reference machine is single-spindle; read spindle 0. `speed` is
    // the commanded RPM (signed by direction). LinuxCNC reports no actual
    // RPM readback, so programmed is all the DRO can show.
    final spindle = stat.spindle.isNotEmpty ? stat.spindle.first : null;
    final commandedRpm = spindle != null ? spindle.speed.abs() : 0.0;

    return [
      // current_vel is machine units/second; the DRO shows mm/min.
      if (mmPerUnit != null)
        FeedUpdate(
          feedState: FeedState(
            rate: stat.currentVel * mmPerUnit * _secondsPerMinute,
            targetRate: 0.0,
          ),
        ),
      SpindleUpdate(
        spindleState: SpindleState(
          isRunning: spindle != null && spindle.enabled != 0,
          speed: commandedRpm,
          targetSpeed: commandedRpm,
          isClockwise: spindle == null || spindle.direction >= 0,
        ),
      ),
    ];
  }

  /// Map the stat snapshot's override scales to the backend-neutral
  /// [OverrideUpdate] (§spec:linuxcnc-display-supplant). LinuxCNC reports
  /// `feedrate`/`rapidrate` and per-spindle `override` as fractions
  /// (1.0 = 100%); the Run panel shows the percentage and the override
  /// service resolves its relative adjustments against it. The spindle
  /// override reads spindle 0 (the reference machine is single-spindle).
  ///
  /// Returns null when a percentage is NaN or infinite, which the wire
  /// can carry: the last reported override stands.
  OverrideUpdate? _overrides(lcnc.LinuxCncStat stat) {
    final spindleOverride = stat.spindle.isNotEmpty
        ? stat.spindle.first.override
        : 1.0;
    final feed = stat.feedrate * _percentPerUnitScale;
    final rapids = stat.rapidrate * _percentPerUnitScale;
    final spindle = spindleOverride * _percentPerUnitScale;
    if (!(feed.isFinite && rapids.isFinite && spindle.isFinite)) return null;
    return OverrideUpdate(
      feedOverride: feed.round(),
      rapidsOverride: rapids.round(),
      spindleOverride: spindle.round(),
    );
  }

  static const int _percentPerUnitScale = 100;

  static const double _secondsPerMinute = 60.0;

  /// The G-code number [FixtureOffsetUpdate] names the G92 offset by.
  static const int _g92GCodeNumber = 92;

  /// Map the stat snapshot to the backend-neutral safety projection
  /// (§spec:safety-systems-projection).
  ///
  /// LinuxCNC's wire subset carries per-axis limit masks (nonzero = a
  /// limit hit), per-spindle state, and the flood/mist coolant outputs
  /// (§spec:linuxcnc-display-supplant), but no probe pin or door switch.
  /// Those stay `null` (unknown) so the panel renders them honestly rather
  /// than as a false OK.
  SafetyProjectionUpdate _safetyProjection(lcnc.LinuxCncStat stat) {
    final floodActive = stat.flood != 0;
    final mistActive = stat.mist != 0;
    return SafetyProjectionUpdate(
      limitTriggered: stat.limit.any((mask) => mask != 0),
      // probe and door are absent on the wire → null (unknown).
      spindleRunning: stat.spindle.any(
        (spindle) => spindle.enabled != 0 || spindle.speed != 0,
      ),
      spindleClockwise: _spindleClockwise(stat),
      // Per-channel so each toggle reflects its own output; the combined
      // flag drives the single Coolant status row in the hierarchy.
      floodActive: floodActive,
      mistActive: mistActive,
      coolantActive: floodActive || mistActive,
    );
  }

  /// The direction of the first spindle that turns, or null while none
  /// turns (§spec:tool-activity-glyphs).
  static bool? _spindleClockwise(lcnc.LinuxCncStat stat) {
    for (final spindle in stat.spindle) {
      if (spindle.direction != 0) return spindle.direction > 0;
    }
    return null;
  }

  /// The 1-based file line the cursor tracks, or null when nothing is
  /// executing.
  ///
  /// LinuxCNC reports two line counters: `motion_line` (the line motion is
  /// executing) and `current_line` (the interpreter read-ahead, which runs
  /// ahead of motion). The cursor must track what is *executing*, not what
  /// is queued, so it sources [_cursorField].
  ///
  /// NOTE (§spec:linuxcnc-program-execution): which counter best tracks the physically-cutting
  /// segment is settled by instrumenting the sim, which has not yet run.
  /// `motion_line` is the documented "line motion is executing" and is the
  /// current choice; if the sim shows `current_line` tracks the cut better,
  /// change [_cursorField] alone — every consumer reads through it.
  static int? _cursorLine(lcnc.LinuxCncStat stat) =>
      _positiveLine(_cursorField(stat));

  /// Whether execution is held with motion drained: the motion queue is
  /// empty, and the interpreter reports paused or a tool change is pending
  /// (§spec:linuxcnc-program-execution, cursor at a program pause).
  ///
  /// At a program pause or a tool change `motion_line` stays on the last
  /// move, and LinuxCNC names no held line, so the program counter
  /// searches for the holding command. An `M6` waits on iocontrol with the
  /// interpreter waiting rather than paused, so only the pending tool
  /// change shows it. A pause the operator requests mid-move leaves the
  /// move in the queue and reports no hold.
  static bool _heldDrained(
    lcnc.LinuxCncStat stat, {
    required bool toolChangePending,
  }) =>
      (stat.interpStateValue == lcnc.LinuxCncInterpState.paused ||
          toolChangePending) &&
      stat.queue == 0;

  /// [line] as a 1-based line, or null for 0 and any non-positive value,
  /// which LinuxCNC reports when no line is active.
  static int? _positiveLine(int line) => line > 0 ? line : null;

  /// The single LinuxCNC status field driving the execution cursor
  /// (§spec:linuxcnc-program-execution). Isolated so the motion-vs-read-ahead choice is one edit,
  /// pending sim confirmation.
  static int _cursorField(lcnc.LinuxCncStat stat) => stat.motionLine;

  /// Combined work offset in millimetres: `g5x + g92 + tool`, the LinuxCNC
  /// equivalent of grblHAL's WCO (machine = work + WCO).
  Point? _workOffsets(lcnc.LinuxCncStat stat, double? mmPerUnit) {
    final g5x = _axisPoint(stat.g5xOffset, mmPerUnit);
    final g92 = _axisPoint(stat.g92Offset, mmPerUnit);
    final tool = _axisPoint(stat.toolOffset, mmPerUnit);
    if (g5x == null || g92 == null || tool == null) return null;
    return Point.create(
      x: g5x.x + g92.x + tool.x,
      y: g5x.y + g92.y + tool.y,
      z: g5x.z + g92.z + tool.z,
    );
  }

  List<MachineUpdate> _mapErrors(List<lcnc.LinuxCncErrorMessage> errors) {
    final updates = <MachineUpdate>[];
    for (final error in errors) {
      if (error.isError) {
        updates.add(
          ErrorUpdate(
            errorCode: error.kind,
            name: 'LinuxCNC error',
            description: error.text,
          ),
        );
        // Surface the error to the console (§spec:mdi-console). The
        // ErrorUpdate above still drives the machine-error UI.
        _consoleController.add(ConsoleMessage.error(error.text));
      } else {
        // Informational operator text — surface it as a machine line so a
        // rejected MDI line shows feedback rather than vanishing.
        _consoleController.add(ConsoleMessage.fromMachine(error.text));
      }
    }
    return updates;
  }

  /// Logs a change to unknown units once, and its recovery.
  void _noteUnits(lcnc.LinuxCncStat stat, {required bool reported}) {
    if (reported == _unitsReported) return;
    _unitsReported = reported;
    if (reported) {
      _log.info('Controller linear units reported');
    } else {
      _log.warning(
        'Controller linear units unknown; lengths withheld '
        '(linear_units=${stat.linearUnits})',
      );
    }
  }

  /// Close the console message stream.
  void dispose() {
    _consoleController.close();
  }

  /// First three pose values (x, y, z), in machine units, as a [Point] in
  /// millimetres, or null when the snapshot carries fewer or its units are
  /// unknown.
  static Point? _axisPoint(List<double> pose, double? mmPerUnit) {
    if (pose.length < 3 || mmPerUnit == null) return null;
    return Point.create(
      x: pose[0] * mmPerUnit,
      y: pose[1] * mmPerUnit,
      z: pose[2] * mmPerUnit,
    );
  }
}
