import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'configuration_setting.dart';

/// Complete grblHAL machine configuration entity
@immutable
class MachineConfiguration extends Equatable {
  final Map<int, ConfigurationSetting> settings;
  final bool isComplete;

  // Firmware information (realistic scope for grblHAL)
  final String? firmwareVersion;

  MachineConfiguration({
    Map<int, ConfigurationSetting> settings = const {},
    this.isComplete = false,
    this.firmwareVersion,
  }) : settings = Map.unmodifiable(settings);

  /// Get setting by number
  ConfigurationSetting? getSetting(int number) => settings[number];

  /// Get numeric value for setting
  double? getNumeric(int number) => getSetting(number)?.numericValue;

  /// Get boolean value for setting
  bool? getBoolean(int number) => getSetting(number)?.booleanValue;

  /// Get string value for setting
  String? getString(int number) => getSetting(number)?.stringValue;

  // Common grblHAL settings with typed accessors
  // Steps per millimeter settings
  double? get xStepsPerMm => getNumeric(100);
  double? get yStepsPerMm => getNumeric(101);
  double? get zStepsPerMm => getNumeric(102);
  double? get aStepsPerMm => getNumeric(103);
  double? get bStepsPerMm => getNumeric(104);
  double? get cStepsPerMm => getNumeric(105);

  // Maximum rate settings (mm/min)
  double? get xMaxRate => getNumeric(110);
  double? get yMaxRate => getNumeric(111);
  double? get zMaxRate => getNumeric(112);
  double? get aMaxRate => getNumeric(113);
  double? get bMaxRate => getNumeric(114);
  double? get cMaxRate => getNumeric(115);

  // Acceleration settings (mm/sec^2)
  double? get xAcceleration => getNumeric(120);
  double? get yAcceleration => getNumeric(121);
  double? get zAcceleration => getNumeric(122);
  double? get aAcceleration => getNumeric(123);
  double? get bAcceleration => getNumeric(124);
  double? get cAcceleration => getNumeric(125);

  // Maximum travel settings (mm)
  double? get xMaxTravel => getNumeric(130);
  double? get yMaxTravel => getNumeric(131);
  double? get zMaxTravel => getNumeric(132);
  double? get aMaxTravel => getNumeric(133);
  double? get bMaxTravel => getNumeric(134);
  double? get cMaxTravel => getNumeric(135);

  // Common configuration settings
  double? get stepPulseTime => getNumeric(0); // Step pulse time (microseconds)
  double? get stepIdleDelay => getNumeric(1); // Step idle delay (milliseconds)
  int? get stepPortInvert =>
      getNumeric(2)?.toInt(); // Step pulse invert (bitmask)
  int? get dirPortInvert =>
      getNumeric(3)?.toInt(); // Direction port invert (bitmask)
  bool? get stepEnableInvert => getBoolean(4); // Step enable invert
  bool? get limitPinsInvert => getBoolean(5); // Limit pins invert
  bool? get probePinInvert => getBoolean(6); // Probe pin invert
  int? get statusReport =>
      getNumeric(10)?.toInt(); // Status report options (bitmask)
  double? get junctionDeviation => getNumeric(11); // Junction deviation (mm)
  double? get arcTolerance => getNumeric(12); // Arc tolerance (mm)
  bool? get reportInches => getBoolean(13); // Report in inches
  int? get controlInvert =>
      getNumeric(14)?.toInt(); // Control signals invert (bitmask)
  int? get coolantInvert =>
      getNumeric(15)?.toInt(); // Coolant pins invert (bitmask)
  int? get spindleInvert =>
      getNumeric(16)?.toInt(); // Spindle pins invert (bitmask)
  int? get controlPullUp =>
      getNumeric(17)?.toInt(); // Control pull-up resistors (bitmask)
  int? get limitPullUp =>
      getNumeric(18)?.toInt(); // Limit pull-up resistors (bitmask)
  int? get probePullUp =>
      getNumeric(19)?.toInt(); // Probe pull-up resistor (bitmask)

  // Soft limits and homing
  bool? get softLimitsEnable => getBoolean(20); // Soft limits enable
  bool? get hardLimitsEnable => getBoolean(21); // Hard limits enable
  bool? get homingEnable => getBoolean(22); // Homing cycle enable
  int? get homingDirInvert =>
      getNumeric(23)?.toInt(); // Homing direction invert (bitmask)
  double? get homingFeed => getNumeric(24); // Homing feed rate (mm/min)
  double? get homingSeek => getNumeric(25); // Homing seek rate (mm/min)
  double? get homingDebounce => getNumeric(26); // Homing debounce delay (ms)
  double? get homingPullOff => getNumeric(27); // Homing pull-off distance (mm)

  // Spindle settings
  double? get spindleMaxRpm => getNumeric(30); // Maximum spindle speed (RPM)
  double? get spindleMinRpm => getNumeric(31); // Minimum spindle speed (RPM)
  int? get laserMode => getNumeric(32)?.toInt(); // Laser mode enable
  double? get spindleTypeSelect => getNumeric(33); // Spindle type select

  // Extended capabilities
  double? get capabilitiesBitfield => getNumeric(666); // Capabilities bitfield

  // Laser settings
  double? get maxLaserPower => getNumeric(730); // Maximum laser power (S-word)

  @override
  List<Object?> get props => [settings, isComplete, firmwareVersion];

  MachineConfiguration copyWith({
    Map<int, ConfigurationSetting>? settings,
    bool? isComplete,
    String? firmwareVersion,
  }) {
    return MachineConfiguration(
      settings: settings ?? this.settings,
      isComplete: isComplete ?? this.isComplete,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
    );
  }

  /// Add or update a setting
  MachineConfiguration withSetting(ConfigurationSetting setting) {
    final newSettings = Map<int, ConfigurationSetting>.from(settings);
    newSettings[setting.index] = setting;

    return copyWith(settings: newSettings);
  }

  /// Add multiple settings
  MachineConfiguration withSettings(List<ConfigurationSetting> newSettings) {
    final updatedSettings = Map<int, ConfigurationSetting>.from(settings);

    for (final setting in newSettings) {
      updatedSettings[setting.index] = setting;
    }

    return copyWith(settings: updatedSettings);
  }

  /// Whether all three axis travel limits ($130–$132) are present.
  ///
  /// When true, a [WorkEnvelope] can be constructed from this configuration.
  /// Consolidates ad-hoc null checks previously scattered across
  /// MachineInitializationUseCase, SceneManager, and WorkEnvelope.fromConfiguration.
  bool get hasWorkEnvelope =>
      xMaxTravel != null && yMaxTravel != null && zMaxTravel != null;

  /// Whether travel limits ($130–$132) and max rates ($110–$112) are all present.
  ///
  /// A superset of [hasWorkEnvelope] — also requires feed rate limits for
  /// full kinematic validation.
  bool get hasMachineLimits =>
      hasWorkEnvelope &&
      xMaxRate != null &&
      yMaxRate != null &&
      zMaxRate != null;

  /// Check if configuration has minimal required settings
  bool hasMinimalConfiguration() {
    // Check for basic axis configuration (X, Y, Z steps and rates)
    return xStepsPerMm != null &&
        yStepsPerMm != null &&
        zStepsPerMm != null &&
        xMaxRate != null &&
        yMaxRate != null &&
        zMaxRate != null;
  }

  /// Check if critical settings are present
  bool hasCriticalSettings() {
    // Check for steps per unit for all three main axes
    return xStepsPerMm != null && yStepsPerMm != null && zStepsPerMm != null;
  }

  @override
  String toString() {
    final versionInfo = firmwareVersion != null ? ' ($firmwareVersion)' : '';

    return 'MachineConfiguration(${settings.length} settings)$versionInfo';
  }
}
