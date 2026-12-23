import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_application/rove_application.dart';
import 'package:test/test.dart';

void main() {
  // @spec §spec:machine-enable-power-control — the power gesture the
  // machine offers follows from the gesture in progress, a latched E-stop
  // report and the live capabilities, never from the last command sent.
  group('machinePowerMode', () {
    const none = <MachineCapability>{};
    const offersOn = {MachineCapability.canPowerOn};
    const offersOff = {MachineCapability.canPowerOff};

    MachinePowerState mode({
      bool enabling = false,
      bool eStopBlocked = false,
      Set<MachineCapability> capabilities = none,
    }) => machinePowerMode(
      enabling: enabling,
      eStopBlocked: eStopBlocked,
      capabilities: capabilities,
    );

    test('offers no gesture without a power capability', () {
      expect(mode(), const MachinePowerUnavailable());
    });

    test('offers Enable while power-on is offered', () {
      expect(mode(capabilities: offersOn), const MachinePowerEnable());
    });

    test('offers Disable while power-off is offered', () {
      expect(mode(capabilities: offersOff), const MachinePowerDisable());
    });

    test('shows Enabling while an Enable runs and power-on is offered', () {
      expect(
        mode(enabling: true, capabilities: offersOn),
        const MachinePowerEnabling(),
      );
    });

    test('ends Enabling once the machine stops offering power-on', () {
      expect(
        mode(enabling: true, capabilities: offersOff),
        const MachinePowerDisable(),
      );
      expect(mode(enabling: true), const MachinePowerUnavailable());
    });

    test('reports the latched E-stop over the resting mode', () {
      expect(
        mode(eStopBlocked: true, capabilities: offersOn),
        const MachinePowerEStopBlocked(),
      );
    });

    test('shows Enabling over a stale E-stop report while a new Enable '
        'runs', () {
      expect(
        mode(enabling: true, eStopBlocked: true, capabilities: offersOn),
        const MachinePowerEnabling(),
      );
    });
  });
}
