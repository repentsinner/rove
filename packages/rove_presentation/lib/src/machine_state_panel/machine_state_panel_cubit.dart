import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:collection/collection.dart' show ListEquality;
import 'package:equatable/equatable.dart';
import 'package:rove_application/rove_application.dart';

import 'hierarchical_item.dart';
import 'machine_state_hierarchy_builder.dart';
import 'settings_definition_entries.dart';

/// The view model of the Status and Configuration panels: combines their
/// owner states into one [MachineStatePanelState], with the Status tree
/// built from them and the Configuration panel's machine definition
/// composed from them (§spec:layered-design, Placement).
///
/// The Status tree is built only while the Status view is visible
/// ([setStatusVisible]); while hidden, the state carries the last tree,
/// which nothing renders, so status-rate telemetry costs no tree build off
/// the tab.
class MachineStatePanelCubit extends Cubit<MachineStatePanelState> {
  final SystemLifecycleCubit _lifecycleCubit;
  final MachineCoordinatesCubit _coordinatesCubit;
  final MachinePerformanceCubit _performanceCubit;
  final MachineSafetyCubit _safetyCubit;
  final SettingsManagementCubit _settingsCubit;
  final MachineConfigurationCubit _configurationCubit;
  final MachineSystemInfoCubit _systemInfoCubit;
  final PinsSignalsCubit _pinsSignalsCubit;
  final ReportFreshness _freshness;

  static const _rows = ListEquality<HierarchicalItem>();

  /// Whether the Status view is on screen; see [setStatusVisible].
  bool _statusVisible = false;

  late final StreamSubscription<SystemLifecycleState> _lifecycleSub;
  late final StreamSubscription<MachineCoordinatesState> _coordinatesSub;
  late final StreamSubscription<MachinePerformanceState> _performanceSub;
  late final StreamSubscription<MachineSafetyState> _safetySub;
  late final StreamSubscription<SettingsManagementState> _settingsSub;
  late final StreamSubscription<MachineConfigurationState> _configurationSub;
  late final StreamSubscription<MachineSystemInfoState> _systemInfoSub;
  late final StreamSubscription<PinsSignalsState> _pinsSignalsSub;
  late final StreamSubscription<bool> _freshnessSub;

  MachineStatePanelCubit({
    required SystemLifecycleCubit lifecycleCubit,
    required MachineCoordinatesCubit coordinatesCubit,
    required MachinePerformanceCubit performanceCubit,
    required MachineSafetyCubit safetyCubit,
    required SettingsManagementCubit settingsCubit,
    required MachineConfigurationCubit configurationCubit,
    required MachineSystemInfoCubit systemInfoCubit,
    required PinsSignalsCubit pinsSignalsCubit,
    required ReportFreshness freshness,
  }) : _lifecycleCubit = lifecycleCubit,
       _coordinatesCubit = coordinatesCubit,
       _performanceCubit = performanceCubit,
       _safetyCubit = safetyCubit,
       _settingsCubit = settingsCubit,
       _configurationCubit = configurationCubit,
       _systemInfoCubit = systemInfoCubit,
       _pinsSignalsCubit = pinsSignalsCubit,
       _freshness = freshness,
       super(
         MachineStatePanelState(
           lifecycle: lifecycleCubit.state,
           coordinates: coordinatesCubit.state,
           performance: performanceCubit.state,
           safety: safetyCubit.state,
           settings: settingsCubit.state,
           configuration: configurationCubit.state,
           systemInfo: systemInfoCubit.state,
           definition: composeMachineDefinition(
             settings: settingsCubit.state,
             configuration: configurationCubit.state,
           ),
         ),
       ) {
    _lifecycleSub = _lifecycleCubit.stream.listen((_) => _rebuild());
    _coordinatesSub = _coordinatesCubit.stream.listen((_) => _rebuild());
    _performanceSub = _performanceCubit.stream.listen((_) => _rebuild());
    _safetySub = _safetyCubit.stream.listen((_) => _rebuild());
    _settingsSub = _settingsCubit.stream.listen((_) => _rebuild());
    _configurationSub = _configurationCubit.stream.listen((_) => _rebuild());
    _systemInfoSub = _systemInfoCubit.stream.listen((_) => _rebuild());
    _pinsSignalsSub = _pinsSignalsCubit.stream.listen((_) => _rebuild());
    _freshnessSub = _freshness.reportsOverdueChanges.listen((_) => _rebuild());
    _rebuild(rebuildStatusTree: true);
  }

  /// Drive from the Status view's visibility: true while it is on screen.
  /// Starts and stops the Pins & Signals poll with it
  /// (§spec:live-introspection), and builds the Status tree for the
  /// visibility it now has, so a view that returns reads a current tree.
  void setStatusVisible(bool visible) {
    if (isClosed) return;
    _statusVisible = visible;
    _pinsSignalsCubit.setVisible(visible);
    _rebuild(rebuildStatusTree: true);
  }

  /// The Pins & Signals rows for [pinsSignals], with the hint it calls for.
  /// An enumeration not yet read on a hidden view shows no Pins & Signals
  /// section; on a visible one it asks for a connection, so the section
  /// stays a visible affordance.
  static List<HierarchicalItem> _pinsSignalsRows(
    PinsSignalsState pinsSignals, {
    required bool statusVisible,
  }) => switch (pinsSignals) {
    PinsSignalsLoaded(:final nodes) when nodes.isNotEmpty =>
      MachineStateHierarchyBuilder.introspectionItems(nodes),
    PinsSignalsLoaded() => MachineStateHierarchyBuilder.introspectionItems(
      const [],
      placeholder: 'No pins reported',
    ),
    // Why is an event; History lists it (§spec:derived-state).
    PinsSignalsError() => MachineStateHierarchyBuilder.introspectionItems(
      const [],
      placeholder: 'Introspection unavailable — History has the reason',
    ),
    PinsSignalsInitial() => MachineStateHierarchyBuilder.introspectionItems(
      const [],
      placeholder: statusVisible
          ? 'Connect to a controller to inspect pins'
          : null,
    ),
  };

  /// The input the Pins & Signals rows were last built from, and the rows.
  /// The rows are rebuilt only when that input changes: on LinuxCNC they
  /// run to thousands, while the owner states change at the status-report
  /// rate (§spec:memoized-derivations).
  PinsSignalsState? _pinsSignalsSource;
  bool _pinsSignalsSourceVisible = false;
  List<HierarchicalItem> _pinsSignalsItems = const [];

  /// The curated rows the current tree holds.
  List<HierarchicalItem> _curatedItems = const [];

  /// The Status tree for the owner states: the curated sections, then Pins &
  /// Signals. Returns [previous] when no row changed, because the sticky
  /// scroll view compares its items by identity and rebuilds its offset
  /// table on a new list.
  List<HierarchicalItem> _statusTree(List<HierarchicalItem> previous) {
    var changed = false;
    final pinsSignals = _pinsSignalsCubit.state;
    if (!identical(pinsSignals, _pinsSignalsSource) ||
        _statusVisible != _pinsSignalsSourceVisible) {
      _pinsSignalsSource = pinsSignals;
      _pinsSignalsSourceVisible = _statusVisible;
      final rows = _pinsSignalsRows(pinsSignals, statusVisible: _statusVisible);
      if (!_rows.equals(rows, _pinsSignalsItems)) {
        _pinsSignalsItems = rows;
        changed = true;
      }
    }
    final curated = MachineStateHierarchyBuilder.buildHierarchy(
      coordinatesState: _coordinatesCubit.state,
      lifecycleState: _lifecycleCubit.state,
      performanceState: _performanceCubit.state,
      safetyState: _safetyCubit.state,
      systemInfoState: _systemInfoCubit.state,
      reportsOverdue: _freshness.reportsOverdue,
    );
    if (!_rows.equals(curated, _curatedItems)) {
      _curatedItems = curated;
      changed = true;
    }
    return changed ? [..._curatedItems, ..._pinsSignalsItems] : previous;
  }

  void _rebuild({bool rebuildStatusTree = false}) {
    if (isClosed) return;
    final settings = _settingsCubit.state;
    final configuration = _configurationCubit.state;
    // Coordinates and performance emit at the status-report rate; the
    // definition depends only on settings and configuration, so it is
    // recomposed only when one of those changes (§spec:frame-budget).
    final definition =
        identical(settings, state.settings) &&
            identical(configuration, state.configuration)
        ? state.definition
        : composeMachineDefinition(
            settings: settings,
            configuration: configuration,
          );
    final lifecycle = _lifecycleCubit.state;
    final coordinates = _coordinatesCubit.state;
    final performance = _performanceCubit.state;
    final safety = _safetyCubit.state;
    final systemInfo = _systemInfoCubit.state;
    final statusItems = _statusVisible || rebuildStatusTree
        ? _statusTree(state.statusItems)
        : state.statusItems;
    emit(
      MachineStatePanelState(
        lifecycle: lifecycle,
        coordinates: coordinates,
        performance: performance,
        safety: safety,
        settings: settings,
        configuration: configuration,
        systemInfo: systemInfo,
        definition: definition,
        statusItems: statusItems,
      ),
    );
  }

  @override
  Future<void> close() {
    _lifecycleSub.cancel();
    _coordinatesSub.cancel();
    _performanceSub.cancel();
    _safetySub.cancel();
    _settingsSub.cancel();
    _configurationSub.cancel();
    _systemInfoSub.cancel();
    _pinsSignalsSub.cancel();
    _freshnessSub.cancel();
    // A closed view model leaves no poll running behind it.
    _pinsSignalsCubit.setVisible(false);
    return super.close();
  }
}

/// Immutable aggregate of the machine-state panels' source states, with
/// what the panels show derived from them.
class MachineStatePanelState extends Equatable {
  final SystemLifecycleState lifecycle;
  final MachineCoordinatesState coordinates;
  final MachinePerformanceState performance;
  final MachineSafetyState safety;
  final SettingsManagementState settings;
  final MachineConfigurationState configuration;
  final MachineSystemInfoState systemInfo;

  /// The Configuration panel's neutral [MachineDefinition], composed from
  /// the grbl `$ES` settings tree joined to the config cubit's axis
  /// fields (or carried through from the backend for LinuxCNC). Null
  /// until a machine is connected and its definition is known.
  final MachineDefinition? definition;

  /// The Status panel's flat hierarchical rows: the curated sections, then
  /// Pins & Signals (§spec:live-introspection). Built while the Status view
  /// is visible; empty until first built.
  final List<HierarchicalItem> statusItems;

  const MachineStatePanelState({
    required this.lifecycle,
    required this.coordinates,
    required this.performance,
    required this.safety,
    required this.settings,
    required this.configuration,
    required this.systemInfo,
    this.definition,
    this.statusItems = const [],
  });

  @override
  List<Object?> get props => [
    lifecycle,
    coordinates,
    performance,
    safety,
    settings,
    configuration,
    systemInfo,
    definition,
    statusItems,
  ];
}
