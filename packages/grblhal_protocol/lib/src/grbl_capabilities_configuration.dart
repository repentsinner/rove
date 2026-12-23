import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'grbl_capability.dart';

/// grblHAL capabilities configuration value object parsed from OPT and NEWOPT messages
///
/// Represents the capabilities and features available in the grblHAL controller.
/// This is a sealed value object that combines capability information from both
/// OPT message flags (e.g., "VNMZSL") and NEWOPT extended capabilities.
///
/// Example capability sources:
/// - OPT flags: V (variable spindle), N (line numbers), M (coolant mist), etc.
/// - NEWOPT capabilities: ENUMS, RT+, HOME, ES, SED, ETH, FTP, TMC=7, etc.
@immutable
final class GrblCapabilitiesConfiguration extends Equatable {
  /// Traditional capability flags from OPT messages (e.g., "VNMZSL")
  final String optFlags;

  /// Extended capabilities from NEWOPT messages
  final Set<String> extendedCapabilities;

  /// Capability values with associated data (e.g., "TMC" -> "7")
  final Map<String, String> capabilityValues;

  /// Source messages that provided this configuration
  final Set<String> sourceMessages;

  GrblCapabilitiesConfiguration({
    this.optFlags = '',
    Set<String> extendedCapabilities = const {},
    Map<String, String> capabilityValues = const {},
    Set<String> sourceMessages = const {},
  }) : extendedCapabilities = Set.unmodifiable(extendedCapabilities),
       capabilityValues = Map.unmodifiable(capabilityValues),
       sourceMessages = Set.unmodifiable(sourceMessages);

  @override
  List<Object?> get props => [
    optFlags,
    extendedCapabilities,
    capabilityValues,
    sourceMessages,
  ];

  /// Create a copy with updated values
  GrblCapabilitiesConfiguration copyWith({
    String? optFlags,
    Set<String>? extendedCapabilities,
    Map<String, String>? capabilityValues,
    Set<String>? sourceMessages,
  }) {
    return GrblCapabilitiesConfiguration(
      optFlags: optFlags ?? this.optFlags,
      extendedCapabilities: extendedCapabilities ?? this.extendedCapabilities,
      capabilityValues: capabilityValues ?? this.capabilityValues,
      sourceMessages: sourceMessages ?? this.sourceMessages,
    );
  }

  /// Merge capabilities with another configuration (order-independent)
  GrblCapabilitiesConfiguration merge(GrblCapabilitiesConfiguration other) {
    return GrblCapabilitiesConfiguration(
      // Combine OPT flags - prefer non-empty, or concatenate if both have flags
      optFlags: _mergeOptFlags(optFlags, other.optFlags),

      // Union of extended capabilities
      extendedCapabilities: {
        ...extendedCapabilities,
        ...other.extendedCapabilities,
      },

      // Merge capability values - other takes precedence for conflicts
      capabilityValues: {...capabilityValues, ...other.capabilityValues},

      // Union of source messages
      sourceMessages: {...sourceMessages, ...other.sourceMessages},
    );
  }

  /// Parse capabilities from OPT message flags
  static GrblCapabilitiesConfiguration fromOptFlags(
    String flags,
    String sourceMessage,
  ) {
    return GrblCapabilitiesConfiguration(
      optFlags: flags,
      sourceMessages: {sourceMessage},
    );
  }

  /// Parse capabilities from NEWOPT message
  static GrblCapabilitiesConfiguration fromNewoptCapabilities(
    List<String> capabilities,
    String sourceMessage,
  ) {
    final extendedCaps = <String>{};
    final capabilityVals = <String, String>{};

    for (final cap in capabilities) {
      final trimmed = cap.trim();
      if (trimmed.isEmpty) continue;

      if (trimmed.contains('=')) {
        // Handle capabilities with values like "TMC=7"
        final parts = trimmed.split('=');
        if (parts.length == 2) {
          capabilityVals[parts[0]] = parts[1];
          extendedCaps.add(parts[0]); // Also add the capability name
        }
      } else {
        // Simple capability flag
        extendedCaps.add(trimmed);
      }
    }

    return GrblCapabilitiesConfiguration(
      extendedCapabilities: extendedCaps,
      capabilityValues: capabilityVals,
      sourceMessages: {sourceMessage},
    );
  }

  /// Helper to merge OPT flags intelligently
  String _mergeOptFlags(String flags1, String flags2) {
    if (flags1.isEmpty) return flags2;
    if (flags2.isEmpty) return flags1;

    // If both have flags, combine unique characters preserving order
    final combined = <String>{};
    for (final char in flags1.split('')) {
      if (char.isNotEmpty) combined.add(char);
    }
    for (final char in flags2.split('')) {
      if (char.isNotEmpty) combined.add(char);
    }

    return combined.join();
  }

  // Traditional OPT flag checks
  /// Check if variable spindle is supported (V flag from OPT)
  bool get supportsVariableSpindle =>
      hasCapability(GrblCapability.variableSpindle);

  /// Check if coolant mist is supported (M flag from OPT)
  bool get supportsCoolantMist => hasCapability(GrblCapability.coolantMist);

  /// Check if homing is supported (H flag from OPT or HOME capability)
  bool get supportsHoming =>
      hasCapability(GrblCapability.homing) ||
      hasCapability(GrblCapability.homeSwitches);

  /// Check if limit switches are supported (L flag from OPT)
  bool get supportsLimits => hasCapability(GrblCapability.limits);

  /// Check if probe is supported (P flag from OPT, or absence of NOPROBE)
  bool get supportsProbe =>
      hasCapability(GrblCapability.probe) &&
      !hasCapability(GrblCapability.noProbe);

  /// Check if safety door is supported (S flag from OPT)
  bool get supportsSafetyDoor => hasCapability(GrblCapability.safetyDoor);

  /// Check if spindle direction control is supported (D flag from OPT)
  bool get supportsSpindleDirection =>
      hasCapability(GrblCapability.spindleDirection);

  // Extended capability checks
  /// Check if enumerations are available
  bool get supportsEnums => hasCapability(GrblCapability.enumerations);

  /// Check if enhanced real-time commands are supported
  bool get supportsEnhancedRealtime => hasEnhancedRealtime;

  /// Check if emergency stop is available
  bool get supportsEmergencyStop => hasCapability(GrblCapability.emergencyStop);

  /// Check if settings editor is available
  bool get supportsSettingsEditor =>
      hasCapability(GrblCapability.settingsEditor);

  /// Check if Ethernet connectivity is available
  bool get supportsEthernet => hasCapability(GrblCapability.ethernet);

  /// Check if FTP access is available
  bool get supportsFtp => hasCapability(GrblCapability.ftp);

  /// Check if SD card support is available
  bool get supportsSdCard => hasCapability(GrblCapability.sdCard);

  /// Get TMC stepper driver version if available
  String? get tmcVersion => getCapabilityValue(GrblCapability.tmcDrivers);

  /// Check if TMC stepper drivers are supported
  bool get supportsTmcDrivers => hasCapability(GrblCapability.tmcDrivers);

  // Type-safe capability checking methods

  /// Type-safe capability checking using GrblCapability enum
  /// Replaces error-prone string matching with compile-time safe enum checking
  bool hasCapability(GrblCapability capability) {
    switch (capability.source) {
      case .opt:
        return optFlags.contains(capability.token);
      case .newopt:
        return extendedCapabilities.contains(capability.token);
      case .valued:
        return capabilityValues.containsKey(capability.token);
    }
  }

  /// Get value for valued capabilities (e.g., TMC version number)
  /// Returns null if capability is not present or not a valued capability
  String? getCapabilityValue(GrblCapability capability) {
    return capability.source == .valued
        ? capabilityValues[capability.token]
        : null;
  }

  /// Get all supported capabilities as a type-safe enum set
  /// Useful for feature discovery and debugging
  Set<GrblCapability> get supportedCapabilities {
    return GrblCapability.values.where((cap) => hasCapability(cap)).toSet();
  }

  /// Check if any enhanced real-time commands are supported
  /// Covers both RT+ and RT- variants
  bool get hasEnhancedRealtime {
    return hasCapability(GrblCapability.enhancedRealtimePlus) ||
        hasCapability(GrblCapability.enhancedRealtimeMinus);
  }

  /// Get all capabilities as a readable list
  List<String> get allCapabilities {
    final capabilities = <String>[];

    // Add OPT flags as individual capabilities
    for (final flag in optFlags.split('')) {
      if (flag.isNotEmpty) {
        capabilities.add('OPT:$flag');
      }
    }

    // Add extended capabilities
    capabilities.addAll(extendedCapabilities.map((cap) => 'EXT:$cap'));

    // Add valued capabilities
    capabilityValues.forEach((key, value) {
      capabilities.add('VAL:$key=$value');
    });

    return capabilities..sort();
  }

  /// Get formatted summary for debugging
  String get debugSummary =>
      'GrblCapabilitiesConfiguration(opt: $optFlags, '
      'extended: ${extendedCapabilities.length}, '
      'values: ${capabilityValues.length})';

  @override
  String toString() => debugSummary;
}
