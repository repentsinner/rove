import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:test/test.dart';

/// @spec §spec:linuxcnc-backend — `linear_units` is machine units per
/// millimetre; the view names its inverse, the scale to millimetres.
void main() {
  group('stat.millimetresPerMachineUnit', () {
    test('is 1 on a millimetre machine', () {
      expect(LinuxCncStat(linearUnits: 1.0).millimetresPerMachineUnit, 1.0);
    });

    test('is 25.4 on an inch machine', () {
      expect(
        LinuxCncStat(linearUnits: 1 / 25.4).millimetresPerMachineUnit,
        closeTo(25.4, 1e-12),
      );
    });

    test('is unknown when linear_units is missing or invalid', () {
      // 0 is the proto3 default: a bridge that does not send the field.
      for (final linearUnits in [0.0, -1.0, double.nan, double.infinity]) {
        expect(
          LinuxCncStat(linearUnits: linearUnits).millimetresPerMachineUnit,
          isNull,
          reason: '$linearUnits',
        );
      }
      expect(LinuxCncStat().millimetresPerMachineUnit, isNull);
    });
  });
}
