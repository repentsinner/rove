/// Enumeration of all known grblHAL capabilities
///
/// Provides type-safe access to grblHAL controller capabilities instead of
/// error-prone string matching. Covers OPT flags, NEWOPT capabilities, and
/// valued capabilities with associated data.
///
/// Based on grblHAL OPTIONS and NEWOPT message formats.
enum GrblCapability {
  // Traditional OPT flags
  /// Variable spindle control (V flag)
  variableSpindle('V', .opt, 'Variable spindle control'),

  /// Line numbers support (N flag)
  lineNumbers('N', .opt, 'Line numbers in G-code'),

  /// Coolant mist support (M flag)
  coolantMist('M', .opt, 'Coolant mist control'),

  /// Coolant flood support (Z flag)
  coolantFlood('Z', .opt, 'Coolant flood control'),

  /// Safety door support (S flag)
  safetyDoor('S', .opt, 'Safety door monitoring'),

  /// Limit switches support (L flag)
  limits('L', .opt, 'Limit switches'),

  /// Homing cycle support (H flag)
  homing('H', .opt, 'Homing cycle'),

  /// Probe support (P flag)
  probe('P', .opt, 'Probe input'),

  /// Spindle direction control (D flag)
  spindleDirection('D', .opt, 'Spindle direction control'),

  /// Tool change support (T flag)
  toolChange('T', .opt, 'Tool change support'),

  /// Parking support (R flag)
  parking('R', .opt, 'Parking motion'),

  // Extended NEWOPT capabilities
  /// Enumeration support for settings and parameters
  enumerations('ENUMS', .newopt, 'Settings/parameter enumerations'),

  /// Enhanced real-time commands (positive)
  enhancedRealtimePlus(
    'RT+',
    .newopt,

    'Enhanced real-time commands (extended)',
  ),

  /// Enhanced real-time commands (negative/minimal)
  enhancedRealtimeMinus(
    'RT-',
    .newopt,

    'Enhanced real-time commands (minimal)',
  ),

  /// Emergency stop support
  emergencyStop('ES', .newopt, 'Emergency stop'),

  /// Settings editor support
  settingsEditor('SED', .newopt, 'Settings editor'),

  /// Ethernet connectivity
  ethernet('ETH', .newopt, 'Ethernet network connectivity'),

  /// FTP server support
  ftp('FTP', .newopt, 'FTP server'),

  /// SD card support
  sdCard('SD', .newopt, 'SD card storage'),

  /// Bluetooth connectivity
  bluetooth('BT', .newopt, 'Bluetooth connectivity'),

  /// WiFi connectivity
  wifi('WIFI', .newopt, 'WiFi connectivity'),

  /// WebDAV support
  webdav('WEBDAV', .newopt, 'WebDAV file access'),

  /// Home switches (separate from limits)
  homeSwitches('HOME', .newopt, 'Dedicated home switches'),

  /// No probe support (explicit disable)
  noProbe('NOPROBE', .newopt, 'Probe explicitly disabled'),

  /// Laser mode support
  laser('LASER', .newopt, 'Laser mode operation'),

  /// Spindle sync support
  spindleSync('SYNC', .newopt, 'Spindle synchronization'),

  /// Additional axes support (4th, 5th, 6th axis)
  additionalAxes('AXES', .newopt, 'Additional rotary/linear axes'),

  /// Gang axes support (dual motor axes)
  gangAxes('GANG', .newopt, 'Gang/dual motor axes'),

  /// Odometer/usage tracking
  odometer('ODO', .newopt, 'Usage/runtime tracking'),

  // Valued capabilities (with associated data)
  /// TMC stepper driver support with version
  tmcDrivers('TMC', .valued, 'TMC stepper drivers'),

  /// Number of available axes
  axisCount('AXES', .valued, 'Total number of axes'),

  /// Spindle count for multi-spindle setups
  spindleCount('SPINDLES', .valued, 'Number of spindles'),

  /// Coolant output count
  coolantCount('COOLANT', .valued, 'Number of coolant outputs');

  const GrblCapability(this.token, this.source, this.description);

  /// The string token used in grblHAL messages
  final String token;

  /// The source/category of this capability
  final CapabilitySource source;

  /// Human-readable description of the capability
  final String description;

  /// Find capability by token string (case-sensitive)
  static GrblCapability? fromToken(String token) {
    for (final capability in GrblCapability.values) {
      if (capability.token == token) {
        return capability;
      }
    }

    return null;
  }

  /// Get all capabilities from a specific source
  static List<GrblCapability> fromSource(CapabilitySource source) {
    return GrblCapability.values.where((cap) => cap.source == source).toList();
  }

  /// Get all OPT flag capabilities
  static List<GrblCapability> get optCapabilities => fromSource(.opt);

  /// Get all NEWOPT capabilities
  static List<GrblCapability> get newoptCapabilities => fromSource(.newopt);

  /// Get all valued capabilities
  static List<GrblCapability> get valuedCapabilities => fromSource(.valued);

  @override
  String toString() => '$token ($description)';
}

/// Source/category of grblHAL capabilities
enum CapabilitySource {
  /// Traditional single-character flags from OPT messages (e.g., "VNMZSL")
  opt('OPT flags'),

  /// Extended capabilities from NEWOPT messages (e.g., "ENUMS", "ETH")
  newopt('NEWOPT capabilities'),

  /// Capabilities with associated values (e.g., "TMC=7")
  valued('Valued capabilities');

  const CapabilitySource(this.description);

  /// Human-readable description
  final String description;

  @override
  String toString() => description;
}
