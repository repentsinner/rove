import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart'
    show CalculatedPerformanceMetrics, PerformanceLevel, VisualizerSource;
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

// ── Mocks ────────────────────────────────────────────────────────────

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {
  final _controller = StreamController<SystemLifecycleState>.broadcast();

  @override
  Stream<SystemLifecycleState> get stream => _controller.stream;

  void emitState(SystemLifecycleState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockPerformanceMonitoringBloc extends Mock
    implements PerformanceMonitoringBloc {
  final _controller = StreamController<PerformanceMonitoringState>.broadcast();

  @override
  Stream<PerformanceMonitoringState> get stream => _controller.stream;

  void emitState(PerformanceMonitoringState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockMachinePerformanceCubit extends Mock
    implements MachinePerformanceCubit {
  final _controller = StreamController<MachinePerformanceState>.broadcast();

  @override
  Stream<MachinePerformanceState> get stream => _controller.stream;

  void emitState(MachinePerformanceState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockMachineSystemInfoCubit extends Mock
    implements MachineSystemInfoCubit {
  final _controller = StreamController<MachineSystemInfoState>.broadcast();

  @override
  Stream<MachineSystemInfoState> get stream => _controller.stream;

  void emitState(MachineSystemInfoState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

// ── Tests ────────────────────────────────────────────────────────────

void main() {
  late MockSystemLifecycleCubit lifecycle;
  late MockPerformanceMonitoringBloc perfMon;
  late MockMachinePerformanceCubit perf;
  late MockMachineSystemInfoCubit sysInfo;

  setUp(() {
    lifecycle = MockSystemLifecycleCubit();
    perfMon = MockPerformanceMonitoringBloc();
    perf = MockMachinePerformanceCubit();
    sysInfo = MockMachineSystemInfoCubit();

    when(
      () => lifecycle.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
    when(() => perfMon.state).thenReturn(const PerformanceMonitoringInitial());
    when(() => perf.state).thenReturn(const MachinePerformanceInitial());
    when(() => sysInfo.state).thenReturn(const MachineSystemInfoInitial());
  });

  tearDown(() async {
    await lifecycle.dispose();
    await perfMon.dispose();
    await perf.dispose();
    await sysInfo.dispose();
  });

  StatusBarViewCubit createCubit() => StatusBarViewCubit(
    systemLifecycleCubit: lifecycle,
    performanceMonitoringBloc: perfMon,
    machinePerformanceCubit: perf,
    machineSystemInfoCubit: sysInfo,
  );

  group('StatusBarViewCubit', () {
    test('initial state is disconnected', () {
      final cubit = createCubit();
      addTearDown(cubit.close);

      expect(cubit.state.phase, equals(SystemPhase.disconnected));
      expect(cubit.state.isOperational, isFalse);
    });

    test('reflects operational lifecycle', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);

      lifecycle.emitState(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {MachineCapability.canJog},
          ),
          deviceInfo: 'grblHAL 1.0',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.phase, equals(SystemPhase.operational));
      expect(cubit.state.isOperational, isTrue);
      expect(cubit.state.deviceInfo, equals('grblHAL 1.0'));
    });

    /// @spec §spec:performance-indicator — the view shows the level, the
    /// text for it, and every figure for the hover
    test('reflects the performance indicator', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);
      expect(cubit.state.performanceLevel, PerformanceLevel.excellent);
      expect(cubit.state.performanceDisplayText, isEmpty);

      final metrics = CalculatedPerformanceMetrics(
        rates: {const VisualizerSource(): 40},
      );
      perfMon.emitState(PerformanceMonitoringLoaded(metrics: metrics));
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.performanceLevel, PerformanceLevel.poor);
      expect(cubit.state.performanceDisplayText, metrics.formatIndicatorText());
      expect(cubit.state.performanceDetails, metrics.formatDetails());
    });

    test('reflects connection error', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);

      lifecycle.emitState(
        SystemLifecycleState(
          SystemLifecycle.disconnected(),
          connectionErrorReason: 'Connection refused',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.connectionErrorReason, equals('Connection refused'));
    });

    test('reflects buffer stats from performance cubit', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);

      perf.emitState(
        const MachinePerformanceUpdated(
          bufferStatus: BufferStatus(
            plannerBlocksAvailable: 15,
            rxBytesAvailable: 128,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.plannerBlocksAvailable, equals(15));
      expect(cubit.state.rxBytesAvailable, equals(128));
    });

    test('reflects safety state when operational', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);

      lifecycle.emitState(
        SystemLifecycleState(
          SystemLifecycle.operational(
            safetyState: const SafetyAlarm(code: 1),
            capabilities: const {MachineCapability.canClearAlarm},
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.safetyState, isA<SafetyAlarm>());
    });
  });
}
