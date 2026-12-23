import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Axis;
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/src/machine_state_panel/settings_definition_entries.dart';
import 'package:test/test.dart';

void main() {
  // @spec §spec:machine-definition-status-split — the Configuration
  // panel's definition joins the controller's settings tree to the
  // configuration's axis fields, and carries the configuration's own
  // definition through while the tree has nothing to add.
  group('composeMachineDefinition', () {
    final axisDefinition = MachineDefinition(
      axisMaxRates: {Axis.x: 5000},
      axisMaxTravels: {Axis.x: 300},
      axisAccelerations: {Axis.x: 250},
    );
    final configured = MachineConfigurationUpdated(
      configuration: MachineConfiguration(
        settings: const {
          110: ConfigurationEntry(index: 110, value: '5000.000'),
        },
      ),
      definition: axisDefinition,
    );
    final loadedSettings = SettingsManagementLoaded(
      metadata: const {
        110: SettingMetadata(
          settingId: 110,
          groupId: 1,
          name: 'X-axis maximum rate',
          dataType: SettingDataType.decimal,
        ),
      },
      groups: const {1: SettingGroup(id: 1, parentId: 0, name: 'Axis')},
      metadataLoaded: true,
      groupsLoaded: true,
    );

    test('is null with no settings tree and no configuration', () {
      expect(
        composeMachineDefinition(
          settings: const SettingsManagementInitial(),
          configuration: const MachineConfigurationInitial(),
        ),
        isNull,
      );
    });

    test('carries the configuration definition through while the settings '
        'tree is not loaded', () {
      final definition = composeMachineDefinition(
        settings: const SettingsManagementInitial(),
        configuration: configured,
      );

      expect(identical(definition, axisDefinition), isTrue);
    });

    test('carries the configuration definition through when the controller '
        'describes no settings', () {
      final definition = composeMachineDefinition(
        settings: SettingsManagementLoaded(
          metadata: const {},
          groups: const {},
          metadataLoaded: true,
          groupsLoaded: true,
        ),
        configuration: configured,
      );

      expect(identical(definition, axisDefinition), isTrue);
    });

    test('joins the settings rows to the configuration axis fields', () {
      final definition = composeMachineDefinition(
        settings: loadedSettings,
        configuration: configured,
      );

      expect(definition?.entries.single.settingId, 110);
      expect(definition?.entries.single.value, '5000.000');
      expect(definition?.axisMaxRates, {Axis.x: 5000});
      expect(definition?.axisMaxTravels, {Axis.x: 300});
      expect(definition?.axisAccelerations, {Axis.x: 250});
    });

    test('composes rows with no values before the configuration '
        'arrives', () {
      final definition = composeMachineDefinition(
        settings: loadedSettings,
        configuration: const MachineConfigurationInitial(),
      );

      expect(definition?.entries.single.value, 'N/A');
      expect(definition?.axisMaxRates, isEmpty);
    });
  });

  // @spec §spec:machine-definition-status-split — the controller's settings
  // tree composes as neutral DefinitionEntry rows: every group, each
  // setting joined to its current value, editable, and carrying the
  // setting id the edit affordance writes back to. The backend supplies
  // the setting's own token as the row path; nothing here knows its
  // syntax.
  group('settingsDefinitionEntries', () {
    SettingGroup settingGroup(int id, int parentId, String name) =>
        SettingGroup(id: id, parentId: parentId, name: name);

    SettingMetadata metadata(
      int id,
      int groupId, {
      String? name,
      String? unit,
      String? token,
    }) => SettingMetadata(
      settingId: id,
      groupId: groupId,
      name: name ?? 'Setting $id',
      unit: unit,
      token: token,
      dataType: SettingDataType.decimal,
      minValue: 1,
      maxValue: 9000,
    );

    SettingsManagementLoaded loadedWith(
      Map<int, SettingGroup> groups, [
      List<SettingMetadata> settings = const [],
    ]) => SettingsManagementLoaded(
      metadata: {for (final m in settings) m.settingId: m},
      groups: groups,
      metadataLoaded: true,
      groupsLoaded: true,
    );

    test('maps every group into grouped, editable rows', () {
      // Two groups (a parent/child pair). Flat iteration covers both —
      // the group links are not a strict tree, so coverage cannot depend
      // on recursive descent.
      final settings = loadedWith(
        {1: settingGroup(1, 0, 'Axis'), 2: settingGroup(2, 1, 'Stepper')},
        [
          metadata(110, 1, unit: 'mm/min', token: 'T110'),
          metadata(100, 2, unit: 'step/mm', token: 'T100'),
        ],
      );

      final entries = settingsDefinitionEntries(
        settings: settings,
        values: const {110: '5000.000', 100: '80.000'},
      );

      expect(entries.map((e) => e.settingId), [110, 100]);

      final axis = entries.firstWhere((e) => e.settingId == 110);
      expect(axis.path, 'T110');
      expect(axis.label, 'Setting 110');
      expect(axis.value, '5000.000');
      expect(axis.unit, 'mm/min');
      expect(axis.type, 'decimal');
      expect(axis.min, 1);
      expect(axis.max, 9000);
      expect(axis.group, 'Axis');
      expect(axis.editable, isTrue);

      // Reached through the child group, grouped under its own name.
      expect(entries.firstWhere((e) => e.settingId == 100).group, 'Stepper');
    });

    test('orders the settings of a group by id', () {
      final settings = loadedWith(
        {1: settingGroup(1, 0, 'Axis')},
        [metadata(112, 1), metadata(110, 1), metadata(111, 1)],
      );

      final entries = settingsDefinitionEntries(
        settings: settings,
        values: const {},
      );

      expect(entries.map((e) => e.settingId), [110, 111, 112]);
    });

    test('a setting with no reported value reads N/A', () {
      final entries = settingsDefinitionEntries(
        settings: loadedWith(
          {1: settingGroup(1, 0, 'Axis')},
          [metadata(110, 1)],
        ),
        values: const {},
      );

      expect(entries.single.value, 'N/A');
    });

    test('falls back to the setting id when the backend names neither the '
        'setting nor its token', () {
      final entries = settingsDefinitionEntries(
        settings: loadedWith(
          {1: settingGroup(1, 0, 'Axis')},
          [metadata(110, 1, name: '')],
        ),
        values: const {110: '1'},
      );

      expect(entries.single.label, 'Setting 110');
      expect(entries.single.path, '110');
    });

    test('terminates when a group is its own parent (root id 0)', () {
      // grblHAL's root group reports id 0 and parentId 0 — a self-cycle
      // that overflowed a recursive walk. Flat iteration must terminate.
      final settings = loadedWith(
        {0: settingGroup(0, 0, 'General'), 1: settingGroup(1, 0, 'Axis')},
        [metadata(0, 0), metadata(110, 1)],
      );

      final entries = settingsDefinitionEntries(
        settings: settings,
        values: const {0: '1', 110: '5000.000'},
      );

      expect(entries.map((e) => e.settingId), [0, 110]);
    });

    test('produces no rows when no groups are present', () {
      final entries = settingsDefinitionEntries(
        settings: loadedWith(const {}),
        values: const {},
      );
      expect(entries, isEmpty);
    });
  });
}
