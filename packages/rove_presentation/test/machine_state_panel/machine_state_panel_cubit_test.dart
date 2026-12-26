import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ActivityIdle,
        IntrospectionDirection,
        IntrospectionKind,
        IntrospectionNode,
        IntrospectionType,
        SettingDataType,
        SettingGroup,
        SafetyOk,
        SettingMetadata,
        SystemLifecycle;
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show FakeReportFreshness;
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockMachineCoordinatesCubit extends MockCubit<MachineCoordinatesState>
    implements MachineCoordinatesCubit {}

class MockMachinePerformanceCubit extends MockCubit<MachinePerformanceState>
    implements MachinePerformanceCubit {}

class MockMachineSafetyCubit extends MockCubit<MachineSafetyState>
    implements MachineSafetyCubit {}

class MockSettingsManagementCubit extends MockCubit<SettingsManagementState>
    implements SettingsManagementCubit {}

class MockMachineConfigurationCubit extends MockCubit<MachineConfigurationState>
    implements MachineConfigurationCubit {}

class MockMachineSystemInfoCubit extends MockCubit<MachineSystemInfoState>
    implements MachineSystemInfoCubit {}

class MockPinsSignalsCubit extends MockCubit<PinsSignalsState>
    implements PinsSignalsCubit {}

void main() {
  late FakeReportFreshness freshness;
  setUp(() => freshness = FakeReportFreshness());
  tearDown(() => freshness.close());
  late MockSystemLifecycleCubit lifecycle;
  late MockMachineCoordinatesCubit coordinates;
  late MockMachinePerformanceCubit performance;
  late MockMachineSafetyCubit safety;
  late MockSettingsManagementCubit settings;
  late MockMachineConfigurationCubit configuration;
  late MockMachineSystemInfoCubit systemInfo;
  late MockPinsSignalsCubit pinsSignals;

  setUp(() {
    lifecycle = MockSystemLifecycleCubit();
    coordinates = MockMachineCoordinatesCubit();
    performance = MockMachinePerformanceCubit();
    safety = MockMachineSafetyCubit();
    settings = MockSettingsManagementCubit();
    configuration = MockMachineConfigurationCubit();
    systemInfo = MockMachineSystemInfoCubit();
    pinsSignals = MockPinsSignalsCubit();

    when(
      () => lifecycle.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

    when(() => coordinates.state).thenReturn(const MachineCoordinatesInitial());
    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());

    when(() => performance.state).thenReturn(const MachinePerformanceInitial());
    when(() => performance.stream).thenAnswer((_) => const Stream.empty());

    when(() => safety.state).thenReturn(const MachineSafetyInitial());
    when(() => safety.stream).thenAnswer((_) => const Stream.empty());

    when(() => settings.state).thenReturn(const SettingsManagementInitial());
    when(() => settings.stream).thenAnswer((_) => const Stream.empty());

    when(
      () => configuration.state,
    ).thenReturn(const MachineConfigurationInitial());
    when(() => configuration.stream).thenAnswer((_) => const Stream.empty());

    when(() => systemInfo.state).thenReturn(const MachineSystemInfoInitial());
    when(() => systemInfo.stream).thenAnswer((_) => const Stream.empty());

    when(() => pinsSignals.state).thenReturn(const PinsSignalsInitial());
    when(() => pinsSignals.stream).thenAnswer((_) => const Stream.empty());
  });

  MachineStatePanelCubit buildCubit() => MachineStatePanelCubit(
    lifecycleCubit: lifecycle,
    coordinatesCubit: coordinates,
    performanceCubit: performance,
    safetyCubit: safety,
    settingsCubit: settings,
    configurationCubit: configuration,
    systemInfoCubit: systemInfo,
    pinsSignalsCubit: pinsSignals,
    freshness: freshness,
  );

  group('MachineStatePanelCubit', () {
    /// @spec §spec:status-report-watchdog — the Status panel marks last
    /// known values
    test('marks the realtime values, and no other, while reports are '
        'overdue', () async {
      when(() => coordinates.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(1, 2, 3),
          machinePosition: Point.xyz(11, 12, 13),
        ),
      );
      final cubit = buildCubit()..setStatusVisible(true);
      addTearDown(cubit.close);
      List<String> marked() => [
        for (final item in cubit.state.statusItems)
          if (item.isOverdue) item.title,
      ];
      final titles = [for (final i in cubit.state.statusItems) i.title];
      expect(marked(), isEmpty);

      freshness.reportsOverdue = true;
      await Future<void>.delayed(Duration.zero);
      expect(marked(), containsAll(['Machine X', 'Machine Y', 'Machine Z']));
      final systemInfo = cubit.state.statusItems.skipWhile(
        (item) => item.title != 'System Info',
      );
      expect(systemInfo.any((item) => item.isOverdue), isFalse);
      expect([for (final i in cubit.state.statusItems) i.title], titles);

      freshness.reportsOverdue = false;
      await Future<void>.delayed(Duration.zero);
      expect(marked(), isEmpty);
    });

    test('initial state aggregates all source cubit states', () {
      final cubit = buildCubit();

      expect(
        cubit.state.lifecycle,
        SystemLifecycleState(SystemLifecycle.disconnected()),
      );
      expect(cubit.state.coordinates, const MachineCoordinatesInitial());
      expect(cubit.state.performance, const MachinePerformanceInitial());
      expect(cubit.state.safety, const MachineSafetyInitial());
      expect(cubit.state.settings, const SettingsManagementInitial());
      expect(cubit.state.configuration, const MachineConfigurationInitial());
      expect(cubit.state.systemInfo, const MachineSystemInfoInitial());

      cubit.close();
    });

    test('emits new state when lifecycle cubit changes', () async {
      final controller = StreamController<SystemLifecycleState>();
      when(() => lifecycle.stream).thenAnswer((_) => controller.stream);

      final cubit = buildCubit();

      final newState = SystemLifecycleState(SystemLifecycle.connecting());
      when(() => lifecycle.state).thenReturn(newState);
      controller.add(newState);

      await expectLater(
        cubit.stream,
        emits(
          predicate<MachineStatePanelState>((s) => s.lifecycle == newState),
        ),
      );

      await cubit.close();
      await controller.close();
    });

    test('emits new state when coordinates cubit changes', () async {
      final controller = StreamController<MachineCoordinatesState>();
      when(() => coordinates.stream).thenAnswer((_) => controller.stream);

      final cubit = buildCubit();

      const newState = MachineCoordinatesUpdated(
        workPosition: null,
        machinePosition: null,
      );
      when(() => coordinates.state).thenReturn(newState);
      controller.add(newState);

      await expectLater(
        cubit.stream,
        emits(
          predicate<MachineStatePanelState>((s) => s.coordinates == newState),
        ),
      );

      await cubit.close();
      await controller.close();
    });

    group('definition composition', () {
      // A loaded settings tree, so the definition is composed from it
      // rather than carried through from the configuration cubit.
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

      /// @spec §spec:widget-rebuild-scope — invariant work runs once
      test('reuses the composed definition across telemetry emits', () async {
        final controller = StreamController<MachineCoordinatesState>();
        when(() => settings.state).thenReturn(loadedSettings);
        when(() => coordinates.stream).thenAnswer((_) => controller.stream);

        final cubit = buildCubit();
        final composed = cubit.state.definition;
        expect(composed, isNotNull);

        const moved = MachineCoordinatesUpdated(
          workPosition: null,
          machinePosition: null,
        );
        when(() => coordinates.state).thenReturn(moved);
        controller.add(moved);
        final next = await cubit.stream.first;

        expect(next.coordinates, moved);
        expect(identical(next.definition, composed), isTrue);

        await cubit.close();
        await controller.close();
      });

      test('recomposes the definition when settings change', () async {
        final controller = StreamController<SettingsManagementState>();
        when(() => settings.stream).thenAnswer((_) => controller.stream);

        final cubit = buildCubit();
        expect(cubit.state.definition, isNull);

        when(() => settings.state).thenReturn(loadedSettings);
        controller.add(loadedSettings);
        final next = await cubit.stream.first;

        expect(next.definition?.entries.map((e) => e.settingId), [110]);

        await cubit.close();
        await controller.close();
      });
    });

    test('cancels subscriptions on close', () async {
      final controllers = <StreamController<dynamic>>[
        StreamController<SystemLifecycleState>(),
        StreamController<MachineCoordinatesState>(),
        StreamController<MachinePerformanceState>(),
        StreamController<MachineSafetyState>(),
        StreamController<SettingsManagementState>(),
        StreamController<MachineConfigurationState>(),
        StreamController<MachineSystemInfoState>(),
        StreamController<PinsSignalsState>(),
      ];

      when(() => lifecycle.stream).thenAnswer(
        (_) => controllers[0].stream as Stream<SystemLifecycleState>,
      );
      when(() => coordinates.stream).thenAnswer(
        (_) => controllers[1].stream as Stream<MachineCoordinatesState>,
      );
      when(() => performance.stream).thenAnswer(
        (_) => controllers[2].stream as Stream<MachinePerformanceState>,
      );
      when(
        () => safety.stream,
      ).thenAnswer((_) => controllers[3].stream as Stream<MachineSafetyState>);
      when(() => settings.stream).thenAnswer(
        (_) => controllers[4].stream as Stream<SettingsManagementState>,
      );
      when(() => configuration.stream).thenAnswer(
        (_) => controllers[5].stream as Stream<MachineConfigurationState>,
      );
      when(() => systemInfo.stream).thenAnswer(
        (_) => controllers[6].stream as Stream<MachineSystemInfoState>,
      );
      when(
        () => pinsSignals.stream,
      ).thenAnswer((_) => controllers[7].stream as Stream<PinsSignalsState>);

      final cubit = buildCubit();
      await cubit.close();

      for (final c in controllers) {
        expect(c.hasListener, isFalse);
        await c.close();
      }
    });

    group('Status tree', () {
      String title(HierarchicalItem item) => item.title;

      /// The Pins & Signals rows at the end of [items]: the section title
      /// and what follows it.
      List<String> pinsRows(List<HierarchicalItem> items) {
        final start = items.indexWhere(
          (i) =>
              i.title == MachineStateHierarchyBuilder.pinsSignalsSectionTitle,
        );
        return start < 0 ? const [] : items.skip(start).map(title).toList();
      }

      test('is the curated tree for the owner states', () {
        final cubit = buildCubit()..setStatusVisible(true);
        expect(cubit.state.statusItems.map(title).take(3), [
          'Realtime Status',
          'Core Machine Status',
          'Status',
        ]);
        expect(
          cubit.state.statusItems,
          containsAllInOrder(
            MachineStateHierarchyBuilder.buildHierarchy(
              coordinatesState: coordinates.state,
              lifecycleState: lifecycle.state,
              performanceState: performance.state,
              safetyState: safety.state,
              systemInfoState: systemInfo.state,
            ),
          ),
        );
        cubit.close();
      });

      test('appends the Pins & Signals enumeration below the curated '
          'tree', () {
        when(() => pinsSignals.state).thenReturn(
          const PinsSignalsLoaded([
            IntrospectionNode(
              name: 'axis.x.pos-cmd',
              kind: IntrospectionKind.pin,
              type: IntrospectionType.float,
              direction: IntrospectionDirection.out,
              value: '1.000',
            ),
          ]),
        );
        final cubit = buildCubit()..setStatusVisible(true);
        expect(pinsRows(cubit.state.statusItems), [
          'Pins & Signals',
          'axis',
          'x',
          'pos-cmd',
        ]);
        cubit.close();
      });

      for (final (pins, hint) in const [
        (PinsSignalsInitial(), 'Connect to a controller to inspect pins'),
        (PinsSignalsLoaded([]), 'No pins reported'),
        (
          PinsSignalsError(),
          'Introspection unavailable — History has the reason',
        ),
      ]) {
        test('a visible view reads "$hint" for ${pins.runtimeType}', () {
          when(() => pinsSignals.state).thenReturn(pins);
          final cubit = buildCubit()..setStatusVisible(true);
          expect(pinsRows(cubit.state.statusItems), ['Pins & Signals', hint]);
          cubit.close();
        });
      }

      test('a hidden view with no enumeration has no Pins & Signals '
          'section', () {
        final cubit = buildCubit()..setStatusVisible(false);
        expect(pinsRows(cubit.state.statusItems), isEmpty);
        expect(cubit.state.statusItems, isNotEmpty);
        cubit.close();
      });

      test('starts and stops the Pins & Signals poll with the view', () {
        final cubit = buildCubit()..setStatusVisible(true);
        verify(() => pinsSignals.setVisible(true)).called(1);
        cubit.setStatusVisible(false);
        verify(() => pinsSignals.setVisible(false)).called(1);
        cubit.close();
      });

      test('closing stops the Pins & Signals poll', () async {
        final cubit = buildCubit()..setStatusVisible(true);
        await cubit.close();
        verify(() => pinsSignals.setVisible(false)).called(1);
      });

      test('a closed view model ignores a visibility change', () async {
        final cubit = buildCubit();
        await cubit.close();
        clearInteractions(pinsSignals);
        cubit.setStatusVisible(true);
        verifyNever(() => pinsSignals.setVisible(any()));
      });

      test('rebuilds on a Pins & Signals change while visible', () async {
        final controller = StreamController<PinsSignalsState>();
        when(() => pinsSignals.stream).thenAnswer((_) => controller.stream);
        final cubit = buildCubit()..setStatusVisible(true);

        when(() => pinsSignals.state).thenReturn(const PinsSignalsError());
        controller.add(const PinsSignalsError());
        final next = await cubit.stream.first;

        expect(
          pinsRows(next.statusItems).last,
          'Introspection unavailable — History has the reason',
        );
        await cubit.close();
        await controller.close();
      });

      test('a hidden view keeps its tree until it is visible again', () async {
        final controller = StreamController<SystemLifecycleState>();
        when(() => lifecycle.stream).thenAnswer((_) => controller.stream);
        final cubit = buildCubit()..setStatusVisible(false);
        final hidden = cubit.state.statusItems;

        final connecting = SystemLifecycleState(SystemLifecycle.connecting());
        when(() => lifecycle.state).thenReturn(connecting);
        controller.add(connecting);
        final next = await cubit.stream.first;

        // The owner state reaches the panel state, but the tree is not
        // rebuilt while nothing renders it.
        expect(next.lifecycle, connecting);
        expect(identical(next.statusItems, hidden), isTrue);

        cubit.setStatusVisible(true);
        expect(cubit.state.statusItems, [
          ...MachineStateHierarchyBuilder.buildHierarchy(
            coordinatesState: coordinates.state,
            lifecycleState: connecting,
            performanceState: performance.state,
            safetyState: safety.state,
            systemInfoState: systemInfo.state,
          ),
          ...MachineStateHierarchyBuilder.introspectionItems(
            const [],
            placeholder: 'Connect to a controller to inspect pins',
          ),
        ]);
        await cubit.close();
        await controller.close();
      });

      /// @spec §spec:memoized-derivations — the Pins & Signals rows are
      /// built once per enumeration, not once per status report
      test('an owner change keeps the Pins & Signals rows it already '
          'built', () async {
        when(() => pinsSignals.state).thenReturn(
          const PinsSignalsLoaded([
            IntrospectionNode(
              name: 'axis.x.pos-cmd',
              kind: IntrospectionKind.pin,
              type: IntrospectionType.float,
              direction: IntrospectionDirection.out,
              value: '1.000',
            ),
          ]),
        );
        final controller = StreamController<SystemLifecycleState>();
        when(() => lifecycle.stream).thenAnswer((_) => controller.stream);
        final cubit = buildCubit()..setStatusVisible(true);
        final before = cubit.state.statusItems;

        final operational = SystemLifecycleState(
          SystemLifecycle.operational(),
          lastKnownSafetyState: const SafetyOk(),
          lastKnownActivityState: const ActivityIdle(),
        );
        when(() => lifecycle.state).thenReturn(operational);
        controller.add(operational);
        final next = await cubit.stream.first;

        expect(identical(next.statusItems, before), isFalse);
        final pinsAt = next.statusItems.indexWhere(
          (i) =>
              i.title == MachineStateHierarchyBuilder.pinsSignalsSectionTitle,
        );
        final beforeAt = before.indexWhere(
          (i) =>
              i.title == MachineStateHierarchyBuilder.pinsSignalsSectionTitle,
        );
        for (var i = 0; i < next.statusItems.length - pinsAt; i++) {
          expect(
            identical(next.statusItems[pinsAt + i], before[beforeAt + i]),
            isTrue,
          );
        }
        await cubit.close();
        await controller.close();
      });

      /// @spec §spec:widget-rebuild-scope — an unchanged tree keeps its list
      test('an emit that leaves the tree unchanged keeps the same '
          'list', () async {
        final controller = StreamController<SettingsManagementState>();
        when(() => settings.stream).thenAnswer((_) => controller.stream);
        final cubit = buildCubit()..setStatusVisible(true);
        final before = cubit.state.statusItems;

        const failed = SettingsManagementError();
        when(() => settings.state).thenReturn(failed);
        controller.add(failed);
        final next = await cubit.stream.first;

        expect(next.settings, failed);
        expect(identical(next.statusItems, before), isTrue);
        await cubit.close();
        await controller.close();
      });
    });

    test('state supports equality', () {
      final state1 = MachineStatePanelState(
        lifecycle: SystemLifecycleState(SystemLifecycle.disconnected()),
        coordinates: const MachineCoordinatesInitial(),
        performance: const MachinePerformanceInitial(),
        safety: const MachineSafetyInitial(),
        settings: const SettingsManagementInitial(),
        configuration: const MachineConfigurationInitial(),
        systemInfo: const MachineSystemInfoInitial(),
      );

      final state2 = MachineStatePanelState(
        lifecycle: SystemLifecycleState(SystemLifecycle.disconnected()),
        coordinates: const MachineCoordinatesInitial(),
        performance: const MachinePerformanceInitial(),
        safety: const MachineSafetyInitial(),
        settings: const SettingsManagementInitial(),
        configuration: const MachineConfigurationInitial(),
        systemInfo: const MachineSystemInfoInitial(),
      );

      expect(state1, equals(state2));
    });
  });
}
