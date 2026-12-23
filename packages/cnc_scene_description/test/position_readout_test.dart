import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:test/test.dart';

/// Column of every decimal point in [line].
List<int> _decimalPoints(String line) => [
  for (var i = 0; i < line.length; i++)
    if (line[i] == '.') i,
];

void main() {
  /// @spec §spec:callout-label-size — the DRO and the machine-position
  /// callout share one layout, aligned at the decimal points
  group('PositionReadout', () {
    test('right-aligns the label and each value in its column', () {
      expect(
        PositionReadout.row('MPos', -153.478, 0.5, -71.598),
        '        MPos  -153.478     0.500   -71.598',
      );
    });

    test('names each axis over its column', () {
      expect(
        PositionReadout.legend(),
        '                     X         Y         Z',
      );
    });

    test('puts every decimal point of an axis in one column', () {
      final work = PositionReadout.row(
        PositionReadout.workLabel('G54'),
        1,
        -2000,
        3,
      );
      final machine = PositionReadout.row(
        PositionReadout.machineLabel,
        -1000,
        2,
        30,
      );

      expect(work.length, machine.length);
      expect(_decimalPoints(work), _decimalPoints(machine));
    });

    test('fits the widest label and value with a space between', () {
      const widest = -9999.999;
      final row = PositionReadout.row(
        PositionReadout.workLabel('G59.3'),
        widest,
        widest,
        widest,
      );

      expect(row, 'WPos (G59.3) -9999.999 -9999.999 -9999.999');
      expect(row.length, PositionReadout.legend().length);
    });

    test('formats values with the DRO precision', () {
      expect(
        PositionReadout.row('MPos', 123.456789, -0.001, 999.9),
        contains('123.457    -0.001   999.900'),
      );
      expect(CncLayoutConstants.coordinatePrecision, 3);
    });

    test('tags the work position with its coordinate system when known', () {
      expect(PositionReadout.workLabel('G55'), 'WPos (G55)');
      expect(PositionReadout.workLabel(null), 'WPos');
      expect(PositionReadout.workLabel(''), 'WPos');
    });

    test('right-aligns a single value in the first axis column', () {
      final field = PositionReadout.field('Feed', '1200.0');

      expect(field, '        Feed    1200.0');
      expect(field.length, PositionReadout.legend().indexOf('X') + 1);
    });

    test('is as wide as its widest row', () {
      expect(PositionReadout.width, PositionReadout.legend().length);
    });

    test('bounds every work and machine row pair by its widest', () {
      final lines = PositionReadout.widest.split('\n');

      expect(lines, hasLength(2));
      expect(
        lines.map((line) => line.length),
        everyElement(PositionReadout.width),
      );
    });

    test('marks a position that is not known', () {
      expect(PositionReadout.unset('MPos'), '        MPos not set');
    });
  });
}
