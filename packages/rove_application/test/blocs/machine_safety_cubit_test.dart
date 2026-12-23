import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

/// @spec §spec:safety-systems-projection — the safety cubit subscribes to the
/// distributor's backend-neutral safety projection stream and exposes the
/// projection to the Status panel. A category absent on a backend renders
/// as unknown, not a false OK.
void main() {
  late MockMachineMessageDistributor distributor;
  late StreamController<SafetyProjectionUpdate> controller;

  setUp(() {
    distributor = MockMachineMessageDistributor();
    controller = StreamController<SafetyProjectionUpdate>.broadcast();
    when(
      () => distributor.safetyProjectionUpdates,
    ).thenAnswer((_) => controller.stream);
  });

  tearDown(() async {
    await controller.close();
  });

  test('starts in initial state', () {
    final cubit = MachineSafetyCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );
    expect(cubit.state, isA<MachineSafetyInitial>());
    cubit.close();
  });

  test('emits updated state on safety projection', () async {
    final cubit = MachineSafetyCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );

    controller.add(
      const SafetyProjectionUpdate(
        limitTriggered: true,
        probeTriggered: false,
        doorOpen: false,
        spindleRunning: true,
        coolantActive: false,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    final state = cubit.state;
    expect(state, isA<MachineSafetyUpdated>());
    final updated = state as MachineSafetyUpdated;
    expect(updated.limitTriggered, isTrue);
    expect(updated.probeTriggered, isFalse);
    expect(updated.doorOpen, isFalse);
    expect(updated.spindleRunning, isTrue);
    expect(updated.coolantActive, isFalse);

    await cubit.close();
  });

  test('null category renders as unknown, not a false OK', () async {
    final cubit = MachineSafetyCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );

    controller.add(
      const SafetyProjectionUpdate(
        limitTriggered: true,
        // probe/door/coolant unknown on this backend.
      ),
    );
    await Future<void>.delayed(Duration.zero);

    final updated = cubit.state as MachineSafetyUpdated;
    expect(updated.limitTriggered, isTrue);
    expect(updated.probeTriggered, isNull);
    expect(updated.doorOpen, isNull);
    expect(updated.coolantActive, isNull);

    await cubit.close();
  });

  // grblHAL reports its accessories only on a change and with each
  // overrides refresh, so a report that does not say keeps what the last
  // one said, and a report that does say replaces it.
  test(
    'a field the report leaves null keeps its last reported value',
    () async {
      final cubit = MachineSafetyCubit(
        distributor,
        link: FakeConnectionStateProvider.opened(),
      );

      controller.add(
        const SafetyProjectionUpdate(
          limitTriggered: true,
          spindleRunning: true,
          spindleClockwise: false,
          floodActive: true,
          coolantActive: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      controller.add(const SafetyProjectionUpdate(limitTriggered: false));
      await Future<void>.delayed(Duration.zero);

      var updated = cubit.state as MachineSafetyUpdated;
      expect(updated.limitTriggered, isFalse);
      expect(updated.spindleRunning, isTrue);
      expect(updated.spindleClockwise, isFalse);
      expect(updated.floodActive, isTrue);
      expect(updated.coolantActive, isTrue);

      controller.add(
        const SafetyProjectionUpdate(
          limitTriggered: false,
          spindleRunning: false,
          floodActive: false,
          mistActive: false,
          coolantActive: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      updated = cubit.state as MachineSafetyUpdated;
      expect(updated.spindleRunning, isFalse);
      expect(updated.coolantActive, isFalse);

      await cubit.close();
    },
  );

  /// @spec §spec:derived-state — the projection is a fact of the link it
  /// was reported on.
  test('a closed link reads initial, takes no report, and leaves the next '
      'link no accessory state', () async {
    final link = FakeConnectionStateProvider.opened();
    final cubit = MachineSafetyCubit(distributor, link: link);

    controller.add(
      const SafetyProjectionUpdate(limitTriggered: true, spindleRunning: true),
    );
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state, isA<MachineSafetyUpdated>());

    link.emit(const CncDisconnected());
    expect(cubit.state, isA<MachineSafetyInitial>());

    controller.add(const SafetyProjectionUpdate(spindleRunning: true));
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state, isA<MachineSafetyInitial>());

    link.emit(
      const CncConnected(
        url: 'ws://next.test',
        machineStatus: .idle,
        backend: ControllerBackend.grblHal,
      ),
    );
    controller.add(const SafetyProjectionUpdate(limitTriggered: false));
    await Future<void>.delayed(Duration.zero);
    expect((cubit.state as MachineSafetyUpdated).spindleRunning, isNull);

    await cubit.close();
    await link.close();
  });
}
