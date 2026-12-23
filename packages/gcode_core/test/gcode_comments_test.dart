import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('GCodeComments.strip', () {
    test('removes a parenthesised comment and keeps the words after it', () {
      expect(GCodeComments.strip('G1 X1 (move) Y2'), 'G1 X1  Y2');
      expect(GCodeComments.strip('G1X1(move)Y2'), 'G1X1Y2');
    });

    test('removes a semicolon comment to the end of the line', () {
      expect(GCodeComments.strip('G0 X1 ; rapid (out)'), 'G0 X1');
    });

    test('reads a semicolon inside parentheses as part of that comment', () {
      expect(GCodeComments.strip('G0 X1 (a;b) Y2'), 'G0 X1  Y2');
    });

    test('removes every comment on the line', () {
      expect(GCodeComments.strip('(a) G0 (b) X1 (c)'), 'G0  X1');
    });

    test('removes an unclosed parenthesis to the end of the line', () {
      expect(GCodeComments.strip('G0 X1 (open'), 'G0 X1');
    });

    test('removes the message comments too', () {
      expect(GCodeComments.strip('(MSG, change tool)'), isEmpty);
      expect(GCodeComments.strip('M0 (PRINT, x=#<x>)'), 'M0');
    });

    test('leaves a line without comments as it is, trimmed', () {
      expect(GCodeComments.strip('  G1 X1 F100 '), 'G1 X1 F100');
    });
  });

  /// Every reader of program text takes its code from
  /// [GCodeComments.strip], so each finds what the sender sends.
  group('readers of program text', () {
    test('the parser reads a move that follows a comment on its line', () {
      final path = GCodeParser().parseString(
        '(rough) G0 Z-30\nG1 X10 (c) Y5\n/G0 X2\n',
      );

      expect(path.motionCommands.map((c) => c.lineNumber), [1, 2, 3]);
      expect(path.motionCommands[0].position.z, -30);
      expect(path.motionCommands[1].position.y, 5);
      expect(path.motionCommands[2].position.x, 2);
    });

    test('the parser skips code after a parenthesis left open', () {
      final path = GCodeParser().parseString('G0 X1 (open Z-30\n');

      expect(path.motionCommands.single.position.z, 0);
    });

    test('the modal tracker ignores words after a parenthesis left open', () {
      final tracker = GCodeModalStateTracker()..processLine('G0 X1 (then G91');

      expect(tracker.currentState.distanceMode, DistanceMode.absolute);
    });

    test('the implicit-state analysis finds no motion in a comment left '
        'open', () {
      final warnings = analyzeImplicitState([
        '(open G0 X1',
        'G21',
        'G1 X1 F100',
      ]);

      expect(warnings.map((w) => w.firstMotionLineIndex).toSet(), {2});
    });

    test('a display command takes its code from the stripped line', () {
      final command = GCodeCommand.parse('(rough) G0 Z-30 ; deep', 1);

      expect(command.parameters['Z'], -30);
      expect(command.comment, 'deep');
    });
  });

  group('GCodeComments.firstColumnInCode', () {
    bool nonAscii(int unit) => unit > 0x7F;

    int? column(String line) => GCodeComments.firstColumnInCode(line, nonAscii);

    test('is null when the characters appear only in comments', () {
      expect(column('G1 X1 (25°) Y2'), isNull);
      expect(column('G1 X1 ; Ø6 mm µm'), isNull);
      expect(column('G1 X1 (open µm'), isNull);
    });

    test('is the 0-based column of the first match in code', () {
      expect(column('G1 X1° (Ø)'), 5);
      expect(column('(a) G1 Xé'), 8);
    });

    test('is null when nothing matches', () {
      expect(column('G1 X1 (deg)'), isNull);
    });
  });
}
