import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/timer_factory.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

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

SystemLifecycleState _operational({
  required Set<MachineCapability> capabilities,
  SafetyState safety = const SafetyOk(),
}) => SystemLifecycleState(
  SystemLifecycle.operational(safetyState: safety, capabilities: capabilities),
);

void main() {
  setUpAll(() {
    registerFallbackValue(const MachineOffCommand());
  });

  group('MachinePowerCubit (§spec:machine-enable-power-control)', () {
    late MockCommunicationRepository comm;
    late MockSystemLifecycleCubit lifecycle;
    late TestTimerFactory timerFactory;

    setUp(() {
      comm = MockCommunicationRepository();
      lifecycle = MockSystemLifecycleCubit();
      timerFactory = TestTimerFactory();
      when(() => comm.sendCommand(any())).thenAnswer((_) async => true);
    });

    tearDown(() async {
      await lifecycle.dispose();
    });

    MachinePowerCubit build({SystemLifecycleState? initial}) {
      when(
        () => lifecycle.state,
      ).thenReturn(initial ?? _operational(capabilities: const {}));
      return MachinePowerCubit(
        systemLifecycleCubit: lifecycle,
        communicationRepository: comm,
        timerFactory: timerFactory,
        eStopClearTimeout: const Duration(seconds: 5),
      );
    }

    test('no power capability → Unavailable', () {
      final cubit = build(initial: _operational(capabilities: const {}));
      expect(cubit.state, isA<MachinePowerUnavailable>());
    });

    test('canPowerOn → Enable', () {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetyEStop(recovery: EStopRecovery.enable),
        ),
      );
      expect(cubit.state, isA<MachinePowerEnable>());
    });

    test('canPowerOff → Disable', () {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOff},
        ),
      );
      expect(cubit.state, isA<MachinePowerDisable>());
    });

    test(
      'reflects live state changes (cooperative power, §spec:machine-enable-power-control)',
      () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetyEStop(recovery: EStopRecovery.enable),
          ),
        );
        expect(cubit.state, isA<MachinePowerEnable>());

        // A pendant powers the machine on under Rove.
        lifecycle.emitState(
          _operational(capabilities: const {MachineCapability.canPowerOff}),
        );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<MachinePowerDisable>());
      },
    );

    test('disable sends MachineOffCommand', () async {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOff},
        ),
      );

      await cubit.disable();

      verify(() => comm.sendCommand(const MachineOffCommand())).called(1);
    });

    test('enable sends EStopReset, waits for clear, then MachineOn', () async {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetyEStop(recovery: EStopRecovery.enable),
        ),
      );

      final future = cubit.enable();
      await Future<void>.delayed(Duration.zero);

      // E-stop reset goes out first; machine-on is held until E-stop clears.
      verify(() => comm.sendCommand(const EStopResetCommand())).called(1);
      verifyNever(() => comm.sendCommand(const MachineOnCommand()));
      expect(cubit.state, isA<MachinePowerEnabling>());

      // E-stop clears on the live stream (task_state estop → off).
      lifecycle.emitState(
        _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetySleep(),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Machine-on now goes out, but the control holds Enabling until the
      // live state confirms power-on (no mid-transition reconcile).
      verify(() => comm.sendCommand(const MachineOnCommand())).called(1);
      expect(cubit.state, isA<MachinePowerEnabling>());

      // Machine reports powered on (canPowerOff).
      lifecycle.emitState(
        _operational(capabilities: const {MachineCapability.canPowerOff}),
      );
      await future;

      expect(cubit.state, isA<MachinePowerDisable>());
    });

    test(
      'enable holds Enabling until power-on — never flashes Enable',
      () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetyEStop(recovery: EStopRecovery.enable),
          ),
        );

        // The control must move Enabling → Disable with no Enable in between:
        // reconciling off stale capabilities after MachineOn would flash Enable
        // (looks like power-on failed) and re-arm a redundant dispatch.
        final ordered = expectLater(
          cubit.stream,
          emitsInOrder(<Matcher>[
            isA<MachinePowerEnabling>(),
            isA<MachinePowerDisable>(),
          ]),
        );

        final future = cubit.enable();
        await Future<void>.delayed(Duration.zero);
        lifecycle.emitState(
          _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetySleep(),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        lifecycle.emitState(
          _operational(capabilities: const {MachineCapability.canPowerOff}),
        );
        await future;
        await ordered;
      },
    );

    test('enable recovers to live state when a command send fails', () async {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetyEStop(recovery: EStopRecovery.enable),
        ),
      );
      // The link drops mid-gesture: the E-stop-reset send rejects.
      when(
        () => comm.sendCommand(const EStopResetCommand()),
      ).thenThrow(Exception('connection lost'));

      await cubit.enable();

      // The control must not wedge in Enabling; it reconciles to the live
      // capability set so the operator can retry.
      expect(cubit.state, isA<MachinePowerEnable>());

      // And a subsequent gesture is not blocked by a stuck in-flight flag.
      when(() => comm.sendCommand(any())).thenAnswer((_) async => true);
      final retry = cubit.enable();
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<MachinePowerEnabling>());
      lifecycle.emitState(
        _operational(capabilities: const {MachineCapability.canPowerOff}),
      );
      await retry;
      expect(cubit.state, isA<MachinePowerDisable>());
    });

    test('closing mid-Enable does not emit after close', () async {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetyEStop(recovery: EStopRecovery.enable),
        ),
      );

      final future = cubit.enable();
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<MachinePowerEnabling>());

      // Tearing the cubit down while it awaits E-stop clear must not leave the
      // enable() future hanging, nor emit after close (StateError).
      await cubit.close();
      timerFactory.elapse(const Duration(seconds: 5));

      await expectLater(future, completes);
    });

    test(
      'enable times out with latched E-stop → EStopBlocked report',
      () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetyEStop(recovery: EStopRecovery.enable),
          ),
        );

        final future = cubit.enable();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<MachinePowerEnabling>());

        // E-stop never clears (physical latch); the timeout fires.
        timerFactory.elapse(const Duration(seconds: 5));
        await future;

        expect(cubit.state, isA<MachinePowerEStopBlocked>());
        verifyNever(() => comm.sendCommand(const MachineOnCommand()));
      },
    );

    test('EStopBlocked clears to Enable when E-stop is released', () async {
      final cubit = build(
        initial: _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetyEStop(recovery: EStopRecovery.enable),
        ),
      );

      final future = cubit.enable();
      await Future<void>.delayed(Duration.zero);
      timerFactory.elapse(const Duration(seconds: 5));
      await future;
      expect(cubit.state, isA<MachinePowerEStopBlocked>());

      // Operator releases the hardware E-stop; live state advances.
      lifecycle.emitState(
        _operational(
          capabilities: const {MachineCapability.canPowerOn},
          safety: const SafetySleep(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<MachinePowerEnable>());
    });

    /// @spec §spec:machine-enable-power-control — a command goes out only
    /// while the live state permits it, and no send holds Enabling.
    group('Enable sends only what the live state permits', () {
      test('sends nothing when the machine does not offer power-on', () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOff},
          ),
        );

        await cubit.enable();

        verifyNever(() => comm.sendCommand(any()));
        expect(cubit.state, isA<MachinePowerDisable>());
      });

      test('sends nothing on a closed link', () async {
        final cubit = build(
          initial: SystemLifecycleState(SystemLifecycle.disconnected()),
        );

        await cubit.enable();

        verifyNever(() => comm.sendCommand(any()));
      });

      test('withholds machine-on once power-on is no longer offered', () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetyEStop(recovery: EStopRecovery.enable),
          ),
        );

        final future = cubit.enable();
        await Future<void>.delayed(Duration.zero);
        // The E-stop clears, and the controller withdraws power-on.
        lifecycle.emitState(
          _operational(capabilities: const {}, safety: const SafetySleep()),
        );
        await future;

        verifyNever(() => comm.sendCommand(const MachineOnCommand()));
        expect(cubit.state, isA<MachinePowerUnavailable>());
      });

      test('a send that never completes ends Enabling at the bound', () async {
        when(
          () => comm.sendCommand(const EStopResetCommand()),
        ).thenAnswer((_) => Completer<bool>().future);
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetyEStop(recovery: EStopRecovery.enable),
          ),
        );

        final future = cubit.enable();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state, isA<MachinePowerEnabling>());
        timerFactory.elapse(const Duration(seconds: 5));
        await future;

        expect(cubit.state, isA<MachinePowerEnable>());
        verifyNever(() => comm.sendCommand(const MachineOnCommand()));
      });
    });

    /// @spec §spec:derived-state — a closed link ends the gesture.
    group('link closes mid-Enable', () {
      final disconnected = SystemLifecycleState(SystemLifecycle.disconnected());

      test('while waiting for the E-stop to clear, machine-on is not '
          'sent', () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetyEStop(recovery: EStopRecovery.enable),
          ),
        );

        final future = cubit.enable();
        await Future<void>.delayed(Duration.zero);
        lifecycle.emitState(disconnected);
        await future;

        verifyNever(() => comm.sendCommand(const MachineOnCommand()));
        expect(cubit.state, isA<MachinePowerUnavailable>());
      });

      test('while waiting for power-on, the control leaves Enabling at '
          'once', () async {
        final cubit = build(
          initial: _operational(
            capabilities: const {MachineCapability.canPowerOn},
            safety: const SafetySleep(),
          ),
        );

        final future = cubit.enable();
        await Future<void>.delayed(Duration.zero);
        verify(() => comm.sendCommand(const MachineOnCommand())).called(1);
        expect(cubit.state, isA<MachinePowerEnabling>());

        lifecycle.emitState(disconnected);
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state, isA<MachinePowerUnavailable>());
        await future;
        expect(cubit.state, isA<MachinePowerUnavailable>());
      });
    });
  });
}
