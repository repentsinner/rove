import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('MachineStatusCommandAccess', () {
    test('command-accepting states return true', () {
      const accepting = [
        MachineStatus.idle,
        MachineStatus.running,
        MachineStatus.jogging,
        MachineStatus.check,
      ];
      for (final status in accepting) {
        expect(status.isCommandAccepting, isTrue, reason: '$status');
      }
    });

    test('command-blocked states return false', () {
      const blocked = [
        MachineStatus.unknown,
        MachineStatus.paused,
        MachineStatus.alarm,
        MachineStatus.error,
        MachineStatus.homing,
        MachineStatus.hold,
        MachineStatus.door,
        MachineStatus.sleep,
        MachineStatus.tool,
      ];
      for (final status in blocked) {
        expect(status.isCommandAccepting, isFalse, reason: '$status');
      }
    });

    test('every MachineStatus value is covered', () {
      // Guard against new enum values being added without updating the
      // extension. If this test fails, add the new value to either the
      // accepting or blocked list above.
      const accepting = {
        MachineStatus.idle,
        MachineStatus.running,
        MachineStatus.jogging,
        MachineStatus.check,
      };
      const blocked = {
        MachineStatus.unknown,
        MachineStatus.paused,
        MachineStatus.alarm,
        MachineStatus.error,
        MachineStatus.homing,
        MachineStatus.hold,
        MachineStatus.door,
        MachineStatus.sleep,
        MachineStatus.tool,
      };
      expect({...accepting, ...blocked}, equals(MachineStatus.values.toSet()));
    });
  });
}
