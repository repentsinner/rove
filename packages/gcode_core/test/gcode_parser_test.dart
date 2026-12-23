import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:gcode-parser — GCodeParser produces GCodePath with commands and bounding box
  group('GCodeParser', () {
    late GCodeParser parser;

    setUp(() {
      parser = GCodeParser();
    });

    group('String Parsing', () {
      test('should parse simple linear moves', () {
        // Arrange
        const gcode = '''
G90 G21
G0 X0.0 Y0.0 Z1.0
G1 X10.0 Y0.0 F1000
G1 X10.0 Y10.0
G1 X0.0 Y10.0
G1 X0.0 Y0.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        expect(result.motionCommands, isNotEmpty);
        expect(result.totalOperations, equals(result.motionCommands.length));

        // Check first move command (skip setup commands)
        final firstMove = result.motionCommands.firstWhere(
          (cmd) => cmd.type == .rapidMove,
        );
        expect(firstMove.position, vm.Vector3(0.0, 0.0, 1.0));

        // Check bounds calculation
        expect(result.bounds.minBounds.x, equals(0.0));
        expect(result.bounds.minBounds.y, equals(0.0));
        expect(result.bounds.maxBounds.x, equals(10.0));
        expect(result.bounds.maxBounds.y, equals(10.0));
      });

      test('should parse arc movements with I,J parameters', () {
        // Arrange
        const gcode = '''
G90 G21
G0 X0.0 Y0.0
G2 X10.0 Y5.0 I0.0 J5.0
G3 X5.0 Y10.0 I-5.0 J0.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        final clockwiseArc = result.motionCommands.firstWhere(
          (cmd) => cmd.type == .clockwiseArc,
        );
        expect(clockwiseArc.position, vm.Vector3(10.0, 5.0, 0.0));
        expect(clockwiseArc.center, vm.Vector3(0.0, 5.0, 0.0));

        final counterClockwiseArc = result.motionCommands.firstWhere(
          (cmd) => cmd.type == .counterClockwiseArc,
        );
        expect(counterClockwiseArc.position, vm.Vector3(5.0, 10.0, 0.0));
        expect(counterClockwiseArc.center, vm.Vector3(-5.0, 0.0, 0.0));
      });

      test('should handle feed rates correctly', () {
        // Arrange
        const gcode = '''
G1 X10.0 Y0.0 F1000
G1 X20.0 Y0.0 F500
G1 X30.0 Y0.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        expect(result.motionCommands[0].feedRate, equals(1000.0));
        expect(result.motionCommands[1].feedRate, equals(500.0));
        expect(
          result.motionCommands[2].feedRate,
          equals(500.0),
        ); // Should maintain previous feed rate
      });

      test('should skip comments and empty lines', () {
        // Arrange
        const gcode = '''
; This is a comment
G90 G21
(Another comment style)

G0 X0.0 Y0.0
; End comment
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        // Should only have actual movement commands, no comments
        expect(result.motionCommands, isNotEmpty);
        for (final command in result.motionCommands) {
          expect(
            command.type,
            isIn([
              GCodeParserCommandType.rapidMove,
              GCodeParserCommandType.linearMove,
              GCodeParserCommandType.clockwiseArc,
              GCodeParserCommandType.counterClockwiseArc,
            ]),
          );
        }
      });

      test('should handle incremental positioning', () {
        // Test different G-code formats
        const gcode = '''
G0 X5.0 Y5.0
G01 X10.0 Y10.0
G02 X15.0 Y15.0 I2.5 J0.0
G03 X20.0 Y20.0 I0.0 J2.5
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        expect(result.motionCommands.length, equals(4));
        expect(result.motionCommands[0].type, GCodeParserCommandType.rapidMove);
        expect(
          result.motionCommands[1].type,
          GCodeParserCommandType.linearMove,
        );
        expect(
          result.motionCommands[2].type,
          GCodeParserCommandType.clockwiseArc,
        );
        expect(
          result.motionCommands[3].type,
          GCodeParserCommandType.counterClockwiseArc,
        );
      });
    });

    group('Content Parsing', () {
      test('should parse multi-line G-code content', () {
        // Arrange
        const content = '''
; Test G-code file
G90 G21
G0 X0.0 Y0.0 Z1.0
G1 X10.0 Y0.0 F1000
G1 X10.0 Y10.0
        ''';

        // Act
        final result = parser.parseString(content);

        // Assert
        expect(result.motionCommands, isNotEmpty);
        expect(result.totalOperations, greaterThan(0));
        expect(result.bounds.minBounds, isNotNull);
        expect(result.bounds.maxBounds, isNotNull);
      });

      test('should return empty path for empty content', () {
        // Act
        final result = parser.parseString('');

        // Assert
        expect(result.motionCommands, isEmpty);
        expect(result.totalOperations, equals(0));
      });
    });

    group('Edge Cases', () {
      test('should handle empty G-code', () {
        // Arrange
        const gcode = '''
; Empty G-code file
; Just comments
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        expect(result.motionCommands, isEmpty);
        expect(result.totalOperations, equals(0));
      });

      test('should handle malformed G-code gracefully', () {
        // Arrange
        const gcode = '''
G90 G21
INVALID_COMMAND X10.0
G1 X10.0 Y10.0
BROKEN LINE
G1 X0.0 Y0.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Unknown words are skipped. The X word on the unknown line still
        // reads as a modal G0, so the toolpath errs toward the envelope
        // check flagging it; the controller's own check refuses the line.
        expect(result.motionCommands.map((c) => c.lineNumber), [2, 3, 5]);
        expect(
          result.motionCommands.first.type,
          GCodeParserCommandType.rapidMove,
        );
      });

      test('should handle missing coordinates', () {
        // Arrange
        const gcode = '''
G90 G21
G0 X10.0 Y10.0 Z1.0
G1 F1000
G1 X20.0
G1 Y20.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        expect(result.motionCommands, isNotEmpty);
        // Commands with missing coordinates should use current position
        final lastCommand = result.motionCommands.last;
        expect(
          lastCommand.position.x,
          equals(20.0),
        ); // Should maintain X from previous
        expect(lastCommand.position.y, equals(20.0));
      });

      test('should calculate bounds correctly for negative coordinates', () {
        // Arrange
        const gcode = '''
G90 G21
G0 X-10.0 Y-5.0 Z1.0
G1 X5.0 Y10.0
G1 X-5.0 Y-10.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        expect(result.bounds.minBounds.x, equals(-10.0));
        expect(result.bounds.minBounds.y, equals(-10.0));
        expect(result.bounds.maxBounds.x, equals(5.0));
        expect(result.bounds.maxBounds.y, equals(10.0));
      });
    });

    group('Complex Movements', () {
      test('should parse R-format arc commands', () {
        // Arrange
        const gcode = '''
G90 G21
G0 X0.0 Y0.0
G2 X10.0 Y0.0 R5.0
        ''';

        // Act
        final result = parser.parseString(gcode);

        // Assert
        final arcCommand = result.motionCommands.firstWhere(
          (cmd) => cmd.type == .clockwiseArc,
        );
        expect(arcCommand.radius, equals(5.0));
        expect(arcCommand.position, vm.Vector3(10.0, 0.0, 0.0));
      });
    });

    group('Spindle state tracking', () {
      test('tracks M3 spindle clockwise', () {
        final result = parser.parseString('M3 S1000\nG1 X10 F500');
        expect(result.motionCommands.length, 1); // Only G1 produces a command
        expect(result.motionCommands[0].spindleMode, SpindleMode.clockwise);
        expect(result.motionCommands[0].spindleSpeed, 1000.0);
      });

      test('tracks M4 spindle counter-clockwise', () {
        final result = parser.parseString('M4 S800\nG1 X10 F500');
        expect(result.motionCommands.length, 1);
        expect(
          result.motionCommands[0].spindleMode,
          SpindleMode.counterClockwise,
        );
        expect(result.motionCommands[0].spindleSpeed, 800.0);
      });

      test('tracks M5 spindle off', () {
        final result = parser.parseString('M3 S1000\nG1 X10 F500\nM5\nG0 X0');
        // Two movement commands: G1 and G0
        expect(result.motionCommands.length, 2);
        expect(result.motionCommands[0].spindleMode, SpindleMode.clockwise);
        expect(result.motionCommands[1].spindleMode, SpindleMode.off);
      });

      test('spindle state is modal across commands', () {
        final result = parser.parseString('M3 S1000\nG1 X10 F500\nG1 X20');
        expect(result.motionCommands.length, 2);
        expect(result.motionCommands[0].spindleMode, SpindleMode.clockwise);
        expect(result.motionCommands[1].spindleMode, SpindleMode.clockwise);
        expect(result.motionCommands[0].spindleSpeed, 1000.0);
        expect(result.motionCommands[1].spindleSpeed, 1000.0);
      });

      test('feedRate is propagated to commands', () {
        final result = parser.parseString('G1 X10 F1000\nG1 X20');
        expect(result.motionCommands[0].feedRate, 1000.0);
        expect(result.motionCommands[1].feedRate, 1000.0); // modal
      });

      test('S-word updates spindle speed independently', () {
        final result = parser.parseString(
          'M3 S500\nG1 X10 F500\nS1500\nG1 X20 F500',
        );
        expect(result.motionCommands.length, 2);
        expect(result.motionCommands[0].spindleSpeed, 500.0);
        expect(result.motionCommands[1].spindleSpeed, 1500.0);
      });

      test('M3 and S on same line as G-code movement', () {
        // M3 S1000 G1 X10 F500 - all on same line
        final result = parser.parseString('M3 S1000 G1 X10 F500');
        expect(result.motionCommands.length, 1);
        expect(result.motionCommands[0].spindleMode, SpindleMode.clockwise);
        expect(result.motionCommands[0].spindleSpeed, 1000.0);
      });

      test('default spindle state is off', () {
        final result = parser.parseString('G1 X10 F500');
        expect(result.motionCommands.length, 1);
        expect(result.motionCommands[0].spindleMode, SpindleMode.off);
        expect(result.motionCommands[0].spindleSpeed, 0.0);
      });
    });

    /// @spec §spec:work-envelope-protection — a line of axis words with no
    /// motion word moves in the modal motion mode, so it is a move the scene
    /// draws and the envelope check reads.
    group('Modal motion', () {
      test('bare axis lines continue the last motion word', () {
        final path = parser.parseString('G1 X0 Y0 F500\nX60\nY60');
        expect(path.motionCommands.map((c) => c.type), [
          GCodeParserCommandType.linearMove,
          GCodeParserCommandType.linearMove,
          GCodeParserCommandType.linearMove,
        ]);
        expect(path.motionCommands.map((c) => c.lineNumber), [1, 2, 3]);
        expect(path.motionCommands.map((c) => c.position), [
          vm.Vector3(0, 0, 0),
          vm.Vector3(60, 0, 0),
          vm.Vector3(60, 60, 0),
        ]);
        expect(path.motionCommands.map((c) => c.feedRate), [500, 500, 500]);
      });

      test('a program opening with bare axis words moves in G0', () {
        final path = parser.parseString('X10 Y5');
        expect(
          path.motionCommands.single.type,
          GCodeParserCommandType.rapidMove,
        );
        expect(path.motionCommands.single.position, vm.Vector3(10, 5, 0));
      });

      test('a G0 run continues as rapids', () {
        final path = parser.parseString('G1 X1\nG0 Z5\nX10\nY10');
        expect(path.motionCommands.map((c) => c.type), [
          GCodeParserCommandType.linearMove,
          GCodeParserCommandType.rapidMove,
          GCodeParserCommandType.rapidMove,
          GCodeParserCommandType.rapidMove,
        ]);
      });

      for (final (word, type) in [
        ('G2', GCodeParserCommandType.clockwiseArc),
        ('G3', GCodeParserCommandType.counterClockwiseArc),
      ]) {
        test('a modal $word continues as arcs with their own offsets', () {
          final path = parser.parseString(
            'G0 X0 Y0\n$word X10 Y0 I5 J0\nX0 Y0 I-5 J0',
          );
          final arcs = path.motionCommands.skip(1).toList();
          expect(arcs.map((c) => c.type), [type, type]);
          expect(arcs.last.position, vm.Vector3(0, 0, 0));
          expect(arcs.last.center, vm.Vector3(-5, 0, 0));
        });
      }

      test('a mode word alone on a line moves nothing', () {
        final path = parser.parseString('G1 X1\nG1\nF200\nM3 S1000');
        expect(path.motionCommands, hasLength(1));
      });

      // grblHAL refuses axis words while G80 is active
      // (Status_GcodeAxisWordsExist), so the tool stays where it was.
      test('bare axis words after G80 make no move', () {
        final path = parser.parseString('G1 X5\nG80\nX20\nG1 Y1');
        expect(path.motionCommands.map((c) => c.position), [
          vm.Vector3(5, 0, 0),
          vm.Vector3(5, 1, 0),
        ]);
      });

      test('a motion word after G80 restores modal motion', () {
        final path = parser.parseString('G80\nG1 X5\nX6');
        expect(path.motionCommands.map((c) => c.position.x), [5, 6]);
      });

      for (final word in ['G10 L20 P1', 'G43.1', 'G92']) {
        test('axis words on a $word line are not a modal move', () {
          final path = parser.parseString('G1 X5\n$word X0');
          expect(path.motionCommands, hasLength(1));
        });
      }

      test('a probe leaves no modal motion for bare axis words', () {
        final path = parser.parseString('G1 X1\nG38.2 Z-10 F100\nZ-5');
        expect(path.motionCommands, hasLength(1));
      });
    });

    /// @spec §spec:work-envelope-protection — positions are resolved through
    /// the distance mode and the units, so every consumer of the path reads
    /// where the tool goes, in millimetres.
    group('Distance mode and units', () {
      List<vm.Vector3> positions(GCodePath path) =>
          path.motionCommands.map((c) => c.position).toList();

      test('G91 adds each word to the position before it', () {
        final path = parser.parseString(
          'G21\nG91\nG1 X-5 F600\nG1 Y-5\nG1 X5\nG1 Y5\nG90',
        );
        expect(positions(path), [
          vm.Vector3(-5, 0, 0),
          vm.Vector3(-5, -5, 0),
          vm.Vector3(0, -5, 0),
          vm.Vector3(0, 0, 0),
        ]);
      });

      test('G90 after G91 reads the words as positions again', () {
        final path = parser.parseString(
          'G91\nG1 X-10 Y3\nG1 X-10\nG90\nG1 X-4\nG1 Y1',
        );
        expect(positions(path), [
          vm.Vector3(-10, 3, 0),
          vm.Vector3(-20, 3, 0),
          vm.Vector3(-4, 3, 0),
          vm.Vector3(-4, 1, 0),
        ]);
      });

      test('the distance mode on a motion line governs its own words', () {
        final path = parser.parseString('G1 X10\nG91 G1 X10\nG90 G1 X5');
        expect(positions(path), [
          vm.Vector3(10, 0, 0),
          vm.Vector3(20, 0, 0),
          vm.Vector3(5, 0, 0),
        ]);
      });

      test('G20 words are inches, resolved to millimetres', () {
        final path = parser.parseString('G20 G90\nG1 X1 Y-2 Z0.5');
        expect(positions(path).single, vm.Vector3(25.4, -50.8, 12.7));
      });

      test('G20 with G91 accumulates inches in millimetres', () {
        final path = parser.parseString('G20 G91\nG1 X1\nG1 X1\nG21\nG1 X1');
        expect(positions(path), [
          vm.Vector3(25.4, 0, 0),
          vm.Vector3(50.8, 0, 0),
          vm.Vector3(51.8, 0, 0),
        ]);
      });

      test('G20 scales arc centre offsets and radii', () {
        final path = parser.parseString(
          'G20 G90\nG2 X1 Y0 I0.5 J0\nG2 X2 Y0 R0.5',
        );
        expect(path.motionCommands[0].center, vm.Vector3(12.7, 0, 0));
        expect(path.motionCommands[1].radius, closeTo(12.7, 1e-9));
      });

      test('a G28 intermediate point under G91 is relative to the tool', () {
        final path = parser.parseString('G1 X3 Z-10\nG91 G28 Z5');
        final home = path.pointsOfInterest.single;
        expect(home.position, Point.xyz(3, 0, -10));
        expect(home.intermediatePoint, Point.xyz(3, 0, -5));
      });

      test('the path bounds hold the resolved positions', () {
        final path = parser.parseString('G91\nG1 X10\nG1 X10\nG1 X-30');
        expect(path.bounds.minBounds.x, -10);
        expect(path.bounds.maxBounds.x, 20);
      });

      // Every pairing of a start mode with a program that sets no mode, or
      // sets one before its first move: the program's own word wins.
      for (final startDistance in DistanceMode.values) {
        for (final startUnits in UnitMode.values) {
          final label = '${startDistance.name}/${startUnits.name}';

          test('a program with no mode words starts in $label', () {
            final path = GCodeParser(
              startDistanceMode: startDistance,
              startUnits: startUnits,
            ).parseString('G1 X2\nG1 X2');
            final scale = startUnits == .inches ? 25.4 : 1.0;
            final second = startDistance == .incremental ? 4.0 : 2.0;
            expect(positions(path).map((p) => p.x), [
              closeTo(2 * scale, 1e-9),
              closeTo(second * scale, 1e-9),
            ]);
          });

          test('the program\'s own G90 G21 overrides a $label start', () {
            final path = GCodeParser(
              startDistanceMode: startDistance,
              startUnits: startUnits,
            ).parseString('G90 G21\nG1 X2\nG1 X2');
            expect(positions(path).map((p) => p.x), [2, 2]);
          });
        }
      }
    });

    /// @spec §spec:work-envelope-protection — words are read as grblHAL
    /// reads them, and a position the program cannot know is marked so no
    /// check trusts it.
    group('Words and frames', () {
      List<vm.Vector3> positions(GCodePath path) =>
          path.motionCommands.map((c) => c.position).toList();

      for (final line in ['G0X1Y2', 'G0\tX1\tY2', 'G0 X 1 Y 2', 'g0 x1 y2']) {
        test('reads "${line.replaceAll('\t', r'\t')}" as G0 X1 Y2', () {
          final path = parser.parseString(line);
          expect(
            path.motionCommands.single.type,
            GCodeParserCommandType.rapidMove,
          );
          expect(positions(path), [vm.Vector3(1, 2, 0)]);
        });
      }

      test('reads G01 and G1.0 as G1', () {
        final path = parser.parseString('G01 X1\nG1.0 X2');
        expect(path.motionCommands.map((c) => c.type), [
          GCodeParserCommandType.linearMove,
          GCodeParserCommandType.linearMove,
        ]);
      });

      test('scales F under G20 to millimetres per minute', () {
        final path = parser.parseString('G20\nG1 X1 F10\nG21\nG1 X2 F10');
        expect(path.motionCommands.map((c) => c.feedRate), [
          closeTo(254, 1e-9),
          10,
        ]);
      });

      for (final word in ['G43.1 Z-5', 'G10 L2 P1 X5', 'G10 L20 P1 X5']) {
        test('$word leaves the tool where it was', () {
          final path = parser.parseString('G1 X1 Z1\n$word\nG91 G1 X1');
          expect(positions(path).last, vm.Vector3(2, 0, 1));
          expect(path.motionCommands.last.unknownAxes, isEmpty);
        });
      }

      test('a probe leaves its axes unknown until a G90 word names them', () {
        final path = parser.parseString(
          'G1 X1 Z1\nG38.2 Z-10 F100\nG91 G0 Z2\nG0 X1\nG90 G0 Z5',
        );
        final [lift, step, settle] = path.motionCommands.skip(1).toList();
        expect(lift.unknownAxes, {Axis.z});
        expect(step.unknownAxes, {Axis.z});
        expect(step.position.x, 2);
        expect(settle.unknownAxes, isEmpty);
        expect(settle.position.z, 5);
      });

      test('G53 words are machine coordinates for that line only', () {
        final path = parser.parseString('G1 X1 Y1\nG53 G0 Z-5\nG0 X3');
        final [_, park, next] = path.motionCommands;
        expect(park.machineAxes, {Axis.z});
        expect(park.position.z, -5);
        expect(park.position.x, 1);
        expect(next.machineAxes, {Axis.z});
        expect(next.position, vm.Vector3(3, 1, -5));
      });

      test('a G91 move after G53 stays in machine coordinates', () {
        final path = parser.parseString('G53 G0 Z-5\nG91 G0 Z-1');
        expect(path.motionCommands.last.machineAxes, {Axis.z});
        expect(path.motionCommands.last.position.z, -6);
      });

      test('G53 with an arc makes no move, as grblHAL refuses it', () {
        final path = parser.parseString('G1 X1\nG53 G2 X5 I1');
        expect(path.motionCommands, hasLength(1));
      });

      for (final code in ['G28', 'G30']) {
        test('$code makes the leg to its intermediate point', () {
          final path = parser.parseString('G1 X1 Z1\n$code Z5\nG91 G1 X1');
          final [_, leg, after] = path.motionCommands;
          expect(leg.type, GCodeParserCommandType.rapidMove);
          expect(leg.position, vm.Vector3(1, 0, 5));
          expect(leg.unknownAxes, isEmpty);
          expect(after.unknownAxes, {Axis.x, Axis.y, Axis.z});
        });

        test('$code with no axis words goes to its stored point', () {
          final path = parser.parseString('G1 X1\n$code\nG90 G1 X2');
          expect(path.motionCommands, hasLength(2));
          expect(path.motionCommands.last.unknownAxes, {Axis.y, Axis.z});
        });
      }

      test('the bounds hold only work-coordinate positions', () {
        final path = parser.parseString('G1 X1 Z1\nG53 G0 Z-90\nG0 X4');
        expect(path.bounds.minBounds.z, 1);
        expect(path.bounds.maxBounds.x, 4);
      });
    });

    /// @spec §spec:pre-run-validation — each axis position is held in the
    /// frame the start-position table names.
    group('Start-relative frame', () {
      Set<Axis> startRelative(GCodePath path) =>
          path.motionCommands.last.startRelativeAxes;

      test('a point of interest holds the frames of the position it marks', () {
        final path = parser.parseString('G91 G0 X10\nM0\nG90 G0 X1\nM1\n');
        final [pause, optionalPause] = path.pointsOfInterest;

        expect(pause.frames, {
          Axis.x: AxisFrame.startRelative,
          Axis.y: AxisFrame.startRelative,
          Axis.z: AxisFrame.startRelative,
        });
        expect(optionalPause.frames, {
          Axis.y: AxisFrame.startRelative,
          Axis.z: AxisFrame.startRelative,
        });
      });

      test('a home return holds the frames of its intermediate point', () {
        final path = parser.parseString('G91 G0 X10\nG90 G28 Z5\n');
        final home = path.pointsOfInterest.single;

        expect(home.frames[Axis.z], AxisFrame.startRelative);
        expect(home.intermediateFrames, {
          Axis.x: AxisFrame.startRelative,
          Axis.y: AxisFrame.startRelative,
        });
      });

      test('an axis no word has named is start-relative', () {
        final path = parser.parseString('G91 G0 X10');
        expect(startRelative(path), {Axis.x, Axis.y, Axis.z});
        expect(path.motionCommands.single.position, vm.Vector3(10, 0, 0));
        expect(
          path.motionCommands.single.frameOf(Axis.x),
          AxisFrame.startRelative,
        );
        expect(path.motionCommands.single.inWorkCoordinates, isFalse);
      });

      test('an incremental move from the start depends on the start', () {
        expect(parser.parseString('G91 G0 X10').dependsOnStartPosition, isTrue);
      });

      test('an incremental start mode makes bare words start-relative', () {
        final path = GCodeParser(
          startDistanceMode: .incremental,
        ).parseString('G0 X5\nG0 X5');
        expect(path.motionCommands.last.position.x, 10);
        expect(startRelative(path), contains(Axis.x));
        expect(path.dependsOnStartPosition, isTrue);
      });

      test('an absolute word moves the axis to work coordinates', () {
        final path = parser.parseString('G91 G0 X10\nG90 G0 X5\nG91 G0 X1');
        final last = path.motionCommands.last;
        expect(last.frameOf(Axis.x), AxisFrame.work);
        expect(last.frameOf(Axis.y), AxisFrame.startRelative);
        expect(last.position.x, 6);
      });

      test('a G53 word moves the axis to machine coordinates', () {
        final path = parser.parseString('G91 G0 Z5\nG53 G0 Z-1');
        expect(path.motionCommands.last.frameOf(Axis.z), AxisFrame.machine);
        expect(
          path.motionCommands.last.frameOf(Axis.x),
          AxisFrame.startRelative,
        );
      });

      for (final code in ['G28', 'G30']) {
        test('$code leaves every axis unknown', () {
          final path = parser.parseString('G91 G0 X1\n$code\nG0 X1');
          expect(path.motionCommands.last.frameOf(Axis.y), AxisFrame.unknown);
        });
      }

      test('a probe leaves its axis unknown', () {
        final path = parser.parseString('G38.2 Z-10 F100\nG91 G0 Z1');
        expect(path.motionCommands.last.frameOf(Axis.z), AxisFrame.unknown);
        expect(
          path.motionCommands.last.frameOf(Axis.x),
          AxisFrame.startRelative,
        );
        expect(path.dependsOnStartPosition, isFalse);
      });

      test('an all-absolute program does not depend on the start', () {
        final path = parser.parseString('G90 G0 X1 Y2\nG1 Z-1 F100\nG1 X5');
        expect(path.dependsOnStartPosition, isFalse);
        // Z holds the start until the program names it.
        expect(
          path.motionCommands.first.frameOf(Axis.z),
          AxisFrame.startRelative,
        );
      });

      test('an incremental move from a work position does not depend on '
          'the start', () {
        final path = parser.parseString('G0 X1 Y1 Z1\nG91 G1 X5 F100');
        expect(path.dependsOnStartPosition, isFalse);
      });

      test('an incremental move from a machine position does not depend on '
          'the start', () {
        final path = parser.parseString('G53 G0 Z-1\nG91 G0 Z-1');
        expect(path.dependsOnStartPosition, isFalse);
      });

      test('a zero incremental word leaves the axis at the start', () {
        // The common post-processor preamble: the intermediate point is the
        // start itself, so no start is needed to place it.
        final path = parser.parseString('G91 G28 Z0\nG90 G0 X1 Y1 Z1');
        expect(path.dependsOnStartPosition, isFalse);
      });

      test('the frame bounds hold each frame\'s range per axis', () {
        final path = parser.parseString(
          'G91 G0 X10\nG0 X-4\nG90 G0 Y5\nG53 G0 Z-2',
        );
        final start = path.frameBounds[AxisFrame.startRelative]!;
        expect(start[Axis.x], (min: 6.0, max: 10.0));
        expect(start[Axis.y], (min: 0.0, max: 0.0));
        expect(path.frameBounds[AxisFrame.work]![Axis.y], (min: 5.0, max: 5.0));
        expect(path.frameBounds[AxisFrame.work]![Axis.x], isNull);
        expect(path.frameBounds[AxisFrame.machine]![Axis.z], (
          min: -2.0,
          max: -2.0,
        ));
      });
    });
  });
}
