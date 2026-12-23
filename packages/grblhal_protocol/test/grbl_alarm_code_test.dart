import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('GrblAlarmCode.displayName', () {
    test('each non-unknown code has a non-empty display name', () {
      for (final code in GrblAlarmCode.values) {
        if (code == GrblAlarmCode.unknown) continue;
        expect(
          code.displayName,
          isNotEmpty,
          reason: '${code.name} displayName',
        );
      }
    });

    test('specific codes have expected names', () {
      expect(GrblAlarmCode.hardLimit.displayName, 'Hard Limit');
      expect(GrblAlarmCode.softLimit.displayName, 'Soft Limit');
      expect(GrblAlarmCode.homingRequired.displayName, 'Homing Required');
      expect(GrblAlarmCode.eStop.displayName, 'E-Stop');
      expect(GrblAlarmCode.motorFault.displayName, 'Motor Fault');
    });

    test('unknown code has fallback name', () {
      expect(GrblAlarmCode.unknown.displayName, 'Unknown Alarm');
    });
  });
}
