import 'package:rove_application/rove_application.dart';
import 'package:test/test.dart';

void main() {
  group('PinnedItemKey.parse (the stored form saved pins carry)', () {
    test('a key under the HAL namespace is a HAL key', () {
      final key = PinnedItemKey.parse('Pins & Signals/axis/x/pos-cmd');
      expect(key, const PinnedHalKey(['axis', 'x', 'pos-cmd']));
      expect((key as PinnedHalKey).halName, 'axis.x.pos-cmd');
    });

    test('a single-segment HAL name parses to that name', () {
      final key = PinnedItemKey.parse('Pins & Signals/spindle-speed');
      expect((key as PinnedHalKey).halName, 'spindle-speed');
    });

    test('any other key is a Status row key', () {
      expect(
        PinnedItemKey.parse('Realtime Status/Position/X'),
        const PinnedRowKey(['Realtime Status', 'Position', 'X']),
      );
    });

    test('the bare namespace, with no HAL name, is a Status row key', () {
      expect(
        PinnedItemKey.parse('Pins & Signals'),
        const PinnedRowKey(['Pins & Signals']),
      );
    });

    // Saved pins persist as strings per profile. A key that does not
    // round-trip would silently stop resolving after the next save.
    for (final stored in const [
      'Pins & Signals/axis/x/pos-cmd',
      'Pins & Signals/spindle-speed',
      'Pins & Signals/joint.0.pos-fb',
      'Pins & Signals',
      'Realtime Status/Position/X',
      'Safety/E-Stop',
      'c',
    ]) {
      test('"$stored" round-trips to the same stored form', () {
        expect(PinnedItemKey.parse(stored).stored, stored);
      });
    }
  });

  group('PinnedItemKey.stored', () {
    test('a HAL key stores its name under the HAL namespace', () {
      expect(
        const PinnedHalKey(['joint', '0', 'pos-fb']).stored,
        'Pins & Signals/joint/0/pos-fb',
      );
    });

    test('a Status row key stores its path', () {
      expect(const PinnedRowKey(['Safety', 'E-Stop']).stored, 'Safety/E-Stop');
    });
  });

  group('a key equals the key its stored form parses to', () {
    // A title may carry the separator: grblHAL reports `[AUX IO:…]` as
    // `Auxiliary I/O`, and plugin rows carry free-form names. The key the
    // Status tree builds and the key a saved pin reloads as name one row.
    for (final key in const [
      PinnedRowKey(['System Info', 'Auxiliary I/O']),
      PinnedRowKey(['System Info', 'Plugin: SD card/FS']),
      PinnedRowKey(['Realtime Status', 'Position Information', 'Work X']),
      PinnedHalKey(['axis', 'x', 'pos-cmd']),
    ]) {
      test(key.stored, () {
        final reloaded = PinnedItemKey.parse(key.stored);
        expect(reloaded, key);
        expect(reloaded.hashCode, key.hashCode);
      });
    }
  });
}
