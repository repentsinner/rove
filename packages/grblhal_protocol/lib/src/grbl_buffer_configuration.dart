import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// grblHAL buffer configuration value object parsed from OPT messages only
///
/// Represents the buffer sizes discovered from grblHAL controller OPT messages.
/// This is the authoritative source for buffer sizing instead of hardcoding values.
/// Note: Only OPT messages contain buffer data, NEWOPT messages do not.
///
/// Example OPT message: [OPT:VNMZSL,15,128,3]
/// - plannerBlocks: Number of planner blocks (15 in example)
/// - rxBuffer: RX buffer size in bytes (128 in example)
/// - txBuffer: TX buffer size in bytes (3 in example, optional)
@immutable
class GrblBufferConfiguration extends Equatable {
  /// Number of planner blocks available in the controller
  final int plannerBlocks;

  /// RX buffer size in bytes
  final int rxBufferSize;

  /// TX buffer size in bytes (optional, may not be reported)
  final int? txBufferSize;

  /// Raw options flags string (e.g., "VNMZSL")
  final String optionsFlags;

  /// Source message that provided this configuration
  final String sourceMessage;

  const GrblBufferConfiguration({
    required this.plannerBlocks,
    required this.rxBufferSize,
    this.txBufferSize,
    required this.optionsFlags,
    required this.sourceMessage,
  });

  @override
  List<Object?> get props => [
    plannerBlocks,
    rxBufferSize,
    txBufferSize,
    optionsFlags,
    sourceMessage,
  ];

  /// Create a copy with updated values
  GrblBufferConfiguration copyWith({
    int? plannerBlocks,
    int? rxBufferSize,
    int? txBufferSize,
    String? optionsFlags,
    String? sourceMessage,
  }) {
    return GrblBufferConfiguration(
      plannerBlocks: plannerBlocks ?? this.plannerBlocks,
      rxBufferSize: rxBufferSize ?? this.rxBufferSize,
      txBufferSize: txBufferSize ?? this.txBufferSize,
      optionsFlags: optionsFlags ?? this.optionsFlags,
      sourceMessage: sourceMessage ?? this.sourceMessage,
    );
  }

  /// Parse buffer configuration from OPT message only
  ///
  /// OPT format: [OPT:flags,plannerBlocks,rxBuffer,txBuffer?]
  /// Returns null if the message cannot be parsed or is not OPT format
  static GrblBufferConfiguration? fromOptionsMessage(String message) {
    // Must be bracketed message
    if (!message.startsWith('[') || !message.endsWith(']')) {
      return null;
    }

    // Remove brackets and check for OPT prefix only
    final content = message.substring(1, message.length - 1);
    if (!content.startsWith('OPT:')) {
      return null;
    }

    final parts = content.substring(4).split(','); // Remove "OPT:" prefix
    if (parts.length < 3) {
      return null; // Need at least options flags, planner blocks, and rx buffer
    }

    try {
      final optionsFlags = parts[0];

      // Validate that flags are not empty
      if (optionsFlags.isEmpty) {
        return null;
      }

      final plannerBlocks = int.parse(parts[1]);
      final rxBufferSize = int.parse(parts[2]);
      final txBufferSize = parts.length > 3 ? int.tryParse(parts[3]) : null;

      return GrblBufferConfiguration(
        plannerBlocks: plannerBlocks,
        rxBufferSize: rxBufferSize,
        txBufferSize: txBufferSize,
        optionsFlags: optionsFlags,
        sourceMessage: message,
      );
    } on FormatException {
      // Invalid format - return null
      return null;
    }
  }

  /// Check if variable spindle is supported
  bool get supportsVariableSpindle => optionsFlags.contains('V');

  /// Check if coolant mist is supported
  bool get supportsCoolantMist => optionsFlags.contains('M');

  /// Check if homing is supported
  bool get supportsHoming => optionsFlags.contains('H');

  /// Check if limit switches are supported
  bool get supportsLimits => optionsFlags.contains('L');

  /// Check if probe is supported
  bool get supportsProbe => optionsFlags.contains('P');

  /// Check if safety door is supported
  bool get supportsSafetyDoor => optionsFlags.contains('S');

  /// Check if spindle direction control is supported
  bool get supportsSpindleDirection => optionsFlags.contains('D');

  /// Get formatted summary for debugging
  String get debugSummary =>
      'GrblBufferConfiguration(plannerBlocks: $plannerBlocks, '
      'rxBuffer: $rxBufferSize, options: $optionsFlags)';

  @override
  String toString() => debugSummary;
}
