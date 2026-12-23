import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('HoldPhase', () {
    test('fromCode(0) returns complete', () {
      expect(HoldPhase.fromCode(0), HoldPhase.complete);
    });

    test('fromCode(1) returns inProgress', () {
      expect(HoldPhase.fromCode(1), HoldPhase.inProgress);
    });

    test('fromCode with invalid code returns null', () {
      expect(HoldPhase.fromCode(2), isNull);
      expect(HoldPhase.fromCode(-1), isNull);
      expect(HoldPhase.fromCode(99), isNull);
    });
  });

  /// @spec §spec:capability-provenance — the numbers grblHAL reports
  /// after `Door:` are its parking states (`system.h`, `parking_state_t`)
  group('DoorPhase', () {
    test('fromCode follows the parking states', () {
      expect(DoorPhase.fromCode(0), DoorPhase.closed);
      expect(DoorPhase.fromCode(1), DoorPhase.ajar);
      expect(DoorPhase.fromCode(2), DoorPhase.retracting);
      expect(DoorPhase.fromCode(3), DoorPhase.cancel);
      expect(DoorPhase.fromCode(4), DoorPhase.resuming);
    });

    test('fromCode with invalid code returns null', () {
      expect(DoorPhase.fromCode(5), isNull);
      expect(DoorPhase.fromCode(-1), isNull);
      expect(DoorPhase.fromCode(99), isNull);
    });
  });

  group('StatusSubcode', () {
    test('AlarmSubcode carries alarm code', () {
      const subcode = AlarmSubcode(GrblAlarmCode.homingRequired);
      expect(subcode.alarmCode, GrblAlarmCode.homingRequired);
      expect(subcode.alarmCode.code, 11);
    });

    test('HoldSubcode carries phase', () {
      const subcode = HoldSubcode(HoldPhase.complete);
      expect(subcode.phase, HoldPhase.complete);
    });

    test('DoorSubcode carries phase', () {
      const subcode = DoorSubcode(DoorPhase.resuming);
      expect(subcode.phase, DoorPhase.resuming);
    });
  });
}
