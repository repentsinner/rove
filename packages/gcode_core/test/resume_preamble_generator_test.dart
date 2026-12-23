import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('generateResumePreamble', () {
    test('emits all power-on defaults for default state', () {
      const state = GCodeModalState();
      final preamble = generateResumePreamble(state);

      // Should emit every modal group at its default value to guard
      // against controller state drift (§spec:implicit-state-analysis).
      expect(preamble, contains('G90'));
      expect(preamble, contains('G21'));
      expect(preamble, contains('G17'));
      expect(preamble, contains('G94'));
      expect(preamble, contains('G54'));
      expect(preamble, contains('F0'));
      expect(preamble, contains('S0'));
      expect(preamble, contains('T0'));
      // Spindle off and coolant off: no M3/M4/M7/M8 emitted
      expect(preamble.where((c) => c.startsWith('M')), isEmpty);
      // No position move at origin
      expect(preamble.where((c) => c.startsWith('G0')), isEmpty);
    });

    test('emits modal values from snapshot', () {
      const state = GCodeModalState(
        distanceMode: DistanceMode.incremental,
        units: UnitMode.inches,
        planeSelect: PlaneSelect.xz,
        feedRateMode: FeedRateMode.inverseTime,
        wcs: GCodeWCS.g56,
        feedRate: 1500,
        spindleSpeed: 24000,
        toolNumber: 3,
      );
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('G91'));
      expect(preamble, contains('G20'));
      expect(preamble, contains('G18'));
      expect(preamble, contains('G93'));
      expect(preamble, contains('G56'));
      expect(preamble, contains('F1500'));
      expect(preamble, contains('S24000'));
      expect(preamble, contains('T3'));
    });

    test('emits spindle start when spindle is on', () {
      const state = GCodeModalState(spindleMode: SpindleMode.clockwise);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('M3'));
    });

    test('emits M4 for counter-clockwise spindle', () {
      const state = GCodeModalState(spindleMode: SpindleMode.counterClockwise);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('M4'));
    });

    test('does not emit spindle command when off', () {
      const state = GCodeModalState();
      final preamble = generateResumePreamble(state);

      expect(preamble.where((c) => c == 'M3' || c == 'M4'), isEmpty);
    });

    test('emits coolant commands when active', () {
      const state = GCodeModalState(coolantMode: CoolantMode.mist);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('M7'));
    });

    test('emits M8 for flood coolant', () {
      const state = GCodeModalState(coolantMode: CoolantMode.flood);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('M8'));
    });

    test('does not emit coolant command when off', () {
      const state = GCodeModalState();
      final preamble = generateResumePreamble(state);

      expect(preamble.where((c) => c == 'M7' || c == 'M8'), isEmpty);
    });

    test('emits XY rapid then Z rapid for non-origin position', () {
      const state = GCodeModalState(x: 100, y: 50, z: -5);
      final preamble = generateResumePreamble(state);

      final xyIndex = preamble.indexWhere(
        (c) => c.contains('X') && c.contains('Y'),
      );
      final zIndex = preamble.indexWhere(
        (c) => c.startsWith('G0') && c.contains('Z'),
      );

      expect(xyIndex, isNonNegative);
      expect(zIndex, isNonNegative);
      expect(xyIndex, lessThan(zIndex), reason: 'XY must come before Z');
      expect(preamble[xyIndex], 'G0 X100 Y50');
      expect(preamble[zIndex], 'G0 Z-5');
    });

    test('omits position moves when at origin', () {
      const state = GCodeModalState();
      final preamble = generateResumePreamble(state);

      expect(preamble.where((c) => c.startsWith('G0')), isEmpty);
    });

    test('omits position moves when currentPosition matches snapshot', () {
      const state = GCodeModalState(x: 100, y: 50, z: -5);
      final preamble = generateResumePreamble(
        state,
        currentPosition: (x: 100, y: 50, z: -5),
      );

      expect(preamble.where((c) => c.startsWith('G0')), isEmpty);
    });

    test('emits position moves when currentPosition differs', () {
      const state = GCodeModalState(x: 100, y: 50, z: -5);
      final preamble = generateResumePreamble(
        state,
        currentPosition: (x: 0, y: 0, z: 0),
      );

      expect(preamble.where((c) => c.startsWith('G0')), hasLength(2));
    });

    test('ordering: modals, F/S, T, spindle, coolant, position', () {
      const state = GCodeModalState(
        feedRate: 1000,
        spindleSpeed: 18000,
        toolNumber: 2,
        spindleMode: SpindleMode.clockwise,
        coolantMode: CoolantMode.flood,
        x: 50,
        y: 25,
        z: -3,
      );
      final preamble = generateResumePreamble(state);

      // Find indices for ordering verification
      final g90Idx = preamble.indexOf('G90');
      final fIdx = preamble.indexWhere((c) => c.startsWith('F'));
      final sIdx = preamble.indexWhere((c) => c.startsWith('S'));
      final tIdx = preamble.indexWhere((c) => c.startsWith('T'));
      final m3Idx = preamble.indexOf('M3');
      final m8Idx = preamble.indexOf('M8');
      final xyIdx = preamble.indexWhere(
        (c) => c.contains('X') && c.contains('Y'),
      );

      // Modal groups before F/S
      expect(g90Idx, lessThan(fIdx));
      // F/S before T
      expect(sIdx, lessThan(tIdx));
      // T before spindle
      expect(tIdx, lessThan(m3Idx));
      // Spindle before coolant
      expect(m3Idx, lessThan(m8Idx));
      // Coolant before position
      expect(m8Idx, lessThan(xyIdx));
    });

    test('formats feed rate without unnecessary decimals', () {
      const state = GCodeModalState(feedRate: 1500);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('F1500'));
      expect(preamble.where((c) => c.contains('F1500.0')), isEmpty);
    });

    test('formats feed rate with decimals when needed', () {
      const state = GCodeModalState(feedRate: 1500.5);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('F1500.5'));
    });

    test('formats coordinates without unnecessary decimals', () {
      const state = GCodeModalState(x: 100, y: 50, z: -5);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('G0 X100 Y50'));
      expect(preamble, contains('G0 Z-5'));
    });

    test('formats coordinates with decimals when needed', () {
      const state = GCodeModalState(x: 100.123, y: 50.5, z: -5.75);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('G0 X100.123 Y50.5'));
      expect(preamble, contains('G0 Z-5.75'));
    });

    test('emits only Z move when XY at origin but Z differs', () {
      const state = GCodeModalState(z: -10);
      final preamble = generateResumePreamble(state);

      // No XY move needed
      expect(
        preamble.where((c) => c.contains('X') && c.contains('Y')),
        isEmpty,
      );
      expect(preamble, contains('G0 Z-10'));
    });

    test('emits only XY move when Z at zero', () {
      const state = GCodeModalState(x: 50, y: 25);
      final preamble = generateResumePreamble(state);

      expect(preamble, contains('G0 X50 Y25'));
      // No Z move needed
      expect(
        preamble.where(
          (c) => c.startsWith('G0') && c.contains('Z') && !c.contains('X'),
        ),
        isEmpty,
      );
    });
  });
}
