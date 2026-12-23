import 'package:logging/logging.dart';

import 'active_codes.dart';
import 'feed_state.dart';
import 'grbl_alarm.dart';
import 'grbl_buffer_configuration.dart';
import 'grbl_capabilities_configuration.dart';
import 'grbl_error.dart';
import 'grbl_realtime_report_parser.dart';
import 'grbl_string_message.dart';
import 'machine_configuration.dart';
import 'machine_status.dart';
import 'parsed_position.dart';
import 'result.dart';
import 'setting_metadata.dart';
import 'spindle_state.dart';
import 'status_subcode.dart';

final _log = Logger('GrblMessageParser');

/// Domain service for parsing grblHAL messages into structured results
///
/// This service encapsulates all grblHAL protocol parsing logic including:
/// - Status message parsing (machine state, coordinates, etc.)
/// - Configuration message parsing ($N settings)
/// - Welcome message parsing (version detection)
/// - Error and alarm parsing
/// - Build info and plugin detection
class GrblMessageParser {
  final GrblRealtimeReportParser _realtimeParser;

  // Comprehensive realtime report storage
  RealtimeReportResult? _pendingRealtimeReport;

  GrblMessageParser(this._realtimeParser);

  // System info prefixes that should be parsed as system information
  static const _systemInfoPrefixes = [
    GrblMessagePrefix.board,
    GrblMessagePrefix.plugin,
    GrblMessagePrefix.wizChip,
    GrblMessagePrefix.ipAddress,
    GrblMessagePrefix.networkConnection,
    GrblMessagePrefix.auxIo,
    GrblMessagePrefix.spindle,
    GrblMessagePrefix.driver,
    GrblMessagePrefix.firmware,
    GrblMessagePrefix.driverVersion,
    GrblMessagePrefix.nvs,
    GrblMessagePrefix.freeMemory,
    GrblMessagePrefix.axis,
    GrblMessagePrefix.version,
    GrblMessagePrefix.build,
    GrblMessagePrefix.options,
    GrblMessagePrefix.newOptions,
  ];

  /// Parse a grblHAL message and return structured result
  Result<GrblMessageResult, GrblMessageParsingError> parseMessage({
    required String content,
  }) {
    // Clear any pending data from previous parse
    _pendingRealtimeReport = null;
    try {
      // Try different parsing strategies in order of likelihood

      // 1. Realtime status reports (most common during operation)
      final realtimeResult = _realtimeParser.parseRealtimeReport(content);
      if (realtimeResult != null) {
        // Store comprehensive report for consumption
        _pendingRealtimeReport = realtimeResult;

        // Return status update
        return Result.success(
          StatusUpdateResult(
            status: realtimeResult.status,
            subcode: realtimeResult.subcode,
            rawString: content,
          ),
        );
      }

      // 2. Configuration messages ($N=value format)
      final configResult = _tryParseConfigurationMessage(content);
      if (configResult != null) {
        return Result.success(configResult);
      }

      // 3. Welcome messages (version detection)
      final welcomeResult = _tryParseWelcomeMessage(content);
      if (welcomeResult != null) {
        return Result.success(welcomeResult);
      }

      // 4. Alarm/Error status messages (simple format)
      final statusResult = _tryParseAlarmErrorStatusMessage(content);
      if (statusResult != null) {
        return Result.success(statusResult);
      }

      // 5. Alarm/Error description messages (grblHAL format)
      final descriptionResult = _tryParseAlarmErrorDescriptionMessage(content);
      if (descriptionResult != null) {
        return Result.success(descriptionResult);
      }

      // 6. Setting metadata messages
      final settingResult = _tryParseSettingMetadataMessage(content);
      if (settingResult != null) {
        return Result.success(settingResult);
      }

      // 7. NGC parameter fixture offsets ([G54:x,y,z] from $# response)
      final fixtureResult = _tryParseFixtureOffset(content);
      if (fixtureResult != null) {
        return Result.success(fixtureResult);
      }

      // 7b. Tool length offset ([TLO:value] from $# response)
      final tloResult = _tryParseTloOffset(content);
      if (tloResult != null) {
        return Result.success(tloResult);
      }

      // 8. Feedback messages ([MSG:...])
      final feedbackResult = _tryParseFeedbackMessage(content);
      if (feedbackResult != null) {
        return Result.success(feedbackResult);
      }

      // 9. G-code parser state ([GC:...])
      final gcResult = _tryParseGCodeState(content);
      if (gcResult != null) {
        return Result.success(gcResult);
      }

      // 10. Probe result ([PRB:...])
      final probeResult = _tryParseProbeResult(content);
      if (probeResult != null) {
        return Result.success(probeResult);
      }

      // 11. Build info messages
      final systemInfoResult = _tryParseSystemInfoMessage(content);
      if (systemInfoResult != null) {
        return Result.success(systemInfoResult);
      }

      // 12. Acknowledgment messages
      if (_isAcknowledgment(content)) {
        return Result.success(AcknowledmentResult(rawString: content));
      }

      // Fallback: Unknown message type

      return Result.success(
        UnknownMessageResult(content: content, rawString: content),
      );
    } on Exception catch (e) {
      return Result.failure(
        GrblMessageParsingError(
          message: 'Failed to parse grblHAL message: $e',
          originalContent: content,
          cause: e,
        ),
      );
    }
  }

  /// Try to parse as configuration message
  GrblMessageResult? _tryParseConfigurationMessage(String content) {
    // Configuration messages have format: $N=value where N is a number
    if (!GrblMessagePrefix.configSetting.matches(content)) {
      return null;
    }

    // Parse configuration line using the same regex as the bloc
    final match = RegExp(
      r'^\$(\d+)=([^(]+)(?:\((.+)\))?',
    ).firstMatch(content.trim());

    if (match == null) {
      return null;
    }

    final settingId = int.tryParse(match.group(1)!);
    final value = match.group(2)!.trim();
    final description = match.group(3)?.trim();

    if (settingId == null) {
      return null;
    }

    return ConfigurationSettingResult(
      settingNumber: settingId,
      value: value,
      description: description,
      rawString: content,
    );
  }

  /// Try to parse as welcome message (grblHAL version detection)
  GrblMessageResult? _tryParseWelcomeMessage(String content) {
    // The seam decides restart from the same test, so a line is a banner
    // here exactly when it is one there.
    if (!GrblStringMessage.isStartupBanner(content)) return null;

    // Look for firmware version patterns in welcome messages
    String? firmwareVersion;

    // Try GrblHAL version patterns (case insensitive)
    final grblHalMatch = RegExp(
      r'GrblHAL\s+(\d+\.\d+[a-z]?)',
      caseSensitive: false,
    ).firstMatch(content);
    if (grblHalMatch != null) {
      firmwareVersion = 'GrblHAL ${grblHalMatch.group(1)}';

      return GrblHalDetectedResult(
        version: firmwareVersion,
        rawString: content,
      );
    }

    // Try standard GRBL version patterns
    final grblMatch = RegExp(
      r'Grbl\s+(\d+\.\d+[a-z]?)',
      caseSensitive: false,
    ).firstMatch(content);
    if (grblMatch != null) {
      firmwareVersion = 'Grbl ${grblMatch.group(1)}';

      return FirmwareWelcomeWithVersion(
        welcomeMessage: content,
        firmwareVersion: firmwareVersion,
        rawString: content,
      );
    }

    // A banner with no version this parser recognizes.
    return FirmwareWelcomeGeneric(welcomeMessage: content, rawString: content);
  }

  /// Try to parse as alarm/error status message (simple format: error:N, ALARM:N)
  GrblMessageResult? _tryParseAlarmErrorStatusMessage(String content) {
    // Check for standard error/alarm prefixes
    if (!GrblMessagePrefix.error.matches(content) &&
        !GrblMessagePrefix.alarm.matches(content)) {
      return null;
    }

    final isAlarm = GrblMessagePrefix.alarm.matches(content);

    // Extract code from simple format like "error:8" or "ALARM:1"
    final match = RegExp(
      r'(error|ALARM):(\d+)',
      caseSensitive: false,
    ).firstMatch(content);

    if (match == null) {
      // Fallback for malformed simple format
      _log.severe('Machine error/alarm: $content');

      return UnknownMessageResult(content: content, rawString: content);
    }

    final codeStr = match.group(2)!;
    final code = int.tryParse(codeStr);

    if (code == null) {
      _log.severe('Machine error/alarm: $content');

      return UnknownMessageResult(content: content, rawString: content);
    }

    if (isAlarm) {
      final grblAlarm = GrblAlarm.fromSimpleFormat(
        content,
        code,
        'Alarm $code', // Default description for simple format
      );
      _log.severe(grblAlarm.toLogString());

      return AlarmAddedResult(
        alarm: content,
        alarmCode: code,
        description: grblAlarm.description,
        grblAlarm: grblAlarm,
        rawString: content,
      );
    } else {
      final grblError = GrblError.fromSimpleFormat(
        content,
        code,
        'Error $code', // Default description for simple format
      );
      _log.severe(grblError.toLogString());

      return ErrorAddedResult(
        error: content,
        errorCode: code,
        description: grblError.description,
        grblError: grblError,
        rawString: content,
      );
    }
  }

  /// Try to parse as alarm/error description message (grblHAL format: [ALARMCODE:N||description])
  GrblMessageResult? _tryParseAlarmErrorDescriptionMessage(String content) {
    // Check for grblHAL ALARMCODE and ERRORCODE messages: [ALARMCODE:N||description] or [ERRORCODE:N||description]
    if (!GrblMessagePrefix.alarmCode.matches(content) &&
        !GrblMessagePrefix.errorCode.matches(content)) {
      return null;
    }

    final innerContent = content.substring(1, content.length - 1);
    final parts = innerContent.split('||');

    if (parts.length < 2) {
      return UnknownMessageResult(content: content, rawString: content);
    }

    final codeTypePart = parts[0]; // e.g., "ALARMCODE:1" or "ERRORCODE:8"
    final descriptionPart =
        parts[1]; // e.g., "Hard limit has been triggered..."

    final isAlarm = codeTypePart.startsWith(GrblMessagePrefix.alarmCode.prefix);
    final codeMatch = RegExp(r'(\w+CODE):(\d+)').firstMatch(codeTypePart);
    final codeStr = codeMatch?.group(2);
    final code = codeStr != null ? int.tryParse(codeStr) : null;

    if (code == null) {
      // Fallback for malformed grblHAL format
      final logMessage = isAlarm
          ? 'Machine alarm $codeStr: $descriptionPart'
          : 'Machine error $codeStr: $descriptionPart';
      _log.severe(logMessage);

      return UnknownMessageResult(content: content, rawString: content);
    }

    if (isAlarm) {
      final grblAlarm = GrblAlarm.fromGrblHalFormat(
        content,
        code,
        descriptionPart,
      );

      return AlarmAddedResult(
        alarm: content,
        alarmCode: code,
        description: descriptionPart,
        grblAlarm: grblAlarm,
        rawString: content,
      );
    } else {
      final grblError = GrblError.fromGrblHalFormat(
        content,
        code,
        descriptionPart,
      );

      return ErrorAddedResult(
        error: content,
        errorCode: code,
        description: descriptionPart,
        grblError: grblError,
        rawString: content,
      );
    }
  }

  /// Try to parse as setting metadata message
  GrblMessageResult? _tryParseSettingMetadataMessage(String content) {
    // Check for SETTING messages: [SETTING:17|2|Pullup disable control pins||1|Reset,Feed hold,Cycle start,Safety door,N/A,N/A,EStop|||0|0]
    if (GrblMessagePrefix.setting.matches(content)) {
      final metadata = SettingMetadata.parseFromExtendedLine(content);
      if (metadata != null) {
        return SettingMetadataResult(
          rawMessage: content,
          settingMetadata: metadata,
          rawString: content,
        );
      }
    }

    // Check for SETTINGGROUP messages: [SETTINGGROUP:1|0|General]
    if (GrblMessagePrefix.settingGroup.matches(content)) {
      final group = SettingGroup.parseFromGroupLine(content);
      if (group != null) {
        return SettingGroupMetadataResult(
          rawMessage: content,
          settingGroup: group,
          rawString: content,
        );
      }
    }

    return null;
  }

  /// Parse NGC parameter fixture offset: `[G54:x,y,z]`, `[G28:x,y,z,a]`, etc.
  ///
  /// grblHAL returns 3 values for 3-axis machines and 4+ for multi-axis.
  /// It prints the three systems after G59 as G59.1, G59.2, and G59.3
  /// (`gcode.c`, `gc_coord_system_to_str`). The sub-index is kept, so
  /// each is a slot of its own and none overwrites G59.
  static final _fixtureOffsetPattern = RegExp(
    r'^\[G(\d+)(?:\.(\d))?:([-\d.]+),([-\d.]+),([-\d.]+)(?:,[-\d.]+)*\]$',
  );

  FixtureOffsetResult? _tryParseFixtureOffset(String content) {
    final match = _fixtureOffsetPattern.firstMatch(content);
    if (match == null) return null;

    final gCodeNumber = int.parse(match.group(1)!);
    // Only handle known NGC parameter G-codes
    if (!_isNgcParameterGCode(gCodeNumber)) return null;
    final subNumber = switch (match.group(2)) {
      final sub? => int.parse(sub),
      null => null,
    };
    if (subNumber != null &&
        (gCodeNumber != FixtureOffsetResult.lastNumberedSystem ||
            subNumber < 1 ||
            subNumber > FixtureOffsetResult.extendedSystemCount)) {
      return null;
    }

    return FixtureOffsetResult(
      gCodeNumber: gCodeNumber,
      subNumber: subNumber,
      offset: ParsedPosition(
        x: double.parse(match.group(3)!),
        y: double.parse(match.group(4)!),
        z: double.parse(match.group(5)!),
      ),
      rawString: content,
    );
  }

  static bool _isNgcParameterGCode(int n) =>
      (n >= 54 && n <= 59) || n == 28 || n == 30 || n == 92;

  /// Parse tool length offset from the `$#` response: `[TLO:z]`, or
  /// `[TLO:x,y,z,...]` with one value per axis.
  ///
  /// grblHAL writes one value when the build sets TOOL_LENGTH_OFFSET_AXIS
  /// and one per axis otherwise (`report.c`, `report_tool_offsets`). Rove
  /// keeps the Z offset, so the per-axis form gives its third value.
  static final _tloPattern = RegExp(
    r'^\[TLO:(-?\d+(?:\.\d+)?)'
    r'(?:,-?\d+(?:\.\d+)?,(-?\d+(?:\.\d+)?)(?:,-?\d+(?:\.\d+)?)*)?\]$',
  );

  TloOffsetResult? _tryParseTloOffset(String content) {
    final match = _tloPattern.firstMatch(content);
    if (match == null) return null;

    return TloOffsetResult(
      offset: double.parse(match.group(2) ?? match.group(1)!),
      rawString: content,
    );
  }

  /// Closes a bracketed message line.
  static const String _closingBracket = ']';

  /// Try to parse as feedback message ([MSG:...])
  GrblMessageResult? _tryParseFeedbackMessage(String content) {
    if (!GrblMessagePrefix.msg.matches(content)) return null;
    // A reset cuts a line the controller was writing, and a line cut
    // before its closing bracket has no body to strip.
    if (!content.endsWith(_closingBracket)) return null;
    // Extract body after "MSG:" prefix, stripping brackets
    final body = content.substring(5, content.length - 1);
    return FeedbackMessageResult(message: body, rawString: content);
  }

  /// Try to parse as G-code parser state ([GC:...])
  GrblMessageResult? _tryParseGCodeState(String content) {
    if (!GrblMessagePrefix.gCodeState.matches(content)) return null;
    if (!content.endsWith(_closingBracket)) return null;
    final body = content.substring(4, content.length - 1);
    return GCodeStateResult(activeGCodes: body, rawString: content);
  }

  /// Try to parse as probe result ([PRB:x,y,z:s])
  static final _probeResultPattern = RegExp(
    r'^\[PRB:([-\d.]+),([-\d.]+),([-\d.]+):([01])\]$',
  );

  GrblMessageResult? _tryParseProbeResult(String content) {
    final match = _probeResultPattern.firstMatch(content);
    if (match == null) return null;
    return ProbeResultMessage(
      position: ParsedPosition(
        x: double.parse(match.group(1)!),
        y: double.parse(match.group(2)!),
        z: double.parse(match.group(3)!),
      ),
      success: match.group(4) == '1',
      rawString: content,
    );
  }

  GrblMessageResult? _tryParseSystemInfoMessage(String content) {
    // Check for OPT messages - contain both buffer and capability data
    if (GrblMessagePrefix.options.matches(content)) {
      final bufferConfig = GrblBufferConfiguration.fromOptionsMessage(content);
      if (bufferConfig != null) {
        // Extract capability flags from OPT message
        final optContent = content.substring(
          1,
          content.length - 1,
        ); // Remove brackets
        final parts = optContent
            .substring(4)
            .split(','); // Remove "OPT:" prefix
        if (parts.isNotEmpty) {
          final capabilities = GrblCapabilitiesConfiguration.fromOptFlags(
            parts[0], // flags like "VNMZSL"
            content,
          );

          return OptionsParseResult(
            bufferConfiguration: bufferConfig,
            capabilities: capabilities,
            rawString: content,
          );
        }
      }
      _log.warning('Failed to parse OPT message: $content');
    }

    // Check for NEWOPT messages - contain only capability data
    if (GrblMessagePrefix.newOptions.matches(content)) {
      final newoptContent = content.substring(
        1,
        content.length - 1,
      ); // Remove brackets
      if (newoptContent.startsWith('NEWOPT:')) {
        final capabilityStr = newoptContent.substring(
          7,
        ); // Remove "NEWOPT:" prefix
        final capabilityList = capabilityStr.split(',');

        final capabilities =
            GrblCapabilitiesConfiguration.fromNewoptCapabilities(
              capabilityList,
              content,
            );

        return CapabilitiesUpdateResult(
          capabilities: capabilities,
          rawString: content,
        );
      }
      _log.warning('Failed to parse NEWOPT message: $content');
    }

    // Check for other system info messages
    for (final prefix in _systemInfoPrefixes) {
      if (prefix.matches(content)) {
        final systemInfo = _parseSystemInfoMessage(content);
        if (systemInfo.isNotEmpty) {
          return SystemInfoUpdatedResult(
            systemInfo: systemInfo,
            rawString: content,
          );
        }
      }
    }

    // No more legacy fallback needed - all known messages handled by enum prefixes

    return null;
  }

  /// Parse system information from bracket messages using enum prefixes
  Map<String, String> _parseSystemInfoMessage(String content) {
    final systemInfo = <String, String>{};

    // Use enum-based matching with system info prefixes (avoiding generic bracket matchers)
    for (final prefix in _systemInfoPrefixes) {
      if (prefix.matches(content)) {
        final value = _extractValueFromPrefixedMessage(content, prefix);
        if (value != null) {
          final displayKey = prefix.displayName;

          // Special handling for specific prefixes
          switch (prefix) {
            case GrblMessagePrefix.plugin:
              // Just store as system info - let the cubit handle plugin accumulation
              systemInfo['Plugin: $value'] = value;
              break;
            case GrblMessagePrefix.axis:
              // Format: 4:XYZA
              final parts = value.split(':');
              if (parts.length >= 2) {
                systemInfo[displayKey] = '${parts[0]} axes (${parts[1]})';
              } else {
                systemInfo[displayKey] = value;
              }
              break;
            case GrblMessagePrefix.board:
            case GrblMessagePrefix.wizChip:
            case GrblMessagePrefix.ipAddress:
            case GrblMessagePrefix.networkConnection:
            case GrblMessagePrefix.auxIo:
            case GrblMessagePrefix.spindle:
            case GrblMessagePrefix.driver:
            case GrblMessagePrefix.firmware:
            case GrblMessagePrefix.driverVersion:
            case GrblMessagePrefix.nvs:
            case GrblMessagePrefix.freeMemory:
            case GrblMessagePrefix.version:
            case GrblMessagePrefix.build:
            case GrblMessagePrefix.options:
            case GrblMessagePrefix.newOptions:
              systemInfo[displayKey] = value;
            case GrblMessagePrefix.grblMessageStart:
            case GrblMessagePrefix.statusStart:
            case GrblMessagePrefix.error:
            case GrblMessagePrefix.alarm:
            case GrblMessagePrefix.alarmCode:
            case GrblMessagePrefix.errorCode:
            case GrblMessagePrefix.configSetting:
            case GrblMessagePrefix.msg:
            case GrblMessagePrefix.gCodeState:
            case GrblMessagePrefix.probeResult:
            case GrblMessagePrefix.setting:
            case GrblMessagePrefix.settingGroup:
              break; // Not system info prefixes
          }
        }
        break; // Found matching prefix, no need to continue
      }
    }

    return systemInfo;
  }

  /// Extract value from prefixed message content
  String? _extractValueFromPrefixedMessage(
    String content,
    GrblMessagePrefix prefix,
  ) {
    if (!content.startsWith('[') || !content.endsWith(']')) {
      return null;
    }

    final info = content.substring(1, content.length - 1);
    final prefixStr = '${prefix.prefix}:';

    if (info.startsWith(prefixStr)) {
      return info.substring(prefixStr.length);
    }

    return null;
  }

  /// Check if message is an acknowledgment
  bool _isAcknowledgment(String content) {
    return content.trim().toLowerCase() == 'ok';
  }

  /// Get comprehensive realtime report that was parsed during the last parse
  /// Returns null if no realtime report was parsed or already consumed
  RealtimeReportResult? consumePendingRealtimeReport() {
    final result = _pendingRealtimeReport;
    _pendingRealtimeReport = null;

    return result;
  }
}

/// Types of grblHAL message prefixes for parsing
enum GrblMessagePrefix {
  // synchronous grbl response
  grblMessageStart('[', 'Message Start'),
  // Status report prefix
  statusStart('<', 'Status Start'),

  // Error and alarm prefixes (colon is separator, not part of prefix)
  // matches case inconsistency from grblHAL source 🙄
  error('error', 'Error'),
  alarm('ALARM', 'Alarm'),
  alarmCode('ALARMCODE', 'Alarm Code'),
  errorCode('ERRORCODE', 'Error Code'),

  // Configuration prefixes
  configSetting(r'$', 'Configuration Setting'),

  // Build info prefixes
  driver('DRIVER', 'Driver'),
  nvs('NVS STORAGE', 'Storage'),
  freeMemory('FREE MEMORY', 'Available Memory'),
  axis('AXS', 'Axes'),
  version('VER', 'Version'),
  build('BUILD', 'Build'),
  options('OPT', 'Options'),
  newOptions('NEWOPT', 'New Options'),

  // system info prefixes
  board('BOARD', 'Board'),
  plugin('PLUGIN', 'Plugin'),
  wizChip('WIZCHIP', 'Ethernet Chip'),
  ipAddress('IP', 'IP Address'),
  networkConnection('NETCON', 'Network Connection'),
  auxIo('AUX IO', 'Auxiliary I/O'),
  spindle('SPINDLE', 'Spindle'),

  // feedback, modal state, probe
  msg('MSG', 'Message'),
  gCodeState('GC', 'G-Code State'),
  probeResult('PRB', 'Probe Result'),

  // $I response extras
  firmware('FIRMWARE', 'Firmware'),
  driverVersion('DRIVER VERSION', 'Driver Version'),

  // configuration description and grouping
  setting('SETTING', 'Setting'),
  settingGroup('SETTINGGROUP', 'Setting Group');

  const GrblMessagePrefix(this.prefix, this.displayName);

  final String prefix;
  final String displayName;

  /// Check if content starts with this prefix with proper separator handling
  bool matches(String content) {
    switch (this) {
      case GrblMessagePrefix.error:
        // Format: error:N
        return content.toLowerCase().startsWith('${prefix.toLowerCase()}:');
      case GrblMessagePrefix.alarm:
        // Format: ALARM:N
        return content.startsWith('$prefix:');
      case GrblMessagePrefix.alarmCode:
      case GrblMessagePrefix.errorCode:
        // Format: [ALARMCODE:N||description] or [ERRORCODE:N||description]
        return content.startsWith('[$prefix:');
      case GrblMessagePrefix.statusStart:
        return content.startsWith(prefix) && content.endsWith('>');
      case GrblMessagePrefix.configSetting:
        return content.startsWith(prefix) && content.contains('=');
      case GrblMessagePrefix.grblMessageStart:
        return content.startsWith(prefix) && content.endsWith(']');
      case GrblMessagePrefix.msg:
      case GrblMessagePrefix.gCodeState:
      case GrblMessagePrefix.probeResult:
      case GrblMessagePrefix.firmware:
      case GrblMessagePrefix.driverVersion:
      case GrblMessagePrefix.driver:
      case GrblMessagePrefix.board:
      case GrblMessagePrefix.plugin:
      case GrblMessagePrefix.nvs:
      case GrblMessagePrefix.freeMemory:
      case GrblMessagePrefix.wizChip:
      case GrblMessagePrefix.ipAddress:
      case GrblMessagePrefix.networkConnection:
      case GrblMessagePrefix.auxIo:
      case GrblMessagePrefix.spindle:
      case GrblMessagePrefix.setting:
      case GrblMessagePrefix.settingGroup:
      case GrblMessagePrefix.axis:
      case GrblMessagePrefix.version:
      case GrblMessagePrefix.build:
      case GrblMessagePrefix.options:
      case GrblMessagePrefix.newOptions:
        // Format: [PREFIX:data]
        return content.startsWith('[$prefix:');
    }
  }
}

/// Types of parsed message results
enum GrblMessageResultType {
  statusUpdate,
  coordinatesUpdate,
  spindleUpdate,
  feedUpdate,
  codesUpdate,
  alarmAdded,
  alarmConditionAdded,
  errorAdded,
  errorConditionAdded,
  infoUpdate,
  configurationReceived,
  configurationSettingReceived,
  settingMetadata,
  settingGroupMetadata,
  grblHalDetected,
  pluginsDetected,
  firmwareWelcomeReceived,
  bufferStatusUpdate,
  bufferConfigurationUpdate,
  capabilitiesUpdate,
  overrideUpdate,
  feedbackMessage,
  gCodeState,
  probeResult,
  fixtureOffsetReceived,
  tloOffsetReceived,
  acknowledgment,
  unknown,
}

/// Result of parsing a grblHAL message
abstract class GrblMessageResult {
  final GrblMessageResultType type;
  final String rawString;

  const GrblMessageResult({required this.type, required this.rawString});

  @override
  String toString() => rawString;
}

/// Status update result
class StatusUpdateResult extends GrblMessageResult {
  final MachineStatus status;
  final StatusSubcode? subcode;

  const StatusUpdateResult({
    required this.status,
    this.subcode,
    required super.rawString,
  }) : super(type: GrblMessageResultType.statusUpdate);
}

/// Coordinates update result
class CoordinatesUpdateResult extends GrblMessageResult {
  final ParsedPosition? workPosition;
  final ParsedPosition? machinePosition;
  final ParsedPosition? workCoordinateOffsets;
  final WorkCoordinateSystem? workCoordinateSystem;

  const CoordinatesUpdateResult({
    required this.workPosition,
    required this.machinePosition,
    this.workCoordinateOffsets,
    this.workCoordinateSystem,
    required super.rawString,
  }) : super(type: GrblMessageResultType.coordinatesUpdate);
}

/// NGC parameter fixture offset result from `$#` response.
///
/// Represents a single `[Gnn:x,y,z]` line. `systemNumber` maps G54=0..G59=5
/// for work coordinate systems. G28, G30, G92 are also parsed but are not WCS.
class FixtureOffsetResult extends GrblMessageResult {
  /// G-code number (e.g. 54 for G54, 28 for G28, 92 for G92). G59.1 to
  /// G59.3 carry 59 here and their sub-index in [subNumber].
  final int gCodeNumber;

  /// The sub-index of G59.1 (1), G59.2 (2), or G59.3 (3); null for every
  /// other code.
  final int? subNumber;

  /// Parsed XYZ offset.
  final ParsedPosition offset;

  /// The first work coordinate system code, G54.
  static const int firstSystem = 54;

  /// The last code of the integer-numbered systems, G59, which the
  /// extended systems G59.1 to G59.3 follow.
  static const int lastNumberedSystem = 59;

  /// How many systems follow G59: G59.1, G59.2, and G59.3.
  static const int extendedSystemCount = 3;

  const FixtureOffsetResult({
    required this.gCodeNumber,
    this.subNumber,
    required this.offset,
    required super.rawString,
  }) : super(type: GrblMessageResultType.fixtureOffsetReceived);

  /// WCS system number (0=G54, ..., 5=G59, 6=G59.1, ..., 8=G59.3). -1 if
  /// not a WCS.
  int get systemNumber => isWorkCoordinateSystem
      ? gCodeNumber - firstSystem + (subNumber ?? 0)
      : -1;

  /// G-code name (e.g. "G54", "G28", "G59.3").
  String get gCodeName =>
      subNumber == null ? 'G$gCodeNumber' : 'G$gCodeNumber.$subNumber';

  /// Whether this is a work coordinate system (G54–G59.3).
  bool get isWorkCoordinateSystem =>
      gCodeNumber >= firstSystem && gCodeNumber <= lastNumberedSystem;
}

/// Tool length offset result from `[TLO:…]` in `$#` response.
class TloOffsetResult extends GrblMessageResult {
  /// TLO value (Z-axis offset). The X and Y values of the per-axis form
  /// are not kept.
  final double offset;

  const TloOffsetResult({required this.offset, required super.rawString})
    : super(type: GrblMessageResultType.tloOffsetReceived);
}

/// Spindle update result
class SpindleUpdateResult extends GrblMessageResult {
  final SpindleState spindleState;

  const SpindleUpdateResult({
    required this.spindleState,
    required super.rawString,
  }) : super(type: GrblMessageResultType.spindleUpdate);
}

/// Feed update result
class FeedUpdateResult extends GrblMessageResult {
  final FeedState feedState;

  const FeedUpdateResult({required this.feedState, required super.rawString})
    : super(type: GrblMessageResultType.feedUpdate);
}

/// Codes update result
class CodesUpdateResult extends GrblMessageResult {
  final ActiveCodes activeCodes;

  const CodesUpdateResult({required this.activeCodes, required super.rawString})
    : super(type: GrblMessageResultType.codesUpdate);
}

/// Configuration received result
class ConfigurationReceivedResult extends GrblMessageResult {
  final MachineConfiguration configuration;

  const ConfigurationReceivedResult({
    required this.configuration,
    required super.rawString,
  }) : super(type: GrblMessageResultType.configurationReceived);
}

/// grblHAL detected result
class GrblHalDetectedResult extends GrblMessageResult {
  final String version;

  const GrblHalDetectedResult({required this.version, required super.rawString})
    : super(type: GrblMessageResultType.grblHalDetected);
}

/// Acknowledgment result (for "ok" responses)
class AcknowledmentResult extends GrblMessageResult {
  const AcknowledmentResult({required super.rawString})
    : super(type: GrblMessageResultType.acknowledgment);
}

/// Configuration setting result (for individual $N=value settings)
class ConfigurationSettingResult extends GrblMessageResult {
  final int settingNumber;
  final String value;
  final String? description;

  const ConfigurationSettingResult({
    required this.settingNumber,
    required this.value,
    this.description,
    required super.rawString,
  }) : super(type: GrblMessageResultType.configurationSettingReceived);
}

/// Firmware welcome result.
sealed class FirmwareWelcomeResult extends GrblMessageResult {
  final String welcomeMessage;

  const FirmwareWelcomeResult({
    required this.welcomeMessage,
    required super.rawString,
  }) : super(type: GrblMessageResultType.firmwareWelcomeReceived);
}

/// Welcome banner with a recognized firmware version string.
final class FirmwareWelcomeWithVersion extends FirmwareWelcomeResult {
  final String firmwareVersion;

  const FirmwareWelcomeWithVersion({
    required super.welcomeMessage,
    required this.firmwareVersion,
    required super.rawString,
  });
}

/// Welcome banner without a parseable firmware version.
final class FirmwareWelcomeGeneric extends FirmwareWelcomeResult {
  const FirmwareWelcomeGeneric({
    required super.welcomeMessage,
    required super.rawString,
  });
}

/// Alarm added result
class AlarmAddedResult extends GrblMessageResult {
  final String alarm;
  final int alarmCode;
  final String description;
  final GrblAlarm grblAlarm;

  const AlarmAddedResult({
    required this.alarm,
    required this.alarmCode,
    required this.description,
    required this.grblAlarm,
    required super.rawString,
  }) : super(type: GrblMessageResultType.alarmAdded);
}

/// Error added result
class ErrorAddedResult extends GrblMessageResult {
  final String error;
  final int errorCode;
  final String description;
  final GrblError grblError;

  const ErrorAddedResult({
    required this.error,
    required this.errorCode,
    required this.description,
    required this.grblError,
    required super.rawString,
  }) : super(type: GrblMessageResultType.errorAdded);
}

/// Plugins detected result
class PluginsDetectedResult extends GrblMessageResult {
  final List<String> plugins;

  const PluginsDetectedResult({required this.plugins, required super.rawString})
    : super(type: GrblMessageResultType.pluginsDetected);
}

/// System info updated result
class SystemInfoUpdatedResult extends GrblMessageResult {
  final Map<String, String> systemInfo;

  const SystemInfoUpdatedResult({
    required this.systemInfo,
    required super.rawString,
  }) : super(type: GrblMessageResultType.infoUpdate);
}

/// Buffer configuration updated result
class BufferConfigurationUpdateResult extends GrblMessageResult {
  final GrblBufferConfiguration bufferConfiguration;

  const BufferConfigurationUpdateResult({
    required this.bufferConfiguration,
    required super.rawString,
  }) : super(type: GrblMessageResultType.bufferConfigurationUpdate);
}

/// Capabilities configuration result (from NEWOPT messages)
class CapabilitiesUpdateResult extends GrblMessageResult {
  final GrblCapabilitiesConfiguration capabilities;

  const CapabilitiesUpdateResult({
    required this.capabilities,
    required super.rawString,
  }) : super(type: GrblMessageResultType.capabilitiesUpdate);
}

/// Combined options result (from OPT messages containing both buffer and capabilities)
class OptionsParseResult extends GrblMessageResult {
  final GrblBufferConfiguration bufferConfiguration;
  final GrblCapabilitiesConfiguration capabilities;

  const OptionsParseResult({
    required this.bufferConfiguration,
    required this.capabilities,
    required super.rawString,
  }) : super(type: GrblMessageResultType.bufferConfigurationUpdate);
}

/// Setting metadata result
class SettingMetadataResult extends GrblMessageResult {
  final String rawMessage;
  final SettingMetadata settingMetadata;

  const SettingMetadataResult({
    required this.rawMessage,
    required this.settingMetadata,
    required super.rawString,
  }) : super(type: GrblMessageResultType.settingMetadata);
}

/// Setting group metadata result
class SettingGroupMetadataResult extends GrblMessageResult {
  final String rawMessage;
  final SettingGroup settingGroup;

  const SettingGroupMetadataResult({
    required this.rawMessage,
    required this.settingGroup,
    required super.rawString,
  }) : super(type: GrblMessageResultType.settingGroupMetadata);
}

/// Buffer status update result
class BufferStatusUpdateResult extends GrblMessageResult {
  final int plannerBlocksAvailable;
  final int rxBytesAvailable;

  const BufferStatusUpdateResult({
    required this.plannerBlocksAvailable,
    required this.rxBytesAvailable,
    required super.rawString,
  }) : super(type: GrblMessageResultType.bufferStatusUpdate);
}

/// Override status update result
class OverrideUpdateResult extends GrblMessageResult {
  final int feedOverride;
  final int rapidsOverride;
  final int spindleOverride;

  const OverrideUpdateResult({
    required this.feedOverride,
    required this.rapidsOverride,
    required this.spindleOverride,
    required super.rawString,
  }) : super(type: GrblMessageResultType.overrideUpdate);
}

/// Feedback message result (from [MSG:...] responses)
class FeedbackMessageResult extends GrblMessageResult {
  final String message;

  const FeedbackMessageResult({required this.message, required super.rawString})
    : super(type: GrblMessageResultType.feedbackMessage);
}

/// G-code parser state result (from [GC:...] response to $G)
class GCodeStateResult extends GrblMessageResult {
  final String activeGCodes;

  const GCodeStateResult({required this.activeGCodes, required super.rawString})
    : super(type: GrblMessageResultType.gCodeState);
}

/// Probe result message (from [PRB:x,y,z:s] after G38.x)
class ProbeResultMessage extends GrblMessageResult {
  final ParsedPosition position;
  final bool success;

  const ProbeResultMessage({
    required this.position,
    required this.success,
    required super.rawString,
  }) : super(type: GrblMessageResultType.probeResult);
}

/// Unknown/unhandled message result
class UnknownMessageResult extends GrblMessageResult {
  final String content;

  const UnknownMessageResult({required this.content, required super.rawString})
    : super(type: GrblMessageResultType.unknown);
}

/// Error during message parsing
class GrblMessageParsingError {
  final String message;
  final String originalContent;
  final Exception cause;

  const GrblMessageParsingError({
    required this.message,
    required this.originalContent,
    required this.cause,
  });
}
