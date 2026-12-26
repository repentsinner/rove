import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:rove_application/rove_application.dart';

import 'dro_view_state.dart';

/// View-model cubit for the DRO display.
///
/// Subscribes to [MachineCoordinatesCubit], [MachinePerformanceCubit],
/// [SystemLifecycleCubit], [FixtureTableCubit], and [ReportFreshness]. Emits a single
/// [DROViewState] so the widget needs only one [BlocBuilder].
///
/// Fixes the reactivity bug where fixture-label changes did not
/// rebuild the WCS label — the old widget read FixtureTableCubit
/// imperatively via `context.read` instead of reactively.
class DROViewCubit extends Cubit<DROViewState> {
  final MachineCoordinatesCubit _coordinatesCubit;
  final MachinePerformanceCubit _performanceCubit;
  final SystemLifecycleCubit _lifecycleCubit;
  final FixtureTableCubit _fixtureTableCubit;
  final ReportFreshness _freshness;

  StreamSubscription<MachineCoordinatesState>? _coordsSub;
  StreamSubscription<MachinePerformanceState>? _perfSub;
  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<FixtureTableState>? _fixtureSub;
  StreamSubscription<bool>? _freshnessSub;

  DROViewCubit({
    required MachineCoordinatesCubit coordinatesCubit,
    required MachinePerformanceCubit performanceCubit,
    required SystemLifecycleCubit lifecycleCubit,
    required FixtureTableCubit fixtureTableCubit,
    required ReportFreshness freshness,
  }) : _coordinatesCubit = coordinatesCubit,
       _performanceCubit = performanceCubit,
       _lifecycleCubit = lifecycleCubit,
       _fixtureTableCubit = fixtureTableCubit,
       _freshness = freshness,
       super(const DROViewState()) {
    // Seed from current state of each source cubit.
    _recompute();

    _coordsSub = _coordinatesCubit.stream.listen((_) => _recompute());
    _perfSub = _performanceCubit.stream.listen((_) => _recompute());
    _lifecycleSub = _lifecycleCubit.stream.listen((_) => _recompute());
    _fixtureSub = _fixtureTableCubit.stream.listen((_) => _recompute());
    _freshnessSub = _freshness.reportsOverdueChanges.listen(
      (_) => _recompute(),
    );
  }

  void _recompute() {
    final lifecycle = _lifecycleCubit.state;
    final coords = _coordinatesCubit.state;
    final perf = _performanceCubit.state;
    final fixtures = _fixtureTableCubit.state;

    final isOperational = lifecycle.lifecycle.isOperational;

    // Resolve coordinates
    final hasCoords = coords is MachineCoordinatesUpdated;
    final wcs = hasCoords ? coords.workCoordinateSystem : null;

    // Resolve WCS label reactively from fixture table.
    String wcsLabel = '';
    if (wcs != null) {
      final slot = fixtures.slots[wcs.systemNumber];
      wcsLabel = slot?.label ?? wcs.gCodeName;
    }

    // Resolve performance data
    final hasPerf = perf is MachinePerformanceUpdated;
    final feedRate = hasPerf ? perf.feedSpindleStatus?.feedRate ?? 0.0 : 0.0;
    // The speed the controller reports the spindle turning at, not the
    // speed the program asked for (§spec:digital-readout).
    final feedSpindle = hasPerf ? perf.feedSpindleStatus : null;
    final spindleRpm =
        feedSpindle?.actualSpindleRpm ??
        feedSpindle?.programmedSpindleRpm ??
        0.0;
    final feedOverride = hasPerf ? perf.overrides?.feedOverride : null;
    final spindleOverride = hasPerf ? perf.overrides?.spindleOverride : null;

    emit(
      DROViewState(
        isOperational: isOperational,
        workPosition: hasCoords ? coords.workPosition : null,
        machinePosition: hasCoords ? coords.machinePosition : null,
        workCoordinateSystem: wcs,
        wcsLabel: wcsLabel,
        feedRate: feedRate,
        spindleRpm: spindleRpm,
        feedOverride: feedOverride,
        spindleOverride: spindleOverride,
        hasPerformanceData: hasPerf,
        reportsOverdue: _freshness.reportsOverdue,
      ),
    );
  }

  @override
  Future<void> close() {
    _coordsSub?.cancel();
    _perfSub?.cancel();
    _lifecycleSub?.cancel();
    _fixtureSub?.cancel();
    _freshnessSub?.cancel();
    return super.close();
  }
}
