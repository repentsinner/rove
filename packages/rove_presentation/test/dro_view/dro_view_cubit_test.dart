import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show FakeReportFreshness;
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

// ── Mocks ────────────────────────────────────────────────────────────

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {
  final _controller = StreamController<MachineCoordinatesState>.broadcast();

  @override
  Stream<MachineCoordinatesState> get stream => _controller.stream;

  void emitState(MachineCoordinatesState newState) {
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

class MockFixtureTableCubit extends Mock implements FixtureTableCubit {
  final _controller = StreamController<FixtureTableState>.broadcast();

  @override
  Stream<FixtureTableState> get stream => _controller.stream;

  void emitState(FixtureTableState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

// ── Helpers ──────────────────────────────────────────────────────────

SystemLifecycleState _operational() => SystemLifecycleState(
  SystemLifecycle.operational(capabilities: const {MachineCapability.canJog}),
);

SystemLifecycleState _disconnected() =>
    SystemLifecycleState(SystemLifecycle.disconnected());

// ── Tests ────────────────────────────────────────────────────────────

void main() {
  late MockMachineCoordinatesCubit coords;
  late MockMachinePerformanceCubit perf;
  late MockSystemLifecycleCubit lifecycle;
  late MockFixtureTableCubit fixtures;
  late FakeReportFreshness freshness;

  setUp(() {
    coords = MockMachineCoordinatesCubit();
    perf = MockMachinePerformanceCubit();
    lifecycle = MockSystemLifecycleCubit();
    fixtures = MockFixtureTableCubit();
    freshness = FakeReportFreshness();

    when(() => coords.state).thenReturn(const MachineCoordinatesInitial());
    when(() => perf.state).thenReturn(const MachinePerformanceInitial());
    when(() => lifecycle.state).thenReturn(_disconnected());
    when(() => fixtures.state).thenReturn(FixtureTableState());
  });

  tearDown(() async {
    await coords.dispose();
    await perf.dispose();
    await lifecycle.dispose();
    await fixtures.dispose();
    await freshness.close();
  });

  DROViewCubit createCubit() => DROViewCubit(
    coordinatesCubit: coords,
    performanceCubit: perf,
    lifecycleCubit: lifecycle,
    fixtureTableCubit: fixtures,
    freshness: freshness,
  );

  group('DROViewCubit', () {
    /// @spec §spec:digital-readout — the DRO marks last known values
    test('keeps the position and marks it while reports are overdue', () async {
      final mPos = Point.create(x: -100.0, y: -200.0, z: -50.0);
      when(() => lifecycle.state).thenReturn(_operational());
      when(() => coords.state).thenReturn(
        MachineCoordinatesUpdated(workPosition: null, machinePosition: mPos),
      );
      final cubit = createCubit();
      addTearDown(cubit.close);
      expect(cubit.state.reportsOverdue, isFalse);

      freshness.reportsOverdue = true;
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.reportsOverdue, isTrue);
      expect(cubit.state.machinePosition, mPos);

      freshness.reportsOverdue = false;
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.reportsOverdue, isFalse);
    });

    test('initial state is not operational with no data', () {
      final cubit = createCubit();
      addTearDown(cubit.close);

      expect(cubit.state.isOperational, isFalse);
      expect(cubit.state.workPosition, isNull);
      expect(cubit.state.machinePosition, isNull);
      expect(cubit.state.hasPerformanceData, isFalse);
    });

    test('becomes operational when lifecycle transitions', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);

      lifecycle.emitState(_operational());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.isOperational, isTrue);
    });

    test('updates coordinates when source cubit emits', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      final cubit = createCubit();
      addTearDown(cubit.close);

      final wPos = Point.create(x: 10.0, y: 20.0, z: 5.0);
      final mPos = Point.create(x: -100.0, y: -200.0, z: -50.0);
      const wcs = WorkCoordinateSystem(systemNumber: 0);

      coords.emitState(
        MachineCoordinatesUpdated(
          workPosition: wPos,
          machinePosition: mPos,
          workCoordinateSystem: wcs,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.workPosition, equals(wPos));
      expect(cubit.state.machinePosition, equals(mPos));
      expect(cubit.state.workCoordinateSystem, equals(wcs));
    });

    test('resolves WCS label from fixture table', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      when(() => fixtures.state).thenReturn(
        FixtureTableState(
          slots: {
            0: FixtureSlot(
              systemNumber: 0,
              offset: Point.create(x: 1.0, y: 0.0, z: 0.0),
              label: 'Workpiece A',
            ),
          },
        ),
      );

      final cubit = createCubit();
      addTearDown(cubit.close);

      coords.emitState(
        MachineCoordinatesUpdated(
          workPosition: Point.create(x: 0.0, y: 0.0, z: 0.0),
          machinePosition: Point.create(x: 0.0, y: 0.0, z: 0.0),
          workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.wcsLabel, equals('Workpiece A'));
    });

    test('falls back to G-code name when fixture has no label', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      when(() => fixtures.state).thenReturn(
        FixtureTableState(
          slots: {
            0: FixtureSlot(
              systemNumber: 0,
              offset: Point.create(x: 1.0, y: 0.0, z: 0.0),
            ),
          },
        ),
      );

      final cubit = createCubit();
      addTearDown(cubit.close);

      coords.emitState(
        MachineCoordinatesUpdated(
          workPosition: Point.create(x: 0.0, y: 0.0, z: 0.0),
          machinePosition: Point.create(x: 0.0, y: 0.0, z: 0.0),
          workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.wcsLabel, equals('G54'));
    });

    test('reactively updates WCS label when fixture table changes', () async {
      when(() => lifecycle.state).thenReturn(_operational());

      final cubit = createCubit();
      addTearDown(cubit.close);

      // First emit coordinates with WCS 0.
      coords.emitState(
        MachineCoordinatesUpdated(
          workPosition: Point.create(x: 0.0, y: 0.0, z: 0.0),
          machinePosition: Point.create(x: 0.0, y: 0.0, z: 0.0),
          workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Label starts as G54 (no fixture label).
      expect(cubit.state.wcsLabel, equals('G54'));

      // Now fixture table updates with a label.
      fixtures.emitState(
        FixtureTableState(
          slots: {
            0: FixtureSlot(
              systemNumber: 0,
              offset: Point.create(x: 1.0, y: 0.0, z: 0.0),
              label: 'Front Left',
            ),
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Label should reactively update.
      expect(cubit.state.wcsLabel, equals('Front Left'));
    });

    test('updates performance data from source cubit', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      final cubit = createCubit();
      addTearDown(cubit.close);

      perf.emitState(
        const MachinePerformanceUpdated(
          feedSpindleStatus: FeedSpindleStatus(
            feedRate: 1500.0,
            programmedSpindleRpm: 24000.0,
          ),
          overrides: OverrideStatus(
            feedOverride: 80,
            rapidsOverride: 100,
            spindleOverride: 110,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.feedRate, equals(1500.0));
      expect(cubit.state.spindleRpm, equals(24000.0));
      expect(cubit.state.feedOverride, equals(80));
      expect(cubit.state.spindleOverride, equals(110));
      expect(cubit.state.hasPerformanceData, isTrue);
    });

    test('hides DRO when lifecycle becomes disconnected', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      final cubit = createCubit();
      addTearDown(cubit.close);

      expect(cubit.state.isOperational, isTrue);

      lifecycle.emitState(_disconnected());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.isOperational, isFalse);
    });
  });
}
