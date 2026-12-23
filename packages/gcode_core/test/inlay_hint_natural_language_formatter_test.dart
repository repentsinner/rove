import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('NaturalLanguageAnnotationFormatter', () {
    late NaturalLanguageAnnotationFormatter formatter;

    setUp(() {
      formatter = const NaturalLanguageAnnotationFormatter();
    });

    group('explicit motion commands', () {
      test('G0 rapid move', () {
        final cmd = GCodeCommand.parse('G0 X10 Y20 Z5', 1);
        final result = formatter.format(cmd);
        expect(result, 'rapid move to X=10 Y=20 Z=5');
      });

      test('G1 linear feed with F', () {
        final cmd = GCodeCommand.parse('G1 X50 F1200', 1);
        final result = formatter.format(cmd);
        expect(result, 'linear feed to X=50 at F=1200');
      });

      test('G2 arc CW', () {
        final cmd = GCodeCommand.parse('G2 X10 Y10 I5 J0', 1);
        final result = formatter.format(cmd);
        expect(result, 'clockwise arc to X=10 Y=10 center I=5 J=0');
      });

      test('G3 arc CCW', () {
        final cmd = GCodeCommand.parse('G3 X10 Y10 I5 J0', 1);
        final result = formatter.format(cmd);
        expect(result, 'counter-clockwise arc to X=10 Y=10 center I=5 J=0');
      });
    });

    group('modal-aware annotations', () {
      test('implied command prefix for bare coordinates', () {
        final cmd = GCodeCommand.parse('X10 Y20', 1);
        const state = GCodeModalState(motionMode: MotionMode.linear);
        final result = formatter.format(cmd, modalState: state);
        expect(result, '(G1) linear feed to X=10 Y=20');
      });

      test('active feed rate for feed moves without F', () {
        final cmd = GCodeCommand.parse('G1 X50', 1);
        const state = GCodeModalState(
          motionMode: MotionMode.linear,
          feedRate: 1200.0,
        );
        final result = formatter.format(cmd, modalState: state);
        expect(result, 'linear feed to X=50 at F=1200');
      });

      test('explicit F overrides modal feed rate', () {
        final cmd = GCodeCommand.parse('G1 X50 F800', 1);
        const state = GCodeModalState(
          motionMode: MotionMode.linear,
          feedRate: 1200.0,
        );
        final result = formatter.format(cmd, modalState: state);
        expect(result, 'linear feed to X=50 at F=800');
      });

      test('no feed rate shown for rapid', () {
        final cmd = GCodeCommand.parse('G0 X50', 1);
        const state = GCodeModalState(feedRate: 1200.0);
        final result = formatter.format(cmd, modalState: state);
        expect(result, 'rapid move to X=50');
      });

      test('implied arc with feed rate', () {
        final cmd = GCodeCommand.parse('X10 Y10 I5 J0', 1);
        const state = GCodeModalState(
          motionMode: MotionMode.arcCW,
          feedRate: 300.0,
        );
        final result = formatter.format(cmd, modalState: state);
        expect(
          result,
          '(G2) clockwise arc to X=10 Y=10 center I=5 J=0 at F=300',
        );
      });
    });

    group('non-motion G-codes', () {
      test('G90 absolute distance', () {
        final cmd = GCodeCommand.parse('G90', 1);
        final result = formatter.format(cmd);
        expect(result, 'set absolute distance mode');
      });

      test('G91 incremental distance', () {
        final cmd = GCodeCommand.parse('G91', 1);
        final result = formatter.format(cmd);
        expect(result, 'set incremental distance mode');
      });

      test('G20 inches', () {
        final cmd = GCodeCommand.parse('G20', 1);
        final result = formatter.format(cmd);
        expect(result, 'set units to inches');
      });

      test('G21 millimeters', () {
        final cmd = GCodeCommand.parse('G21', 1);
        final result = formatter.format(cmd);
        expect(result, 'set units to millimeters');
      });

      test('G17 XY plane', () {
        final cmd = GCodeCommand.parse('G17', 1);
        final result = formatter.format(cmd);
        expect(result, 'select XY plane');
      });

      test('G18 XZ plane', () {
        final cmd = GCodeCommand.parse('G18', 1);
        final result = formatter.format(cmd);
        expect(result, 'select XZ plane');
      });

      test('G19 YZ plane', () {
        final cmd = GCodeCommand.parse('G19', 1);
        final result = formatter.format(cmd);
        expect(result, 'select YZ plane');
      });

      test('G28 home return', () {
        final cmd = GCodeCommand.parse('G28', 1);
        final result = formatter.format(cmd);
        expect(result, 'return to home position');
      });

      test('G28 with intermediate point', () {
        final cmd = GCodeCommand.parse('G28 X0 Y0', 1);
        final result = formatter.format(cmd);
        expect(result, 'return to home position via X=0 Y=0');
      });

      test('G30 home return 2', () {
        final cmd = GCodeCommand.parse('G30', 1);
        final result = formatter.format(cmd);
        expect(result, 'return to home position 2');
      });

      test('G53 machine coordinate move', () {
        final cmd = GCodeCommand.parse('G53 G0 X0 Y0', 1);
        final result = formatter.format(cmd);
        expect(result, 'machine coordinate move');
      });

      test('G93 inverse time feed', () {
        final cmd = GCodeCommand.parse('G93', 1);
        final result = formatter.format(cmd);
        expect(result, 'set inverse time feed rate mode');
      });

      test('G94 units per minute feed', () {
        final cmd = GCodeCommand.parse('G94', 1);
        final result = formatter.format(cmd);
        expect(result, 'set units per minute feed rate mode');
      });
    });

    group('M-codes', () {
      test('M3 spindle CW with speed', () {
        final cmd = GCodeCommand.parse('M3 S12000', 1);
        final result = formatter.format(cmd);
        expect(result, 'start spindle clockwise at 12,000 RPM');
      });

      test('M4 spindle CCW', () {
        final cmd = GCodeCommand.parse('M4 S8000', 1);
        final result = formatter.format(cmd);
        expect(result, 'start spindle counter-clockwise at 8,000 RPM');
      });

      test('M5 spindle off', () {
        final cmd = GCodeCommand.parse('M5', 1);
        final result = formatter.format(cmd);
        expect(result, 'stop spindle');
      });

      test('M0 pause', () {
        final cmd = GCodeCommand.parse('M0', 1);
        final result = formatter.format(cmd);
        expect(result, 'pause program');
      });

      test('M1 optional pause', () {
        final cmd = GCodeCommand.parse('M1', 1);
        final result = formatter.format(cmd);
        expect(result, 'optional pause');
      });

      test('M2 program end', () {
        final cmd = GCodeCommand.parse('M2', 1);
        final result = formatter.format(cmd);
        expect(result, 'end program');
      });

      test('M30 program end and rewind', () {
        final cmd = GCodeCommand.parse('M30', 1);
        final result = formatter.format(cmd);
        expect(result, 'end program');
      });

      test('M6 tool change', () {
        final cmd = GCodeCommand.parse('M6 T2', 1);
        final result = formatter.format(cmd);
        expect(result, 'tool change to tool 2');
      });

      test('M8 coolant flood', () {
        final cmd = GCodeCommand.parse('M8', 1);
        final result = formatter.format(cmd);
        expect(result, 'coolant flood on');
      });

      test('M9 coolant off', () {
        final cmd = GCodeCommand.parse('M9', 1);
        final result = formatter.format(cmd);
        expect(result, 'coolant off');
      });
    });

    group('non-executable lines', () {
      test('comment returns empty', () {
        final cmd = GCodeCommand.parse('; comment', 1);
        expect(formatter.format(cmd), '');
      });

      test('empty returns empty', () {
        final cmd = GCodeCommand.parse('', 1);
        expect(formatter.format(cmd), '');
      });
    });
  });
}
