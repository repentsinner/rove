import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show FakeReportFreshness;
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

class _Lifecycle extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class _Coordinates extends MockCubit<MachineCoordinatesState>
    implements MachineCoordinatesCubit {}

class _Performance extends MockCubit<MachinePerformanceState>
    implements MachinePerformanceCubit {}

class _Safety extends MockCubit<MachineSafetyState>
    implements MachineSafetyCubit {}

class _Settings extends MockCubit<SettingsManagementState>
    implements SettingsManagementCubit {}

class _Configuration extends MockCubit<MachineConfigurationState>
    implements MachineConfigurationCubit {}

class _SystemInfo extends MockCubit<MachineSystemInfoState>
    implements MachineSystemInfoCubit {}

class _PinsSignals extends MockCubit<PinsSignalsState>
    implements PinsSignalsCubit {}

/// One row as `level:title`, then `/` for a section or `=value` for a leaf.
String _row(HierarchicalItem i) => switch (i) {
  HierarchicalItem(isSection: true) => '${i.level}:${i.title}/',
  HierarchicalItem(:final value?) => '${i.level}:${i.title}=$value',
  _ => '${i.level}:${i.title}',
};

/// The Status tree the panel's view model builds for one operational
/// snapshot, with [pins] as the Pins & Signals input, while the Status view
/// is [visible].
List<String> _tree({
  PinsSignalsState pins = const PinsSignalsInitial(),
  bool visible = true,
}) {
  /// [cubit] holding [state], with no further emits.
  C holding<C extends MockCubit<T>, T>(C cubit, T state) {
    whenListen(cubit, Stream<T>.empty(), initialState: state);
    return cubit;
  }

  final cubit = MachineStatePanelCubit(
    lifecycleCubit: holding<_Lifecycle, SystemLifecycleState>(
      _Lifecycle(),
      SystemLifecycleState(
        SystemLifecycle.operational(),
        lastKnownSafetyState: const SafetyOk(),
        lastKnownActivityState: const ActivityIdle(),
      ),
    ),
    coordinatesCubit: holding<_Coordinates, MachineCoordinatesState>(
      _Coordinates(),
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(1, 2, 3),
        machinePosition: Point.xyz(11, 12, 13),
        workCoordinateSystem: WorkCoordinateSystem.g54,
      ),
    ),
    performanceCubit: holding<_Performance, MachinePerformanceState>(
      _Performance(),
      const MachinePerformanceInitial(),
    ),
    safetyCubit: holding<_Safety, MachineSafetyState>(
      _Safety(),
      const MachineSafetyInitial(),
    ),
    settingsCubit: holding<_Settings, SettingsManagementState>(
      _Settings(),
      const SettingsManagementInitial(),
    ),
    configurationCubit: holding<_Configuration, MachineConfigurationState>(
      _Configuration(),
      const MachineConfigurationInitial(),
    ),
    systemInfoCubit: holding<_SystemInfo, MachineSystemInfoState>(
      _SystemInfo(),
      const MachineSystemInfoInitial(),
    ),
    pinsSignalsCubit: holding<_PinsSignals, PinsSignalsState>(
      _PinsSignals(),
      pins,
    ),
    freshness: FakeReportFreshness(),
  )..setStatusVisible(visible);
  final rows = cubit.state.statusItems.map(_row).toList();
  cubit.close();
  return rows;
}

const _curated = [
  '0:Realtime Status/',
  '1:Core Machine Status/',
  '2:Status=SafetyOk / ActivityIdle',
  '1:Position Information/',
  '2:Work X=1.000',
  '2:Work Y=2.000',
  '2:Work Z=3.000',
  '2:Machine X=11.000',
  '2:Machine Y=12.000',
  '2:Machine Z=13.000',
  '1:Performance & Execution/',
  '2:Status=Connect to machine for performance information',
  '1:Safety Systems/',
  '2:Status=Connect to machine for safety information',
  '0:System Info/',
  '1:Status=Connect to machine for system information',
];

/// The Status tree: the curated sections, then the Pins & Signals section
/// below them.
void main() {
  test('the curated sections, then the Pins & Signals tree', () {
    expect(
      _tree(
        pins: const PinsSignalsLoaded([
          IntrospectionNode(
            name: 'axis.x.pos-cmd',
            kind: IntrospectionKind.pin,
            type: IntrospectionType.float,
            direction: IntrospectionDirection.out,
            value: '1.000',
          ),
        ]),
      ),
      [..._curated, '0:Pins & Signals/', '1:axis/', '2:x/', '3:pos-cmd=1.000'],
    );
  });

  test('a placeholder keeps the Pins & Signals section with its hint', () {
    expect(_tree(pins: const PinsSignalsLoaded([])), [
      ..._curated,
      '0:Pins & Signals/',
      '1:No pins reported',
    ]);
  });

  test('a hidden view with no enumeration has the curated sections '
      'only', () {
    expect(_tree(visible: false), _curated);
  });
}
