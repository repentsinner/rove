import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// Protocol-neutral tool change mode.
///
/// Describes how the controller handles M6 tool change commands.
/// The protocol adapter derives this from controller-specific settings
/// (e.g. grblHAL `$341` bit field).
enum ToolChangeMode {
  /// Controller ignores M6 commands.
  ignore,

  /// Controller pauses at M6 for manual operator intervention.
  /// The sender controls all probe and positioning sequences.
  manual,

  /// Controller performs semi-automatic tool change (moves to
  /// predefined position, waits for operator confirmation).
  semiAutomatic,

  /// Controller performs fully automatic tool change with
  /// autonomous probe sequences.
  automatic;

  /// The mode's name as a surface shows it.
  String get displayName => switch (this) {
    ignore => 'Ignore',
    manual => 'Manual',
    semiAutomatic => 'Semi-Automatic',
    automatic => 'Automatic',
  };
}

/// A single machine configuration setting (index + string value).
@immutable
class ConfigurationEntry extends Equatable {
  final int index;
  final String value;

  const ConfigurationEntry({required this.index, required this.value});

  /// Parse as numeric value. Returns null if not a number.
  double? get numericValue => double.tryParse(value);

  /// Parse as boolean (non-zero = true).
  bool? get booleanValue {
    final n = numericValue;
    if (n == null) return null;
    return n != 0;
  }

  @override
  List<Object?> get props => [index, value];
}

/// Complete machine configuration entity.
///
/// Holds all controller settings as index-value pairs with typed
/// accessors for commonly used settings. Protocol-agnostic — the
/// setting numbers follow the grblHAL convention but the type is
/// owned by the domain.
@immutable
class MachineConfiguration extends Equatable {
  final Map<int, ConfigurationEntry> settings;
  final bool isComplete;
  final String? firmwareVersion;

  /// Each linear axis's soft-limit range in machine position (mm), for a
  /// controller that reports the range itself rather than settings to
  /// derive it from. Empty for grblHAL, whose range derives from its
  /// `$`-settings (`WorkEnvelope.axisRange`).
  final Map<Axis, (double, double)> softLimits;

  MachineConfiguration({
    Map<int, ConfigurationEntry> settings = const {},
    this.isComplete = false,
    this.firmwareVersion,
    Map<Axis, (double, double)> softLimits = const {},
  }) : settings = Map.unmodifiable(settings),
       softLimits = Map.unmodifiable(softLimits);

  /// Get setting by number.
  ConfigurationEntry? getSetting(int number) => settings[number];

  /// Get numeric value for setting.
  double? getNumeric(int number) => getSetting(number)?.numericValue;

  /// Get boolean value for setting.
  bool? getBoolean(int number) => getSetting(number)?.booleanValue;

  /// Get string value for setting.
  String? getString(int number) => getSetting(number)?.value;

  // ── Axis steps per mm ──────────────────────────────────────────────
  double? get xStepsPerMm => getNumeric(100);
  double? get yStepsPerMm => getNumeric(101);
  double? get zStepsPerMm => getNumeric(102);

  // ── Maximum rates (mm/min) ─────────────────────────────────────────
  double? get xMaxRate => getNumeric(110);
  double? get yMaxRate => getNumeric(111);
  double? get zMaxRate => getNumeric(112);

  /// Per-axis max rate (mm/min) for [axis]. Returns null when the
  /// corresponding `$11x` setting is absent. Used by the jog domain
  /// to resolve dispatch feed rate at use-case boundary (§spec:jogging).
  double? axisMaxRate(Axis axis) => switch (axis) {
    Axis.x => xMaxRate,
    Axis.y => yMaxRate,
    Axis.z => zMaxRate,
    _ => null,
  };

  // ── Acceleration (mm/sec^2) ────────────────────────────────────────
  double? get xAcceleration => getNumeric(120);
  double? get yAcceleration => getNumeric(121);
  double? get zAcceleration => getNumeric(122);

  // ── Maximum travel (mm) ────────────────────────────────────────────
  double? get xMaxTravel => getNumeric(130);
  double? get yMaxTravel => getNumeric(131);
  double? get zMaxTravel => getNumeric(132);

  // ── Common settings ────────────────────────────────────────────────
  /// Whether the controller reports positions in inches (`$13`).
  bool? get reportInches => getBoolean(13);
  bool? get softLimitsEnable => getBoolean(20);
  bool? get hardLimitsEnable => getBoolean(21);

  /// Whether the homing cycle is enabled: bit 0 of the homing flags
  /// (`$22`), whose other bits are options such as force-origin.
  bool? get homingEnable => switch (getNumeric(22)?.toInt()) {
    final flags? => flags & _homingEnableBit != 0,
    null => null,
  };

  /// The `$22` bit that enables the homing cycle.
  static const int _homingEnableBit = 1;
  double? get homingPullOff => getNumeric(27);
  double? get spindleMaxRpm => getNumeric(30);
  double? get spindleMinRpm => getNumeric(31);
  int? get statusReport => getNumeric(10)?.toInt();

  /// Whether the status report mask (`$10`) includes the pin state, so a
  /// report names every active pin and a pin it omits is at rest. Null
  /// until the controller reports the mask.
  bool? get statusReportsPins => switch (statusReport) {
    final mask? => mask & _statusReportPinStateBit != 0,
    null => null,
  };

  /// The `$10` bit that adds the pin state to the status report.
  static const int _statusReportPinStateBit = 16;

  // ── Tool change ─────────────────────────────────────────────────
  /// Tool change mode derived from setting 341.
  ///
  /// Returns null when the setting is absent (controller may not
  /// support configurable tool change). The protocol adapter maps
  /// the raw value to domain semantics.
  ToolChangeMode? get toolChangeMode {
    final value = getNumeric(341)?.toInt();
    if (value == null) return null;
    return switch (value) {
      0 => ToolChangeMode.ignore,
      1 => ToolChangeMode.manual,
      2 => ToolChangeMode.semiAutomatic,
      3 => ToolChangeMode.automatic,
      _ => ToolChangeMode.ignore,
    };
  }

  @override
  List<Object?> get props => [
    settings,
    isComplete,
    firmwareVersion,
    softLimits,
  ];

  MachineConfiguration copyWith({
    Map<int, ConfigurationEntry>? settings,
    bool? isComplete,
    String? firmwareVersion,
    Map<Axis, (double, double)>? softLimits,
  }) {
    return MachineConfiguration(
      settings: settings ?? this.settings,
      isComplete: isComplete ?? this.isComplete,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      softLimits: softLimits ?? this.softLimits,
    );
  }

  /// Add or update a setting.
  MachineConfiguration withSetting(ConfigurationEntry setting) {
    final newSettings = Map<int, ConfigurationEntry>.from(settings);
    newSettings[setting.index] = setting;
    return copyWith(settings: newSettings);
  }

  /// Whether all three axis travel limits ($130-$132) are present.
  bool get hasWorkEnvelope =>
      xMaxTravel != null && yMaxTravel != null && zMaxTravel != null;

  /// Whether travel limits and max rates are all present.
  bool get hasMachineLimits =>
      hasWorkEnvelope &&
      xMaxRate != null &&
      yMaxRate != null &&
      zMaxRate != null;

  /// Whether minimal required settings are present.
  bool hasMinimalConfiguration() {
    return xStepsPerMm != null &&
        yStepsPerMm != null &&
        zStepsPerMm != null &&
        xMaxRate != null &&
        yMaxRate != null &&
        zMaxRate != null;
  }

  @override
  String toString() {
    final versionInfo = firmwareVersion != null ? ' ($firmwareVersion)' : '';
    return 'MachineConfiguration(${settings.length} settings)$versionInfo';
  }
}
