import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:rove_application/rove_application.dart';

import 'dro_view_state.dart';

/// View-model cubit for the DRO display.
///
/// Subscribes to [MachineCoordinatesCubit], [MachinePerformanceCubit],
/// [SystemLifecycleCubit], and [FixtureTableCubit]. Emits a single
/// [DROViewState] so the widget needs only one [BlocBuilder].
///
/// Fixes the reactivity bug where fixture-label changes did not
/// rebuild the WCS label — the old widget read FixtureTableCubit
/// imperatively via `context.read` instead of reactively.
// ignore: prefer_file_naming_conventions
class DROViewCubit extends Cubit<DROViewState> {
  final MachineCoordinatesCubit _coordinatesCubit;
  final MachinePerformanceCubit _performanceCubit;
  final SystemLifecycleCubit _lifecycleCubit;
  final FixtureTableCubit _fixtureTableCubit;

  StreamSubscription<MachineCoordinatesState>? _coordsSub;
  StreamSubscription<MachinePerformanceState>? _perfSub;
  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<FixtureTableState>? _fixtureSub;

  DROViewCubit({
    required MachineCoordinatesCubit coordinatesCubit,
    required MachinePerformanceCubit performanceCubit,
    required SystemLifecycleCubit lifecycleCubit,
    required FixtureTableCubit fixtureTableCubit,
  }) : _coordinatesCubit = coordinatesCubit,
       _performanceCubit = performanceCubit,
       _lifecycleCubit = lifecycleCubit,
       _fixtureTableCubit = fixtureTableCubit,
       super(const DROViewState()) {
    // Seed from current state of each source cubit.
    _recompute();

    _coordsSub = _coordinatesCubit.stream.listen((_) => _recompute());
    _perfSub = _performanceCubit.stream.listen((_) => _recompute());
    _lifecycleSub = _lifecycleCubit.stream.listen((_) => _recompute());
    _fixtureSub = _fixtureTableCubit.stream.listen((_) => _recompute());
  }

  void _recompute() {
    final lifecycle = _lifecycleCubit.state;
    final coords = switch (_coordinatesCubit.state) {
      final MachineCoordinatesUpdated updated => updated,
      MachineCoordinatesInitial() => null,
    };
    final perf = switch (_performanceCubit.state) {
      final MachinePerformanceUpdated updated => updated,
      MachinePerformanceInitial() => null,
    };
    final fixtures = _fixtureTableCubit.state;

    final isOperational = lifecycle.lifecycle.isOperational;

    final wcs = coords?.workCoordinateSystem;

    // Resolve WCS label reactively from fixture table.
    String wcsLabel = '';
    if (wcs != null) {
      final slot = fixtures.slots[wcs.systemNumber];
      wcsLabel = slot?.label ?? wcs.gCodeName;
    }

    // Resolve performance data
    final feedSpindle = perf?.feedSpindleStatus;
    final feedRate = feedSpindle?.feedRate ?? 0.0;
    // The speed the controller reports the spindle turning at, not the
    // speed the program asked for (§spec:digital-readout).
    final spindleRpm =
        feedSpindle?.actualSpindleRpm ??
        feedSpindle?.programmedSpindleRpm ??
        0.0;
    final feedOverride = perf?.overrides?.feedOverride;
    final spindleOverride = perf?.overrides?.spindleOverride;

    emit(
      DROViewState(
        isOperational: isOperational,
        workPosition: coords?.workPosition,
        machinePosition: coords?.machinePosition,
        workCoordinateSystem: wcs,
        wcsLabel: wcsLabel,
        feedRate: feedRate,
        spindleRpm: spindleRpm,
        feedOverride: feedOverride,
        spindleOverride: spindleOverride,
        hasPerformanceData: perf != null,
      ),
    );
  }

  @override
  Future<void> close() {
    _coordsSub?.cancel();
    _perfSub?.cancel();
    _lifecycleSub?.cancel();
    _fixtureSub?.cancel();
    return super.close();
  }
}
