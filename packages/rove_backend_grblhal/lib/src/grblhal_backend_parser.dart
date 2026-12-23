import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show
        GrblMessageParser,
        GrblMessageResult,
        GrblMessageResultType,
        RealtimeReportResult;
import 'package:logging/logging.dart';

import 'grblhal_answered_line.dart';
import 'grblhal_configuration_adapter.dart';
import 'grblhal_setting_policy.dart';
import 'grblhal_state_adapter.dart';

final _log = Logger('GrblHalBackendParser');

/// grblHAL backend message parser at the §spec:backend-seam seam.
///
/// Maps raw [ControllerMessage]s to typed domain [MachineUpdate]s via
/// [GrblMessageParser] and [GrblhalStateAdapter]. All grblHAL protocol
/// knowledge in the message-distribution path lives here — the
/// distributor routes the resulting domain updates without protocol
/// awareness.
class GrblHalBackendParser implements BackendMessageParser {
  final GrblMessageParser _messageParser;
  final AlarmErrorMetadataRepository _alarmErrorMetadataRepository;

  /// Backend-neutral console messages contributed by this backend
  /// (§spec:mdi-console). grbl owns its $EE error enrichment here — the
  /// console consumes neutral [ConsoleMessage]s, not grbl result types.
  final StreamController<ConsoleMessage> _consoleController =
      StreamController<ConsoleMessage>.broadcast();

  /// The code of the alarm the controller stands in, null when it is not
  /// in alarm or has not reported the code.
  ///
  /// grblHAL writes the code into the status line only in its complete
  /// report, unless the `$10` alarm-substate bit (1024) is set. Rove sets
  /// that bit, and a poll before the mask is confirmed still lacks it. The
  /// code holds until the controller leaves alarm or restarts, so every
  /// plain `Alarm` poll in between reports it (§spec:alarm-context). It is
  /// keyed by the link generation, so one link's code is absent on the
  /// next (§spec:derived-state).
  final LinkHeld<grblhal.AlarmSubcode> _alarmCode;

  /// Whether every axis in the homing cycle is homed, null until the
  /// controller reports it.
  ///
  /// grblHAL writes `H:` only when the homed state changes, in its
  /// complete report, and after a `$G` (`report.c`,
  /// `report_realtime_status`; `system.c`, `output_parser_state`), so
  /// the last value holds until the controller restarts. It is keyed by
  /// the link generation, as the alarm code is.
  final LinkHeld<bool> _homed;

  /// Whether a pendant (MPG) holds the controller's input, null until the
  /// controller reports it. The link record holds the fact, because it
  /// refuses lines while a pendant holds the input and discards the ones
  /// the handover leaves unanswered.
  final bool? Function() _pendantMode;

  /// [link] owns the generation the alarm code and the homed state are
  /// held under. [pendantMode] reads the link record's pendant mode.
  GrblHalBackendParser(
    this._messageParser,
    this._alarmErrorMetadataRepository, {
    required ConnectionStateProvider link,
    required bool? Function() pendantMode,
  }) : _alarmCode = LinkHeld(link),
       _homed = LinkHeld(link),
       _pendantMode = pendantMode;

  @override
  Stream<ConsoleMessage> get consoleMessages => _consoleController.stream;

  @override
  List<MachineUpdate> parse(ControllerMessage message) {
    final parseResult = _messageParser.parseMessage(content: message.content);

    if (parseResult.isFailure) {
      _log.severe(
        'Failed to parse grblHAL message: ${parseResult.error.message}',
      );
      return [UnrecognizedMessageUpdate(content: message.content)];
    }

    final parsedMessage = parseResult.value;

    // Dual-routing (§spec:grblhal-message-routing): the reply DATA always
    // feeds the UI models below; the console echo fires only when the seam
    // attributed this message to operator-origin traffic.
    if (message.echoToConsole) {
      _consoleController.add(_toConsoleMessage(parsedMessage));
    }

    final updates = <MachineUpdate>[];
    // Comprehensive realtime report data (if available). Its pin field
    // decides the status as well as the safety projection.
    final pendingRealtimeReport = _messageParser.consumePendingRealtimeReport();
    if (pendingRealtimeReport?.homed case final homed?) {
      _homed.hold(homed);
    }
    _mapMessage(
      parsedMessage,
      updates,
      eStopInput: _eStopInput(pendingRealtimeReport),
    );
    if (pendingRealtimeReport != null) {
      _mapRealtimeReport(pendingRealtimeReport, updates);
    }
    updates.addAll(GrblHalAnsweredLine.updatesFor(message));
    if (_homeAnswer(message, parsedMessage) case final answer?) {
      updates.add(answer);
    }

    return updates;
  }

  /// What [message] says of the home command of an attempt, null when
  /// it answers anything else. grblHAL answers `$H` when the cycle ends,
  /// and refuses it with an error when homing cannot run. A home no
  /// attempt sent, such as one typed at the console, has nobody waiting
  /// on its answer.
  HomeCommandAnswered? _homeAnswer(
    ControllerMessage message,
    GrblMessageResult parsed,
  ) {
    final int attempt;
    if (message.answeredCommand case HomingCommand(attempt: final sentFor?)) {
      attempt = sentFor;
    } else {
      return null;
    }
    if (message.type == ControllerMessageType.acknowledgment) {
      return HomeCommandAnswered(accepted: true, attempt: attempt);
    }
    if (parsed is! grblhal.ErrorAddedResult) return null;

    return HomeCommandAnswered(
      accepted: false,
      code: parsed.errorCode,
      reason: _alarmErrorMetadataRepository
          .errorMetadata[parsed.errorCode]
          ?.description,
      attempt: attempt,
    );
  }

  /// Whether [report] shows the e-stop input asserted, null when there is
  /// no report. grblHAL omits the pin field when no input is active, and
  /// the `$10` value Rove writes includes it, so an absent field is an
  /// input at rest.
  static bool? _eStopInput(RealtimeReportResult? report) =>
      report == null ? null : report.pinSignals?.eStop ?? false;

  /// Map a parsed protocol message to its domain equivalents.
  ///
  /// [eStopInput] is the e-stop input the same report shows.
  void _mapMessage(
    GrblMessageResult msg,
    List<MachineUpdate> updates, {
    bool? eStopInput,
  }) {
    switch (msg.type) {
      case GrblMessageResultType.statusUpdate:
        final r = msg as grblhal.StatusUpdateResult;
        final domainStatus = GrblhalStateAdapter.toDomainStatus(r.status);
        final subcode = _holdAlarmCode(
          r.status,
          r.subcode,
          eStopInput: eStopInput,
        );
        final (safety, activity, capabilities) = GrblhalStateAdapter.adapt(
          r.status,
          subcode: subcode,
          eStopInput: eStopInput,
          pendantHoldsInput: _pendantMode() ?? false,
        );
        updates.add(
          StatusUpdate(
            status: domainStatus,
            safetyState: safety,
            activityState: activity,
            capabilities: capabilities,
            isHomed: _homed.open,
            mpgMode: _pendantMode(),
          ),
        );

      case GrblMessageResultType.coordinatesUpdate:
        final r = msg as grblhal.CoordinatesUpdateResult;
        updates.add(_mapCoordinateUpdate(r));

      case GrblMessageResultType.fixtureOffsetReceived:
        final r = msg as grblhal.FixtureOffsetResult;
        updates.add(
          FixtureOffsetUpdate(
            gCodeNumber: r.gCodeNumber,
            subNumber: r.subNumber,
            offset: _toPoint(r.offset),
          ),
        );

      case GrblMessageResultType.tloOffsetReceived:
        final r = msg as grblhal.TloOffsetResult;
        updates.add(TloOffsetUpdate(offset: r.offset));

      case GrblMessageResultType.alarmAdded:
        final r = msg as grblhal.AlarmAddedResult;
        // grblHAL prints `ALARM:N` when it raises an alarm, whatever `$10`
        // holds, so an alarm raised between complete reports has its code.
        _alarmCode.hold(grblhal.AlarmSubcode.fromCode(r.alarmCode));
        updates.add(
          AlarmUpdate(
            alarmCode: r.alarmCode,
            name: r.grblAlarm.description,
            description: r.description,
          ),
        );

      case GrblMessageResultType.errorAdded:
        final r = msg as grblhal.ErrorAddedResult;
        updates.add(
          ErrorUpdate(
            errorCode: r.errorCode,
            name: r.grblError.description,
            description: r.description,
          ),
        );

      case GrblMessageResultType.configurationReceived:
        final r = msg as grblhal.ConfigurationReceivedResult;
        updates.add(
          ConfigurationUpdate(
            configuration: r.configuration.toDomain(),
            definition: r.configuration.toDomainDefinition(),
          ),
        );

      case GrblMessageResultType.configurationSettingReceived:
        final r = msg as grblhal.ConfigurationSettingResult;
        updates.add(
          ConfigurationSettingUpdate(
            settingNumber: r.settingNumber,
            value: r.value,
            description: r.description,
          ),
        );

      case GrblMessageResultType.infoUpdate:
        final r = msg as grblhal.SystemInfoUpdatedResult;
        updates.add(SystemInfoUpdate(systemInfo: r.systemInfo));

      // A restart ends the alarm the controller stood in and the pendant
      // mode; any alarm or mode it starts in is reported afresh.
      case GrblMessageResultType.firmwareWelcomeReceived:
        _alarmCode.forget();
        _homed.forget();
        final r = msg as grblhal.FirmwareWelcomeResult;
        final version = switch (r) {
          grblhal.FirmwareWelcomeWithVersion(:final firmwareVersion) =>
            firmwareVersion,
          grblhal.FirmwareWelcomeGeneric() => null,
        };
        updates.add(
          FirmwareWelcomeUpdate(
            welcomeMessage: r.welcomeMessage,
            firmwareVersion: version,
          ),
        );

      // grblHAL's start-up banner parses as a detection, not as a generic
      // welcome. It is the same fact above the seam: the controller
      // started, on power-up or after a reset.
      case GrblMessageResultType.grblHalDetected:
        _alarmCode.forget();
        _homed.forget();
        final r = msg as grblhal.GrblHalDetectedResult;
        updates.add(
          FirmwareWelcomeUpdate(
            welcomeMessage: r.rawString,
            firmwareVersion: r.version,
          ),
        );

      case GrblMessageResultType.pluginsDetected:
        final r = msg as grblhal.PluginsDetectedResult;
        updates.add(PluginsDetectedUpdate(plugins: r.plugins));

      case GrblMessageResultType.codesUpdate:
        final r = msg as grblhal.CodesUpdateResult;
        updates.add(
          CodesUpdate(
            activeCodes: ActiveCodes(
              gCodes: r.activeCodes.gCodes,
              mCodes: r.activeCodes.mCodes,
            ),
          ),
        );

      case GrblMessageResultType.spindleUpdate:
        final r = msg as grblhal.SpindleUpdateResult;
        updates.add(
          SpindleUpdate(
            spindleState: SpindleState(
              isRunning: r.spindleState.isRunning,
              speed: r.spindleState.speed,
              targetSpeed: r.spindleState.targetSpeed,
            ),
          ),
        );

      case GrblMessageResultType.feedUpdate:
        final r = msg as grblhal.FeedUpdateResult;
        updates.add(
          FeedUpdate(
            feedState: FeedState(
              rate: r.feedState.rate,
              targetRate: r.feedState.targetRate,
            ),
          ),
        );

      case GrblMessageResultType.bufferStatusUpdate:
        final r = msg as grblhal.BufferStatusUpdateResult;
        updates.add(
          BufferStatusUpdate(
            plannerBlocksAvailable: r.plannerBlocksAvailable,
            rxBytesAvailable: r.rxBytesAvailable,
          ),
        );

      case GrblMessageResultType.overrideUpdate:
        final r = msg as grblhal.OverrideUpdateResult;
        updates.add(
          OverrideUpdate(
            feedOverride: r.feedOverride,
            rapidsOverride: r.rapidsOverride,
            spindleOverride: r.spindleOverride,
          ),
        );

      case GrblMessageResultType.gCodeState:
        final r = msg as grblhal.GCodeStateResult;
        final tokens = r.activeGCodes.split(' ');
        final gCodes = <String>[];
        final mCodes = <String>[];
        for (final token in tokens) {
          final upper = token.toUpperCase();
          if (upper.startsWith('M')) {
            mCodes.add(upper);
          } else {
            // G-words, T-word, F-word, S-word all go into gCodes
            // so they appear in ActiveCodes.allCodes for comparison.
            gCodes.add(upper);
          }
        }
        updates.add(
          CodesUpdate(
            activeCodes: ActiveCodes(gCodes: gCodes, mCodes: mCodes),
          ),
        );

      case GrblMessageResultType.settingMetadata:
        final r = msg as grblhal.SettingMetadataResult;
        updates.add(
          SettingMetadataUpdate(
            rawMessage: r.rawMessage,
            settingMetadata: SettingMetadata(
              settingId: r.settingMetadata.settingId,
              token: grblSettingToken(r.settingMetadata.settingId),
              requiresIdle: grblSettingRequiresIdle(
                r.settingMetadata.settingId,
              ),
              groupId: r.settingMetadata.groupId,
              name: r.settingMetadata.name,
              unit: r.settingMetadata.unit,
              dataType: SettingDataType.fromValue(
                r.settingMetadata.dataType.value,
              ),
              format: r.settingMetadata.format,
              minValue: r.settingMetadata.minValue,
              maxValue: r.settingMetadata.maxValue,
              allowsNegative: r.settingMetadata.allowsNegative,
            ),
          ),
        );

      case GrblMessageResultType.settingGroupMetadata:
        final r = msg as grblhal.SettingGroupMetadataResult;
        updates.add(
          SettingGroupUpdate(
            rawMessage: r.rawMessage,
            settingGroup: SettingGroup(
              id: r.settingGroup.id,
              parentId: r.settingGroup.parentId,
              name: r.settingGroup.name,
            ),
          ),
        );

      // Types not distributed as domain updates.
      case GrblMessageResultType.acknowledgment:
      case GrblMessageResultType.bufferConfigurationUpdate:
      case GrblMessageResultType.alarmConditionAdded:
      case GrblMessageResultType.errorConditionAdded:
      case GrblMessageResultType.capabilitiesUpdate:
      case GrblMessageResultType.feedbackMessage:
      case GrblMessageResultType.probeResult:
        break;

      // Reported, so a damaged or unexpected line is visible above the
      // seam (§spec:seam-correctness-testing).
      case GrblMessageResultType.unknown:
        updates.add(UnrecognizedMessageUpdate(content: msg.rawString));
    }
  }

  /// Returns the subcode [status] stands for, and keeps [_alarmCode]
  /// current.
  ///
  /// A coded alarm report sets the code, a plain one keeps it, and any
  /// other status clears it. An asserted e-stop input sets the e-stop
  /// code: grblHAL raises alarm 10 whenever the input asserts, and holds
  /// it after the release until a reset.
  grblhal.StatusSubcode? _holdAlarmCode(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode, {
    bool? eStopInput,
  }) {
    if (status != grblhal.MachineStatus.alarm) {
      _alarmCode.forget();
      return subcode;
    }
    if (subcode is grblhal.AlarmSubcode) {
      _alarmCode.hold(subcode);
    } else if (eStopInput == true) {
      _alarmCode.hold(const grblhal.AlarmSubcode(grblhal.GrblAlarmCode.eStop));
    }
    return _alarmCode.open;
  }

  /// Map fields from a comprehensive realtime report.
  void _mapRealtimeReport(
    RealtimeReportResult report,
    List<MachineUpdate> updates,
  ) {
    if (report.machinePosition != null || report.workPosition != null) {
      updates.add(
        CoordinateUpdate(
          machinePosition: _toPointNullable(report.machinePosition),
          workPosition: _toPointNullable(report.workPosition),
          workCoordinateOffsets: _toPointNullable(report.workCoordinateOffsets),
          workCoordinateSystem: report.workCoordinateSystem != null
              ? WorkCoordinateSystem(
                  systemNumber: report.workCoordinateSystem!.systemNumber,
                )
              : null,
        ),
      );
    }

    if (report.feedSpindleStatus case final fs?) {
      updates.add(
        FeedUpdate(
          feedState: FeedState(rate: fs.feedRate, targetRate: fs.feedRate),
        ),
      );
      updates.add(
        SpindleUpdate(
          spindleState: SpindleState(
            isRunning: fs.programmedSpindleRpm > 0,
            speed: fs.actualSpindleRpm ?? fs.programmedSpindleRpm,
            targetSpeed: fs.programmedSpindleRpm,
          ),
        ),
      );
    }

    if (report.bufferStatus case final bufferStatus?) {
      updates.add(
        BufferStatusUpdate(
          plannerBlocksAvailable: bufferStatus.plannerBlocksAvailable,
          rxBytesAvailable: bufferStatus.rxBytesAvailable,
        ),
      );
    }

    if (report.overrides case final overrides?) {
      updates.add(
        OverrideUpdate(
          feedOverride: overrides.feedOverride,
          rapidsOverride: overrides.rapidsOverride,
          spindleOverride: overrides.spindleOverride,
        ),
      );
    }

    if (report.lineNumber case final lineNumber?) {
      updates.add(LineNumberUpdate(lineNumber: lineNumber));
    }

    if (report.toolNumber case final toolNumber?) {
      updates.add(ToolUpdate(toolNumber: toolNumber));
    }

    _mapSafetyProjection(report, updates);
  }

  /// Map pin signals (`Pn:`) and accessory status (`A:`) to the
  /// backend-neutral safety projection (§spec:safety-systems-projection).
  ///
  /// grblHAL writes `Pn:` only while a pin is active, and only while the
  /// report mask (`$10`) includes the pin state. A report without it
  /// leaves the pin fields null: whether that means at rest depends on
  /// the mask, which the configuration holds. grblHAL writes `A:` when an
  /// accessory changes, and with each `Ov:` refresh while one is on
  /// (`report.c`, `report_realtime_status`). A report with `Ov:` and
  /// without `A:` therefore has every accessory off, and one with neither
  /// leaves the accessory fields null: it does not say.
  void _mapSafetyProjection(
    RealtimeReportResult report,
    List<MachineUpdate> updates,
  ) {
    final pins = report.pinSignals;
    final accessory =
        report.accessoryStatus ??
        (report.overrides != null ? _accessoriesOff : null);

    updates.add(
      SafetyProjectionUpdate(
        limitTriggered: pins == null
            ? null
            : pins.xLimit ||
                  pins.yLimit ||
                  pins.zLimit ||
                  pins.aLimit ||
                  pins.bLimit ||
                  pins.cLimit ||
                  pins.uLimit ||
                  pins.vLimit ||
                  pins.wLimit,
        probeTriggered: pins?.probe,
        doorOpen: pins == null ? null : pins.door || pins.safetyDoor,
        spindleRunning: accessory == null
            ? null
            : accessory.spindleClockwise || accessory.spindleCounterclockwise,
        spindleClockwise: _spindleClockwise(accessory),
        floodActive: accessory?.floodCoolant,
        mistActive: accessory?.mistCoolant,
        coolantActive: accessory == null
            ? null
            : accessory.floodCoolant || accessory.mistCoolant,
      ),
    );
  }

  /// The direction `A:` reports, or null while the spindle is stopped or
  /// the report does not say.
  static bool? _spindleClockwise(grblhal.AccessoryStatus? accessory) =>
      switch (accessory) {
        grblhal.AccessoryStatus(spindleCounterclockwise: true) => false,
        grblhal.AccessoryStatus(spindleClockwise: true) => true,
        _ => null,
      };

  static final grblhal.AccessoryStatus _accessoriesOff =
      grblhal.AccessoryStatus.fromStatus('');

  // ── Coordinate mapping helpers ────────────────────────────────────

  CoordinateUpdate _mapCoordinateUpdate(grblhal.CoordinatesUpdateResult r) {
    return CoordinateUpdate(
      workPosition: _toPointNullable(r.workPosition),
      machinePosition: _toPointNullable(r.machinePosition),
      workCoordinateOffsets: _toPointNullable(r.workCoordinateOffsets),
      workCoordinateSystem: r.workCoordinateSystem != null
          ? WorkCoordinateSystem(
              systemNumber: r.workCoordinateSystem!.systemNumber,
            )
          : null,
    );
  }

  static Point? _toPointNullable(grblhal.ParsedPosition? pos) {
    if (pos == null) return null;
    return Point.create(x: pos.x, y: pos.y, z: pos.z);
  }

  static Point _toPoint(grblhal.ParsedPosition pos) {
    return Point.create(x: pos.x, y: pos.y, z: pos.z);
  }

  /// Convert a parsed grblHAL result to a backend-neutral console message,
  /// enriching error results with their $EE-sourced description.
  ///
  /// When the result is an [grblhal.ErrorAddedResult] and the alarm/error
  /// metadata repository has a description for the error code, the message
  /// reads `error:N: <description>` instead of the raw `error:N`. Everything
  /// else renders from the result's raw string. This enrichment is grbl's
  /// contribution to the neutral console stream (§spec:mdi-console).
  ConsoleMessage _toConsoleMessage(GrblMessageResult result) {
    if (result is grblhal.ErrorAddedResult) {
      final metadata =
          _alarmErrorMetadataRepository.errorMetadata[result.errorCode];
      if (metadata?.description case final description?) {
        return ConsoleMessage.error('error:${result.errorCode}: $description');
      }
    }

    return ConsoleMessage.fromMachine(result.toString());
  }

  /// Close the console message stream.
  void dispose() {
    _consoleController.close();
  }
}
