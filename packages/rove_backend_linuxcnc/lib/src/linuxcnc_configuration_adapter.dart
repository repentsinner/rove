import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Axis;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

/// Adapts a LinuxCNC status snapshot and machine definition to the
/// backend-neutral domain types (§spec:backend-seam, §spec:first-vertical-slice, §spec:linuxcnc-jog-control, §spec:machine-definition-status-split).
///
/// Two outputs, two concerns:
///
/// - [toDomain] builds the [MachineConfiguration] the work envelope
///   reads: each axis's soft limits, the per-axis
///   `min_position_limit`/`max_position_limit` the status channel
///   reports, scaled to millimetres (§spec:work-envelope-protection).
/// - [toDomainDefinition] builds the semantic [MachineDefinition] jog and
///   the Profile panel read: per-axis max rate from the INI velocity
///   payload (machine-units/second, scaled to mm/min), travel from
///   the same position limits, and acceleration *null* — LinuxCNC carries
///   no acceleration on any wire, so it is honestly absent, never faked
///   (§spec:machine-definition-status-split Decision 2). Each [DefinitionEntry] is read-only (LinuxCNC
///   definition is static startup configuration: editing means changing
///   INI/HAL files and restarting) and labelled from a curated catalog
///   ([_definitionCatalog]); an uncatalogued path falls back to its raw
///   path and value.
///
/// This replaces the tactical faked `$110-112` max-rate `ConfigurationEntry`
/// synthesis (#617): rate now lives only in the neutral definition. Travel
/// stays in the configuration map as the envelope's source until the
/// envelope itself reads the definition.
abstract final class LinuxCncConfigurationAdapter {
  /// grblHAL setting numbers for per-axis max travel — the envelope's
  /// grbl-shaped source until it reads the neutral definition.
  static const int _xMaxTravelSetting = 130;
  static const int _yMaxTravelSetting = 131;
  static const int _zMaxTravelSetting = 132;

  /// Seconds per minute: the INI velocities are per second, the domain
  /// max rate is per minute.
  static const double _secondsPerMinute = 60.0;

  static const List<Axis> _linearAxes = [Axis.x, Axis.y, Axis.z];

  /// Builds the [MachineConfiguration] the work envelope reads, or null
  /// when the snapshot reports fewer than three axes or no linear units.
  ///
  /// The soft limits are the envelope: LinuxCNC enforces each axis's
  /// `min_position_limit`..`max_position_limit`, which may lie on either
  /// side of zero. Both are machine units, so they scale to millimetres
  /// before the domain sees them. The travel settings carry each span for
  /// the consumers that read travel alone.
  static MachineConfiguration? toDomain(lcnc.LinuxCncStat stat) {
    if (stat.axis.length < _linearAxes.length) return null;
    final mmPerUnit = stat.millimetresPerMachineUnit;
    if (mmPerUnit == null) return null;

    final softLimits = {
      for (final (i, axis) in _linearAxes.indexed)
        axis: (
          stat.axis[i].minPositionLimit * mmPerUnit,
          stat.axis[i].maxPositionLimit * mmPerUnit,
        ),
    };

    ConfigurationEntry travel(int setting, Axis axis) {
      final (min, max) = softLimits[axis]!;
      return ConfigurationEntry(
        index: setting,
        value: (max - min).toStringAsFixed(3),
      );
    }

    return MachineConfiguration(
      settings: {
        _xMaxTravelSetting: travel(_xMaxTravelSetting, Axis.x),
        _yMaxTravelSetting: travel(_yMaxTravelSetting, Axis.y),
        _zMaxTravelSetting: travel(_zMaxTravelSetting, Axis.z),
      },
      softLimits: softLimits,
      isComplete: true,
    );
  }

  /// Build the backend-neutral semantic [MachineDefinition] (§spec:machine-definition-status-split).
  /// Rates and travel are absent when the snapshot does not report its
  /// units, because no scale makes them millimetres.
  static MachineDefinition toDomainDefinition(
    lcnc.LinuxCncStat stat, [
    lcnc.LinuxCncMachineDefinition? definition,
  ]) {
    final rates = <Axis, double>{};
    final travels = <Axis, double>{};
    final entries = <DefinitionEntry>[];
    final mmPerUnit = stat.millimetresPerMachineUnit;
    if (mmPerUnit == null) {
      return MachineDefinition(
        axisMaxRates: rates,
        axisMaxTravels: travels,
        entries: entries,
      );
    }

    final traj = (definition != null && definition.hasTrajMaxVelocity())
        ? definition.trajMaxVelocity
        : null;

    for (var i = 0; i < _linearAxes.length; i++) {
      final axis = _linearAxes[i];

      // Max rate: per-axis velocity, falling back to trajectory cap.
      if (definition != null) {
        final velocity = i < definition.axisMaxVelocity.length
            ? definition.axisMaxVelocity[i]
            : traj;
        if (velocity != null) {
          final mmPerMin = velocity * mmPerUnit * _secondsPerMinute;
          rates[axis] = mmPerMin;
          entries.add(
            _entry(
              path: '${_axisIniSection(axis)}.MAX_VELOCITY',
              value: mmPerMin.toStringAsFixed(3),
            ),
          );
        }
      }

      // Travel: span of the status position limits.
      if (i < stat.axis.length) {
        final span = _travelSpan(stat.axis[i], mmPerUnit);
        travels[axis] = span;
        entries.add(
          _entry(
            path: '${_axisIniSection(axis)}.MAX_LIMIT',
            value: span.toStringAsFixed(3),
          ),
        );
      }
    }

    return MachineDefinition(
      axisMaxRates: rates,
      axisMaxTravels: travels,
      // Acceleration intentionally empty — absent on the LinuxCNC wire.
      entries: entries,
    );
  }

  /// Travel span for an axis in millimetres: `max − min` from the position
  /// limits, which the stat reports in machine units.
  static double _travelSpan(lcnc.LinuxCncAxisStat axis, double mmPerUnit) =>
      (axis.maxPositionLimit - axis.minPositionLimit) * mmPerUnit;

  /// INI section name for [axis] (e.g. `AXIS_X`).
  static String _axisIniSection(Axis axis) => 'AXIS_${axis.name}';

  /// Build a read-only [DefinitionEntry] for [path], labelling it from
  /// the curated catalog or falling back to the raw path.
  static DefinitionEntry _entry({required String path, required String value}) {
    final catalog = _definitionCatalog[path];
    return DefinitionEntry(
      path: path,
      label: catalog?.label ?? path,
      value: value,
      unit: catalog?.unit,
      type: catalog?.type,
      group: catalog?.group ?? 'Definition',
      // editable defaults to false — LinuxCNC definition is read-only.
    );
  }
}

/// A curated catalog row: presentation metadata for a LinuxCNC INI path.
/// LinuxCNC's INI is metadata-poor (path + raw string), so Rove ships
/// the labels, units, and types itself (§spec:machine-definition-status-split).
class _CatalogEntry {
  final String label;
  final String? unit;
  final String? type;
  final String group;

  const _CatalogEntry({
    required this.label,
    required this.group,
    this.unit,
    this.type,
  });
}

/// Curated catalog keyed by INI path. An uncatalogued path falls back to
/// its raw path and value in [LinuxCncConfigurationAdapter._entry].
const Map<String, _CatalogEntry> _definitionCatalog = {
  'AXIS_X.MAX_VELOCITY': _CatalogEntry(
    label: 'X-axis maximum velocity',
    unit: 'mm/min',
    type: 'decimal',
    group: 'Axis',
  ),
  'AXIS_Y.MAX_VELOCITY': _CatalogEntry(
    label: 'Y-axis maximum velocity',
    unit: 'mm/min',
    type: 'decimal',
    group: 'Axis',
  ),
  'AXIS_Z.MAX_VELOCITY': _CatalogEntry(
    label: 'Z-axis maximum velocity',
    unit: 'mm/min',
    type: 'decimal',
    group: 'Axis',
  ),
  'AXIS_X.MAX_LIMIT': _CatalogEntry(
    label: 'X-axis travel',
    unit: 'mm',
    type: 'decimal',
    group: 'Axis',
  ),
  'AXIS_Y.MAX_LIMIT': _CatalogEntry(
    label: 'Y-axis travel',
    unit: 'mm',
    type: 'decimal',
    group: 'Axis',
  ),
  'AXIS_Z.MAX_LIMIT': _CatalogEntry(
    label: 'Z-axis travel',
    unit: 'mm',
    type: 'decimal',
    group: 'Axis',
  ),
};
