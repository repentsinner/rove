import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show CalculatedPerformanceMetrics;

import 'status_bar_view_state.dart';

/// View-model cubit for the StatusBar.
///
/// Subscribes to [SystemLifecycleCubit], [PerformanceMonitoringBloc],
/// [MachinePerformanceCubit], and [MachineSystemInfoCubit]. Emits a
/// single [StatusBarViewState] so each section uses one builder or
/// selector.
class StatusBarViewCubit extends Cubit<StatusBarViewState> {
  final SystemLifecycleCubit _lifecycleCubit;
  final PerformanceMonitoringBloc _perfMonBloc;
  final MachinePerformanceCubit _perfCubit;
  final MachineSystemInfoCubit _sysInfoCubit;

  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<PerformanceMonitoringState>? _perfMonSub;
  StreamSubscription<MachinePerformanceState>? _perfSub;
  StreamSubscription<MachineSystemInfoState>? _sysInfoSub;

  StatusBarViewCubit({
    required SystemLifecycleCubit systemLifecycleCubit,
    required PerformanceMonitoringBloc performanceMonitoringBloc,
    required MachinePerformanceCubit machinePerformanceCubit,
    required MachineSystemInfoCubit machineSystemInfoCubit,
  }) : _lifecycleCubit = systemLifecycleCubit,
       _perfMonBloc = performanceMonitoringBloc,
       _perfCubit = machinePerformanceCubit,
       _sysInfoCubit = machineSystemInfoCubit,
       super(const StatusBarViewState()) {
    _recompute();

    _lifecycleSub = _lifecycleCubit.stream.listen((_) => _recompute());
    _perfMonSub = _perfMonBloc.stream.listen((_) => _recompute());
    _perfSub = _perfCubit.stream.listen((_) => _recompute());
    _sysInfoSub = _sysInfoCubit.stream.listen((_) => _recompute());
  }

  void _recompute() {
    final lifecycleState = _lifecycleCubit.state;
    final lifecycle = lifecycleState.lifecycle;
    final perfMonState = _perfMonBloc.state;
    final perfState = _perfCubit.state;
    final sysInfoState = _sysInfoCubit.state;

    // Performance monitoring metrics.
    final metrics = perfMonState is PerformanceMonitoringLoaded
        ? perfMonState.metrics
        : CalculatedPerformanceMetrics.empty();

    // Buffer stats from machine performance.
    final bufferStatus = switch (perfState) {
      final MachinePerformanceUpdated updated => updated.bufferStatus,
      MachinePerformanceInitial() => null,
    };

    // Plugin names from system info.
    final pluginNames = switch (sysInfoState) {
      MachineSystemInfoUpdated(:final plugins) => plugins.keys.toList(),
      MachineSystemInfoInitial() => <String>[],
    };

    emit(
      StatusBarViewState(
        phase: lifecycle.phase,
        connectionErrorReason: lifecycleState.connectionErrorReason,
        deviceInfo: lifecycleState.deviceInfo,
        isOperational: lifecycle.isOperational,
        safetyState: lifecycle.safetyState,
        activityState: lifecycle.activityState,
        isHomed: lifecycleState.isHomed,
        pluginNames: pluginNames,
        plannerBlocksAvailable: bufferStatus?.plannerBlocksAvailable,
        rxBytesAvailable: bufferStatus?.rxBytesAvailable,
        performanceLevel: metrics.overallPerformanceLevel,
        performanceDisplayText: metrics.formatIndicatorText(),
        performanceDetails: metrics.formatDetails(),
      ),
    );
  }

  @override
  Future<void> close() {
    _lifecycleSub?.cancel();
    _perfMonSub?.cancel();
    _perfSub?.cancel();
    _sysInfoSub?.cancel();
    return super.close();
  }
}
