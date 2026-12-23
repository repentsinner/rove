import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

part 'grbl_override_commands.dart';

/// Sealed base class for all grblHAL/GRBL command messages
///
/// This provides type safety and encapsulation for the send-side of communication,
/// mirroring the structured approach used for receive-side message parsing.
///
/// The hierarchy models grblHAL's fundamental execution semantics:
/// - GrblRealtimeCommand: Immediate execution, interrupts current operations
/// - GrblBufferedCommand: Queued execution, processed sequentially
///
/// Being sealed prevents external inheritance and enables exhaustive pattern matching.
@immutable
sealed class GrblCommandMessage extends Equatable {
  const GrblCommandMessage();

  /// Convert command to grblHAL text format
  /// Returns null for commands that only support raw bytes
  String? toGrblString();

  /// Convert command to grblHAL raw bytes format
  /// Returns null for commands that only support text
  List<int>? toRawBytes();

  /// Check if this is a real-time command (uses raw bytes)
  bool get isRealTimeCommand => toRawBytes() != null;

  /// Check if this is a text command (uses string format)
  bool get isTextCommand => toGrblString() != null;
}

/// Enum for grblHAL extension command codes
///
/// These represent the various metadata and configuration requests
/// available in grblHAL firmware for querying system information.
enum GrblExtensionCode {
  /// Settings metadata - describes all machine settings with names, units, ranges
  settingsMetadata('ES', 'Settings Metadata'),

  /// Settings groups - organizes settings into logical categories
  settingsGroups('EG', 'Settings Groups'),

  /// Alarm metadata - describes all alarm codes with explanations
  alarmMetadata('EA', 'Alarm Metadata'),

  /// Error metadata - describes all error codes with explanations
  errorMetadata('EE', 'Error Metadata'),

  /// Alarm groups - organizes alarms into logical categories
  alarmGroups('EAG', 'Alarm Groups'),

  /// Error groups - organizes errors into logical categories
  errorGroups('EEG', 'Error Groups');

  const GrblExtensionCode(this.code, this.description);

  /// The actual command code sent to grblHAL (e.g., 'ES', 'EA')
  final String code;

  /// Human-readable description of what this extension provides
  final String description;
}

/// Sealed class for real-time commands that execute immediately
///
/// Real-time commands in grblHAL:
/// - Execute immediately without queueing
/// - Interrupt current operations
/// - Use single-byte commands (0x80-0xFF range)
/// - Cannot be buffered or flow-controlled
/// - Essential for emergency stops, status queries, jog cancellation
sealed class GrblRealtimeCommand extends GrblCommandMessage {
  const GrblRealtimeCommand();

  /// Real-time commands MUST provide raw bytes
  @override
  List<int> toRawBytes();

  /// Real-time commands never use text format
  @override
  String? toGrblString() => null;

  /// All real-time commands use raw bytes
  @override
  bool get isRealTimeCommand => true;

  /// Real-time commands don't use text format
  @override
  bool get isTextCommand => false;
}

/// Sealed class for buffered commands that are queued for execution
///
/// Buffered commands in grblHAL:
/// - Queued and processed sequentially
/// - Subject to flow control and buffering
/// - Use text-based G-code or system command format
/// - Can be paused, stopped, or interrupted by real-time commands
/// - Include all G-code, system settings, and configuration commands
sealed class GrblBufferedCommand extends GrblCommandMessage {
  const GrblBufferedCommand();

  /// Buffered commands MUST provide text format
  @override
  String toGrblString();

  /// Buffered commands rarely use raw bytes
  @override
  List<int>? toRawBytes() => null;

  /// Buffered commands use text format
  @override
  bool get isTextCommand => true;

  /// Buffered commands don't use raw bytes
  @override
  bool get isRealTimeCommand => false;
}

/// Request machine status (real-time command)
/// grblHAL uses 0x80 as the preferred status request byte
final class GrblStatusRequest extends GrblRealtimeCommand {
  const GrblStatusRequest();

  @override
  List<int> toRawBytes() => const [0x80]; // grblHAL preferred status request

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblStatusRequest()';
}

/// Request all machine settings
final class GrblSettingsRequest extends GrblBufferedCommand {
  const GrblSettingsRequest();

  @override
  String toGrblString() => '\$\$';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSettingsRequest()';
}

/// Request build info and plugin information
final class GrblBuildInfoRequest extends GrblBufferedCommand {
  const GrblBuildInfoRequest();

  @override
  String toGrblString() => '\$I';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblBuildInfoRequest()';
}

/// Request work-coordinate (fixture) offsets and related parameters
final class GrblFixtureOffsetsRequest extends GrblBufferedCommand {
  const GrblFixtureOffsetsRequest();

  @override
  String toGrblString() => '\$#';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFixtureOffsetsRequest()';
}

/// Request parser state (active modal groups)
final class GrblParserStateRequest extends GrblBufferedCommand {
  const GrblParserStateRequest();

  @override
  String toGrblString() => '\$G';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblParserStateRequest()';
}

/// Toggle check mode (parser-only validation without motion)
final class GrblCheckModeToggle extends GrblBufferedCommand {
  const GrblCheckModeToggle();

  @override
  String toGrblString() => '\$C';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblCheckModeToggle()';
}

/// Set a specific grblHAL setting
final class GrblSettingUpdate extends GrblBufferedCommand {
  const GrblSettingUpdate({required this.settingNumber, required this.value});

  final int settingNumber;
  final String value;

  @override
  String toGrblString() => '\$$settingNumber=$value';

  @override
  List<Object?> get props => [settingNumber, value];

  @override
  String toString() => 'GrblSettingUpdate(\$$settingNumber=$value)';
}

/// Request specific setting value
final class GrblSettingQuery extends GrblBufferedCommand {
  const GrblSettingQuery(this.settingNumber);

  final int settingNumber;

  @override
  String toGrblString() => '\$$settingNumber';

  @override
  List<Object?> get props => [settingNumber];

  @override
  String toString() => 'GrblSettingQuery(\$$settingNumber)';
}

/// Machine unlock command (after alarm state)
final class GrblUnlockCommand extends GrblBufferedCommand {
  const GrblUnlockCommand();

  @override
  String toGrblString() => '\$X';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblUnlockCommand()';
}

/// Machine homing command
final class GrblHomingCommand extends GrblBufferedCommand {
  const GrblHomingCommand();

  @override
  String toGrblString() => '\$H';

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblHomingCommand()';
}

/// Real-time feed hold command
final class GrblFeedHoldCommand extends GrblRealtimeCommand {
  const GrblFeedHoldCommand();

  @override
  List<int> toRawBytes() => const [0x21]; // '!' ASCII

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFeedHoldCommand()';
}

/// Real-time cycle start/resume command
final class GrblCycleStartCommand extends GrblRealtimeCommand {
  const GrblCycleStartCommand();

  @override
  List<int> toRawBytes() => const [0x7E]; // '~' ASCII

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblCycleStartCommand()';
}

/// Real-time soft reset command
final class GrblSoftResetCommand extends GrblRealtimeCommand {
  const GrblSoftResetCommand();

  @override
  List<int> toRawBytes() => const [0x18]; // Ctrl-X ASCII

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSoftResetCommand()';
}

/// Real-time jog cancel command
final class GrblJogCancelCommand extends GrblRealtimeCommand {
  const GrblJogCancelCommand();

  @override
  List<int> toRawBytes() => const [0x85]; // Jog cancel ASCII

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblJogCancelCommand()';
}

/// Real-time safety door command
final class GrblSafetyDoorCommand extends GrblRealtimeCommand {
  const GrblSafetyDoorCommand();

  @override
  List<int> toRawBytes() => const [0x84]; // Safety door ASCII

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSafetyDoorCommand()';
}

/// Request complete real-time report with all elements
/// This is the command used in initialization (0x87)
final class GrblCompleteReportCommand extends GrblRealtimeCommand {
  const GrblCompleteReportCommand();

  @override
  List<int> toRawBytes() => const [0x87];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblCompleteReportCommand()';
}

/// grblHAL extension settings requests
///
/// Provides type-safe access to grblHAL's extended metadata commands.
/// Uses enum to prevent invalid extension codes and improve code clarity.
final class GrblExtensionSettingsRequest extends GrblBufferedCommand {
  const GrblExtensionSettingsRequest(this.extensionCode);

  /// The specific extension metadata to request
  final GrblExtensionCode extensionCode;

  @override
  String toGrblString() => '\$${extensionCode.code}';

  @override
  List<Object?> get props => [extensionCode];

  @override
  String toString() => 'GrblExtensionSettingsRequest(\$${extensionCode.code})';
}

/// Generic system command (for less common commands)
final class GrblSystemCommand extends GrblBufferedCommand {
  const GrblSystemCommand(this.command);

  final String command;

  @override
  String toGrblString() => command;

  @override
  List<Object?> get props => [command];

  @override
  String toString() => 'GrblSystemCommand($command)';
}
