import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_application/rove_application.dart';

/// Value shown for a setting the controller describes but has not reported.
const String _unreportedValue = 'N/A';

/// Composes the controller's settings tree as neutral [DefinitionEntry]
/// rows for the Configuration panel (§spec:machine-definition-status-split).
///
/// Joins each setting's metadata in [settings] to its current value in
/// [values] (keyed by setting id) and emits one editable row under its
/// group's name. A row carries the setting id the edit affordance writes
/// back to, and the backend's own token for the setting as its path.
///
/// Iteration is flat over all groups (not a recursive descent) because
/// the group links are not a strict tree — grblHAL's root group is its
/// own parent.
List<DefinitionEntry> settingsDefinitionEntries({
  required SettingsManagementLoaded settings,
  required Map<int, String> values,
}) => [
  for (final group in settings.allGroups())
    for (final metadata in settings.metadataForGroup(group.id))
      DefinitionEntry(
        path: metadata.token ?? '${metadata.settingId}',
        settingId: metadata.settingId,
        label: _labelFor(metadata),
        value: values[metadata.settingId] ?? _unreportedValue,
        unit: metadata.unit,
        type: metadata.dataType.name,
        min: metadata.minValue,
        max: metadata.maxValue,
        group: group.name,
        editable: true,
        requiresIdle: metadata.requiresIdle,
      ),
];

String _labelFor(SettingMetadata metadata) {
  final name = metadata.name;
  return name != null && name.isNotEmpty
      ? name
      : 'Setting ${metadata.settingId}';
}

/// Composes the Configuration panel's [MachineDefinition] from the
/// controller's settings tree in [settings], as full editable rows, joined
/// to the axis fields of [configuration]'s definition.
///
/// Returns [configuration]'s own definition unchanged while the tree adds
/// no rows: LinuxCNC reports no settings metadata, and grblHAL reports it
/// only once settings finish loading. The panel then shows the
/// bridge-built or axis-only definition while the tree streams in.
MachineDefinition? composeMachineDefinition({
  required SettingsManagementState settings,
  required MachineConfigurationState configuration,
}) {
  final configDefinition = switch (configuration) {
    MachineConfigurationUpdated(:final definition) => definition,
    MachineConfigurationInitial() => null,
  };
  if (settings is! SettingsManagementLoaded ||
      !settings.isFullyLoaded ||
      settings.metadataCount == 0) {
    return configDefinition;
  }

  final values = switch (configuration) {
    MachineConfigurationUpdated(:final configuration) => {
      for (final entry in configuration.settings.entries)
        entry.key: entry.value.value,
    },
    MachineConfigurationInitial() => const <int, String>{},
  };
  final entries = settingsDefinitionEntries(settings: settings, values: values);
  if (entries.isEmpty) return configDefinition;

  return MachineDefinition(
    axisMaxRates: configDefinition?.axisMaxRates ?? const {},
    axisMaxTravels: configDefinition?.axisMaxTravels ?? const {},
    axisAccelerations: configDefinition?.axisAccelerations ?? const {},
    entries: entries,
  );
}
