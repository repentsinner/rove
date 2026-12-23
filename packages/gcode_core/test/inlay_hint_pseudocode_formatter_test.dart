import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('PseudocodeAnnotationFormatter', () {
    late PseudocodeAnnotationFormatter formatter;

    setUp(() {
      formatter = const PseudocodeAnnotationFormatter();
    });

    group('explicit motion commands', () {
      test('G0 with coordinates', () {
        final cmd = GCodeCommand.parse('G0 X10 Y20 Z5', 1);
        final result = formatter.format(cmd);
        expect(result, 'rapid(X=10, Y=20, Z=5)');
      });

      test('G1 with feed rate', () {
        final cmd = GCodeCommand.parse('G1 X50 F1200', 1);
        final result = formatter.format(cmd);
        expect(result, 'linear(X=50, F=1200)');
      });

      test('G2 arc with I/J', () {
        final cmd = GCodeCommand.parse('G2 X10 Y10 I5 J0', 1);
        final result = formatter.format(cmd);
        expect(result, 'arc_cw(X=10, Y=10, I=5, J=0)');
      });

      test('G3 arc', () {
        final cmd = GCodeCommand.parse('G3 X10 Y10 I5 J0', 1);
        final result = formatter.format(cmd);
        expect(result, 'arc_ccw(X=10, Y=10, I=5, J=0)');
      });
    });

    group('modal-aware with GCodeModalState', () {
      test('implied command prefix for bare coordinates', () {
        final cmd = GCodeCommand.parse('X10 Y20', 1);
        const state = GCodeModalState(motionMode: MotionMode.linear);
        final result = formatter.format(cmd, modalState: state);
        expect(result, '(G1) linear(X=10, Y=20)');
      });

      test('active feed rate suffix for feed moves without F', () {
        final cmd = GCodeCommand.parse('G1 X50', 1);
        const state = GCodeModalState(
          motionMode: MotionMode.linear,
          feedRate: 1200.0,
        );
        final result = formatter.format(cmd, modalState: state);
        expect(result, 'linear(X=50) [F=1200]');
      });

      test('no feed rate suffix when F is explicit', () {
        final cmd = GCodeCommand.parse('G1 X50 F1200', 1);
        const state = GCodeModalState(
          motionMode: MotionMode.linear,
          feedRate: 800.0,
        );
        final result = formatter.format(cmd, modalState: state);
        // F is explicit on the line, no suffix needed
        expect(result, 'linear(X=50, F=1200)');
      });

      test('no feed rate suffix for rapid moves', () {
        final cmd = GCodeCommand.parse('G0 X50', 1);
        const state = GCodeModalState(feedRate: 1200.0);
        final result = formatter.format(cmd, modalState: state);
        expect(result, 'rapid(X=50)');
      });

      test('implied G1 with active feed rate', () {
        final cmd = GCodeCommand.parse('X10 Y20', 1);
        const state = GCodeModalState(
          motionMode: MotionMode.linear,
          feedRate: 500.0,
        );
        final result = formatter.format(cmd, modalState: state);
        expect(result, '(G1) linear(X=10, Y=20) [F=500]');
      });
    });

    group('non-motion G-codes', () {
      test('G90 absolute distance', () {
        final cmd = GCodeCommand.parse('G90', 1);
        final result = formatter.format(cmd);
        expect(result, 'absolute_mode');
      });

      test('G91 incremental distance', () {
        final cmd = GCodeCommand.parse('G91', 1);
        final result = formatter.format(cmd);
        expect(result, 'incremental_mode');
      });

      test('G20 inches', () {
        final cmd = GCodeCommand.parse('G20', 1);
        final result = formatter.format(cmd);
        expect(result, 'units_inch');
      });

      test('G21 millimeters', () {
        final cmd = GCodeCommand.parse('G21', 1);
        final result = formatter.format(cmd);
        expect(result, 'units_mm');
      });

      test('G17 XY plane', () {
        final cmd = GCodeCommand.parse('G17', 1);
        final result = formatter.format(cmd);
        expect(result, 'plane_xy');
      });

      test('G28 home return', () {
        final cmd = GCodeCommand.parse('G28', 1);
        final result = formatter.format(cmd);
        expect(result, 'home');
      });

      test('G28 with intermediate point', () {
        final cmd = GCodeCommand.parse('G28 X0 Y0', 1);
        final result = formatter.format(cmd);
        expect(result, 'home(X=0, Y=0)');
      });

      test('G93 inverse time', () {
        final cmd = GCodeCommand.parse('G93', 1);
        final result = formatter.format(cmd);
        expect(result, 'feed_inverse_time');
      });

      test('G94 units per minute', () {
        final cmd = GCodeCommand.parse('G94', 1);
        final result = formatter.format(cmd);
        expect(result, 'feed_units_per_min');
      });
    });

    group('M-codes', () {
      test('M3 spindle CW', () {
        final cmd = GCodeCommand.parse('M3 S12000', 1);
        final result = formatter.format(cmd);
        expect(result, 'spindle_cw(S=12000)');
      });

      test('M5 spindle off', () {
        final cmd = GCodeCommand.parse('M5', 1);
        final result = formatter.format(cmd);
        expect(result, 'spindle_off');
      });

      test('M0 pause', () {
        final cmd = GCodeCommand.parse('M0', 1);
        final result = formatter.format(cmd);
        expect(result, 'program_pause');
      });

      test('M30 end', () {
        final cmd = GCodeCommand.parse('M30', 1);
        final result = formatter.format(cmd);
        expect(result, 'program_end');
      });
    });

    group('non-executable lines', () {
      test('comment returns empty', () {
        final cmd = GCodeCommand.parse('; comment', 1);
        final result = formatter.format(cmd);
        expect(result, '');
      });

      test('empty returns empty', () {
        final cmd = GCodeCommand.parse('', 1);
        final result = formatter.format(cmd);
        expect(result, '');
      });
    });

    group('backward compatibility (null state)', () {
      test('null state produces literal-only annotation', () {
        final cmd = GCodeCommand.parse('G1 X50 F1200', 1);
        final result = formatter.format(cmd);
        expect(result, 'linear(X=50, F=1200)');
      });

      test('bare coordinates with null state are unknown', () {
        final cmd = GCodeCommand.parse('X10 Y20', 1);
        final result = formatter.format(cmd);
        // Without modal state, unknown command
        expect(result, 'X10 Y20');
      });
    });
  });
}
