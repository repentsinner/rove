import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('EffectiveEnvelope', () {
    /// A Z axis that runs from -[travel] to 0, as grblHAL places one
    /// without force-origin.
    EffectiveEnvelope belowZero({required double wcoZ, double travel = 200}) =>
        EffectiveEnvelope.fromWcoAndMachineZ(
          wcoZ: wcoZ,
          machineZMin: -travel,
          machineZMax: 0.0,
        );

    // A force-origin Z axis that homes negative runs from 0 to +travel
    // (§spec:work-envelope-protection).
    test('measures from the machine Z range, wherever its top is', () {
      final envelope = EffectiveEnvelope.fromWcoAndMachineZ(
        wcoZ: 60.0,
        machineZMin: 0.0,
        machineZMax: 100.0,
      );

      expect(envelope.availableAbove, 40.0);
      expect(envelope.availableBelow, 60.0);
      expect(envelope.zMaxTravel, 100.0);
    });

    group('on a Z axis that runs from -200 to 0', () {
      test('computes available Z above and below WCS Z=0', () {
        // WCO_Z = -50 means WCS origin is 50mm below machine home.
        final envelope = belowZero(wcoZ: -50.0);

        expect(envelope.availableAbove, 50.0);
        expect(envelope.availableBelow, 150.0);
        expect(envelope.zMaxTravel, 200.0);
        expect(envelope.wcoZ, -50.0);
      });

      test('handles WCO at machine home (WCO_Z = 0)', () {
        final envelope = belowZero(wcoZ: 0.0);

        expect(envelope.availableAbove, 0.0);
        expect(envelope.availableBelow, 200.0);
      });

      test('handles WCO at max travel (WCO_Z = -max_travel)', () {
        final envelope = belowZero(wcoZ: -200.0);

        expect(envelope.availableAbove, 200.0);
        expect(envelope.availableBelow, 0.0);
      });

      test('a WCS origin above the top of travel has no room above it', () {
        // Positive WCO_Z can occur with G92 offsets; the origin sits 10 mm
        // above the top.
        final envelope = belowZero(wcoZ: 10.0);

        expect(envelope.availableAbove, -10.0);
        expect(envelope.availableBelow, 210.0);
      });
    });

    test('Equatable compares fields', () {
      final a = belowZero(wcoZ: -50.0);
      final b = belowZero(wcoZ: -50.0);
      final c = belowZero(wcoZ: -60.0);

      expect(a, equals(b));
      expect(a, isNot(equals(c)));
    });

    group('derive', () {
      final travel200 = MachineConfiguration(
        settings: {132: const ConfigurationEntry(index: 132, value: '200')},
      );

      test('measures the work offset against the configuration Z range', () {
        expect(
          EffectiveEnvelope.derive(wcoZ: -50.0, configuration: travel200),
          belowZero(wcoZ: -50.0),
        );
      });

      // §spec:memoized-derivations: an input that becomes absent makes the
      // absent value its key, and the old result goes with it.
      test('is absent without a work offset', () {
        expect(
          EffectiveEnvelope.derive(wcoZ: null, configuration: travel200),
          isNull,
        );
      });

      test('is absent without a configuration', () {
        expect(
          EffectiveEnvelope.derive(wcoZ: -50.0, configuration: null),
          isNull,
        );
      });

      test('is absent when the configuration gives no Z range', () {
        expect(
          EffectiveEnvelope.derive(
            wcoZ: -50.0,
            configuration: MachineConfiguration(),
          ),
          isNull,
        );
      });
    });

    test('toString contains key fields', () {
      final str = belowZero(wcoZ: -50.0).toString();

      expect(str, contains('50.0'));
      expect(str, contains('150.0'));
    });
  });
}
