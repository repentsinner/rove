import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:gcode-parser — GCodeCommand represents parsed G-code with position and type
  group('GCodeCommand Value Object', () {
    group('Construction', () {
      test('should create G-code command with required fields', () {
        final command = GCodeCommand.create(
          rawCommand: 'G0 X10 Y20',
          commandType: .rapid,
          lineNumber: 1,
        );

        expect(command.rawCommand, equals('G0 X10 Y20'));
        expect(command.commandType, equals(GCodeCommandType.rapid));
        expect(command.lineNumber, equals(1));
        expect(command.parameters, isEmpty);
        expect(command.comment, isNull);
      });

      test('should create G-code command with all fields', () {
        final parameters = {'X': 10.0, 'Y': 20.0, 'F': 1000.0};
        final command = GCodeCommand.create(
          rawCommand: 'G1 X10 Y20 F1000 ; Linear move',
          commandType: .linear,
          lineNumber: 5,
          parameters: parameters,
          comment: 'Linear move',
        );

        expect(command.rawCommand, equals('G1 X10 Y20 F1000 ; Linear move'));
        expect(command.commandType, equals(GCodeCommandType.linear));
        expect(command.lineNumber, equals(5));
        expect(command.parameters, equals(parameters));
        expect(command.comment, equals('Linear move'));
      });
    });

    group('Equality', () {
      test('should be equal when all properties match', () {
        final command1 = GCodeCommand.create(
          rawCommand: 'G0 X10 Y20',
          commandType: .rapid,
          lineNumber: 1,
        );

        final command2 = GCodeCommand.create(
          rawCommand: 'G0 X10 Y20',
          commandType: .rapid,
          lineNumber: 1,
        );

        expect(command1, equals(command2));
        expect(command1.hashCode, equals(command2.hashCode));
      });

      test('should not be equal when properties differ', () {
        final command1 = GCodeCommand.create(
          rawCommand: 'G0 X10 Y20',
          commandType: .rapid,
          lineNumber: 1,
        );

        final command2 = GCodeCommand.create(
          rawCommand: 'G1 X10 Y20',
          commandType: .linear,
          lineNumber: 1,
        );

        expect(command1, isNot(equals(command2)));
      });
    });

    group('Parsing', () {
      test('should parse rapid movement command', () {
        final command = GCodeCommand.parse('G0 X10.5 Y-20.3 Z5.0', 1);

        expect(command.rawCommand, equals('G0 X10.5 Y-20.3 Z5.0'));
        expect(command.commandType, equals(GCodeCommandType.rapid));
        expect(command.lineNumber, equals(1));
        expect(command.parameters['X'], equals(10.5));
        expect(command.parameters['Y'], equals(-20.3));
        expect(command.parameters['Z'], equals(5.0));
      });

      test('should parse linear movement command', () {
        final command = GCodeCommand.parse('G1 X10 Y20 F1000', 2);

        expect(command.commandType, equals(GCodeCommandType.linear));
        expect(command.parameters['X'], equals(10.0));
        expect(command.parameters['Y'], equals(20.0));
        expect(command.parameters['F'], equals(1000.0));
      });

      test('should parse clockwise arc command', () {
        final command = GCodeCommand.parse('G2 X10 Y10 I5 J0', 3);

        expect(command.commandType, equals(GCodeCommandType.arcClockwise));
        expect(command.parameters['X'], equals(10.0));
        expect(command.parameters['Y'], equals(10.0));
        expect(command.parameters['I'], equals(5.0));
        expect(command.parameters['J'], equals(0.0));
      });

      test('should parse counter-clockwise arc command', () {
        final command = GCodeCommand.parse('G3 X10 Y10 I5 J0', 4);

        expect(
          command.commandType,
          equals(GCodeCommandType.arcCounterClockwise),
        );
      });

      test('should parse M-code commands', () {
        final command = GCodeCommand.parse('M3 S1000', 5);

        expect(command.commandType, equals(GCodeCommandType.mCode));
        expect(command.parameters['S'], equals(1000.0));
      });

      test('should parse commands with comments', () {
        final command = GCodeCommand.parse(
          'G0 X10 Y20 ; Rapid move to position',
          6,
        );

        expect(command.commandType, equals(GCodeCommandType.rapid));
        expect(command.comment, equals('Rapid move to position'));
        expect(command.parameters['X'], equals(10.0));
        expect(command.parameters['Y'], equals(20.0));
      });

      test('should parse comment-only lines', () {
        final command = GCodeCommand.parse('; This is a comment', 7);

        expect(command.commandType, equals(GCodeCommandType.comment));
        expect(command.comment, equals('This is a comment'));
        expect(command.parameters, isEmpty);
      });

      test('should handle empty lines', () {
        final command = GCodeCommand.parse('', 8);

        expect(command.commandType, equals(GCodeCommandType.empty));
        expect(command.parameters, isEmpty);
        expect(command.comment, isNull);
      });

      test('should handle whitespace-only lines', () {
        final command = GCodeCommand.parse('   \t  ', 9);

        expect(command.commandType, equals(GCodeCommandType.empty));
      });

      test('should parse case-insensitive commands', () {
        final command = GCodeCommand.parse('g0 x10 y20', 10);

        expect(command.commandType, equals(GCodeCommandType.rapid));
        expect(command.parameters['X'], equals(10.0));
        expect(command.parameters['Y'], equals(20.0));
      });

      test('should handle malformed commands', () {
        final command = GCodeCommand.parse('INVALID COMMAND', 11);

        expect(command.commandType, equals(GCodeCommandType.unknown));
        expect(command.rawCommand, equals('INVALID COMMAND'));
      });
    });

    group('Validation', () {
      test('should validate line numbers are positive', () {
        expect(
          () => GCodeCommand.create(
            rawCommand: 'G0 X10',
            commandType: .rapid,
            lineNumber: 0,
          ),
          throwsArgumentError,
        );

        expect(
          () => GCodeCommand.create(
            rawCommand: 'G0 X10',
            commandType: .rapid,
            lineNumber: -1,
          ),
          throwsArgumentError,
        );
      });

      test('should validate raw command is not empty for non-empty types', () {
        expect(
          () => GCodeCommand.create(
            rawCommand: '',
            commandType: .rapid,
            lineNumber: 1,
          ),
          throwsArgumentError,
        );
      });

      test('should allow empty raw command for empty type', () {
        expect(
          () => GCodeCommand.create(
            rawCommand: '',
            commandType: .empty,
            lineNumber: 1,
          ),
          returnsNormally,
        );
      });
    });

    group('Business Logic', () {
      test('should identify movement commands', () {
        final rapidCommand = GCodeCommand.create(
          rawCommand: 'G0 X10',
          commandType: .rapid,
          lineNumber: 1,
        );

        final linearCommand = GCodeCommand.create(
          rawCommand: 'G1 X10',
          commandType: .linear,
          lineNumber: 2,
        );

        final arcCommand = GCodeCommand.create(
          rawCommand: 'G2 X10 Y10 I5',
          commandType: .arcClockwise,
          lineNumber: 3,
        );

        final mCodeCommand = GCodeCommand.create(
          rawCommand: 'M3',
          commandType: .mCode,
          lineNumber: 4,
        );

        expect(rapidCommand.isMovementCommand, isTrue);
        expect(linearCommand.isMovementCommand, isTrue);
        expect(arcCommand.isMovementCommand, isTrue);
        expect(mCodeCommand.isMovementCommand, isFalse);
      });

      test('should identify arc commands', () {
        final clockwiseArc = GCodeCommand.create(
          rawCommand: 'G2 X10 Y10 I5',
          commandType: .arcClockwise,
          lineNumber: 1,
        );

        final counterClockwiseArc = GCodeCommand.create(
          rawCommand: 'G3 X10 Y10 I5',
          commandType: .arcCounterClockwise,
          lineNumber: 2,
        );

        final linearCommand = GCodeCommand.create(
          rawCommand: 'G1 X10',
          commandType: .linear,
          lineNumber: 3,
        );

        expect(clockwiseArc.isArcCommand, isTrue);
        expect(counterClockwiseArc.isArcCommand, isTrue);
        expect(linearCommand.isArcCommand, isFalse);
      });

      test('should check if command has specific parameter', () {
        final command = GCodeCommand.create(
          rawCommand: 'G1 X10 Y20 F1000',
          commandType: .linear,
          lineNumber: 1,
          parameters: {'X': 10.0, 'Y': 20.0, 'F': 1000.0},
        );

        expect(command.hasParameter('X'), isTrue);
        expect(command.hasParameter('Y'), isTrue);
        expect(command.hasParameter('Z'), isFalse);
        expect(command.hasParameter('F'), isTrue);
      });

      test('should get parameter value with default', () {
        final command = GCodeCommand.create(
          rawCommand: 'G1 X10 Y20',
          commandType: .linear,
          lineNumber: 1,
          parameters: {'X': 10.0, 'Y': 20.0},
        );

        expect(command.getParameter('X'), equals(10.0));
        expect(command.getParameter('Y'), equals(20.0));
        expect(command.getParameter('Z'), isNull);
        expect(command.getParameter('Z', defaultValue: 0.0), equals(0.0));
      });
    });

    group('toString', () {
      test('should return raw command as string representation', () {
        final command = GCodeCommand.create(
          rawCommand: 'G0 X10 Y20 ; Rapid move',
          commandType: .rapid,
          lineNumber: 1,
        );

        expect(command.toString(), equals('G0 X10 Y20 ; Rapid move'));
      });
    });
  });

  group('GCodeCommandType', () {
    test('should have correct display names', () {
      expect(GCodeCommandType.rapid.displayName, equals('Rapid Move'));
      expect(GCodeCommandType.linear.displayName, equals('Linear Move'));
      expect(GCodeCommandType.arcClockwise.displayName, equals('Arc (CW)'));
      expect(
        GCodeCommandType.arcCounterClockwise.displayName,
        equals('Arc (CCW)'),
      );
      expect(GCodeCommandType.mCode.displayName, equals('M-Code'));
      expect(GCodeCommandType.comment.displayName, equals('Comment'));
      expect(GCodeCommandType.empty.displayName, equals('Empty'));
      expect(GCodeCommandType.unknown.displayName, equals('Unknown'));
    });
  });
}
