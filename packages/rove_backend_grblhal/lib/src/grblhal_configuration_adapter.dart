import 'package:cnc_machine_domain/cnc_machine_domain.dart' as domain;
import 'package:gcode_core/gcode_core.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;

import 'grblhal_setting_policy.dart';

/// Adapts grblHAL [MachineConfiguration] to domain [MachineConfiguration].
///
/// The domain package defines its own MachineConfiguration to avoid
/// depending on grblhal_protocol. This extension bridges the two at
/// the grblHAL backend seam.
extension GrblhalConfigurationAdapter on grblhal.MachineConfiguration {
  domain.MachineConfiguration toDomain() {
    final entries = <int, domain.ConfigurationEntry>{};
    for (final entry in settings.entries) {
      entries[entry.key] = domain.ConfigurationEntry(
        index: entry.value.index,
        value: entry.value.rawValue,
      );
    }
    return domain.MachineConfiguration(
      settings: entries,
      isComplete: isComplete,
      firmwareVersion: firmwareVersion,
    );
  }

  /// Adapts the grbl `$`-settings to the backend-neutral, semantic
  /// [domain.MachineDefinition] (§spec:machine-definition-status-split): per-axis max rate (`$11x`),
  /// travel (`$13x`), and acceleration (`$12x`), plus an editable
  /// [domain.DefinitionEntry] row per present axis setting.
  ///
  /// Additive — the `$`-register map ([toDomain]) is untouched. Every
  /// grbl entry is `editable: true`: settings are live and persistent
  /// (the edit affordance writes them back through the settings use
  /// case). The richer `$ES`-metadata-driven rendering composes at the
  /// panel layer; this carries the axis definition jog and the Profile
  /// panel's rate/travel/accel rows depend on.
  domain.MachineDefinition toDomainDefinition() {
    final rates = <Axis, double>{};
    final travels = <Axis, double>{};
    final accelerations = <Axis, double>{};
    final entries = <domain.DefinitionEntry>[];

    for (final spec in _axisDefinitionSettings) {
      final setting = getSetting(spec.setting);
      if (setting == null) continue;

      final numeric = setting.numericValue;
      if (numeric != null) {
        switch (spec.kind) {
          case _AxisDefinitionKind.maxRate:
            rates[spec.axis] = numeric;
          case _AxisDefinitionKind.maxTravel:
            travels[spec.axis] = numeric;
          case _AxisDefinitionKind.acceleration:
            accelerations[spec.axis] = numeric;
        }
      }

      entries.add(
        domain.DefinitionEntry(
          path: grblSettingToken(spec.setting),
          settingId: spec.setting,
          requiresIdle: grblSettingRequiresIdle(spec.setting),
          label: spec.label,
          value: setting.rawValue,
          unit: spec.unit,
          type: 'decimal',
          group: 'Axis',
          editable: true,
        ),
      );
    }

    return domain.MachineDefinition(
      axisMaxRates: rates,
      axisMaxTravels: travels,
      axisAccelerations: accelerations,
      entries: entries,
    );
  }
}

/// Kind of per-axis definition a grbl setting carries.
enum _AxisDefinitionKind { maxRate, maxTravel, acceleration }

/// A grbl axis setting and its neutral definition meaning.
class _AxisDefinitionSpec {
  final int setting;
  final Axis axis;
  final _AxisDefinitionKind kind;
  final String label;
  final String unit;

  const _AxisDefinitionSpec(
    this.setting,
    this.axis,
    this.kind,
    this.label,
    this.unit,
  );
}

/// grbl per-axis definition settings ($11x rate, $13x travel, $12x
/// accel) mapped to their neutral [Axis] and meaning. The setting-number
/// shape stays grbl-local; the semantic [domain.MachineDefinition] is
/// what surfaces above the seam.
const List<_AxisDefinitionSpec> _axisDefinitionSettings = [
  _AxisDefinitionSpec(
    110,
    Axis.x,
    _AxisDefinitionKind.maxRate,
    'X-axis maximum rate',
    'mm/min',
  ),
  _AxisDefinitionSpec(
    111,
    Axis.y,
    _AxisDefinitionKind.maxRate,
    'Y-axis maximum rate',
    'mm/min',
  ),
  _AxisDefinitionSpec(
    112,
    Axis.z,
    _AxisDefinitionKind.maxRate,
    'Z-axis maximum rate',
    'mm/min',
  ),
  _AxisDefinitionSpec(
    120,
    Axis.x,
    _AxisDefinitionKind.acceleration,
    'X-axis acceleration',
    'mm/sec²',
  ),
  _AxisDefinitionSpec(
    121,
    Axis.y,
    _AxisDefinitionKind.acceleration,
    'Y-axis acceleration',
    'mm/sec²',
  ),
  _AxisDefinitionSpec(
    122,
    Axis.z,
    _AxisDefinitionKind.acceleration,
    'Z-axis acceleration',
    'mm/sec²',
  ),
  _AxisDefinitionSpec(
    130,
    Axis.x,
    _AxisDefinitionKind.maxTravel,
    'X-axis maximum travel',
    'mm',
  ),
  _AxisDefinitionSpec(
    131,
    Axis.y,
    _AxisDefinitionKind.maxTravel,
    'Y-axis maximum travel',
    'mm',
  ),
  _AxisDefinitionSpec(
    132,
    Axis.z,
    _AxisDefinitionKind.maxTravel,
    'Z-axis maximum travel',
    'mm',
  ),
];
