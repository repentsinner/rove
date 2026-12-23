import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('GCodeCommandType expansion', () {
    group('parsing non-motion G-codes', () {
      test('G90 parses as absoluteDistance', () {
        final cmd = GCodeCommand.parse('G90', 1);
        expect(cmd.commandType, GCodeCommandType.absoluteDistance);
      });

      test('G91 parses as incrementalDistance', () {
        final cmd = GCodeCommand.parse('G91', 1);
        expect(cmd.commandType, GCodeCommandType.incrementalDistance);
      });

      test('G20 parses as inches', () {
        final cmd = GCodeCommand.parse('G20', 1);
        expect(cmd.commandType, GCodeCommandType.inches);
      });

      test('G21 parses as millimeters', () {
        final cmd = GCodeCommand.parse('G21', 1);
        expect(cmd.commandType, GCodeCommandType.millimeters);
      });

      test('G17 parses as planeXY', () {
        final cmd = GCodeCommand.parse('G17', 1);
        expect(cmd.commandType, GCodeCommandType.planeXY);
      });

      test('G18 parses as planeXZ', () {
        final cmd = GCodeCommand.parse('G18', 1);
        expect(cmd.commandType, GCodeCommandType.planeXZ);
      });

      test('G19 parses as planeYZ', () {
        final cmd = GCodeCommand.parse('G19', 1);
        expect(cmd.commandType, GCodeCommandType.planeYZ);
      });

      test('G28 parses as homeReturn', () {
        final cmd = GCodeCommand.parse('G28', 1);
        expect(cmd.commandType, GCodeCommandType.homeReturn);
      });

      test('G28 with coordinates parses parameters', () {
        final cmd = GCodeCommand.parse('G28 X0 Y0', 1);
        expect(cmd.commandType, GCodeCommandType.homeReturn);
        expect(cmd.parameters['X'], 0.0);
        expect(cmd.parameters['Y'], 0.0);
      });

      test('G30 parses as homeReturn2', () {
        final cmd = GCodeCommand.parse('G30', 1);
        expect(cmd.commandType, GCodeCommandType.homeReturn2);
      });

      test('G53 parses as machineCoordinateMove', () {
        final cmd = GCodeCommand.parse('G53 G0 X0 Y0', 1);
        expect(cmd.commandType, GCodeCommandType.machineCoordinateMove);
      });

      test('G93 parses as inverseTimeFeedRate', () {
        final cmd = GCodeCommand.parse('G93', 1);
        expect(cmd.commandType, GCodeCommandType.inverseTimeFeedRate);
      });

      test('G94 parses as unitsPerMinuteFeedRate', () {
        final cmd = GCodeCommand.parse('G94', 1);
        expect(cmd.commandType, GCodeCommandType.unitsPerMinuteFeedRate);
      });

      test('case insensitive parsing', () {
        final cmd = GCodeCommand.parse('g90', 1);
        expect(cmd.commandType, GCodeCommandType.absoluteDistance);
      });
    });

    group('familiarity tiers', () {
      test('motion commands are common', () {
        expect(GCodeCommandType.rapid.familiarityTier, FamiliarityTier.common);
        expect(GCodeCommandType.linear.familiarityTier, FamiliarityTier.common);
      });

      test('arcs are moderate', () {
        expect(
          GCodeCommandType.arcClockwise.familiarityTier,
          FamiliarityTier.moderate,
        );
        expect(
          GCodeCommandType.arcCounterClockwise.familiarityTier,
          FamiliarityTier.moderate,
        );
      });

      test('distance/unit modes are moderate', () {
        expect(
          GCodeCommandType.absoluteDistance.familiarityTier,
          FamiliarityTier.moderate,
        );
        expect(
          GCodeCommandType.incrementalDistance.familiarityTier,
          FamiliarityTier.moderate,
        );
        expect(
          GCodeCommandType.inches.familiarityTier,
          FamiliarityTier.moderate,
        );
        expect(
          GCodeCommandType.millimeters.familiarityTier,
          FamiliarityTier.moderate,
        );
      });

      test('plane select and homing are rare', () {
        expect(GCodeCommandType.planeXY.familiarityTier, FamiliarityTier.rare);
        expect(GCodeCommandType.planeXZ.familiarityTier, FamiliarityTier.rare);
        expect(GCodeCommandType.planeYZ.familiarityTier, FamiliarityTier.rare);
        expect(
          GCodeCommandType.homeReturn.familiarityTier,
          FamiliarityTier.rare,
        );
        expect(
          GCodeCommandType.homeReturn2.familiarityTier,
          FamiliarityTier.rare,
        );
        expect(
          GCodeCommandType.machineCoordinateMove.familiarityTier,
          FamiliarityTier.rare,
        );
        expect(
          GCodeCommandType.inverseTimeFeedRate.familiarityTier,
          FamiliarityTier.rare,
        );
        expect(
          GCodeCommandType.unitsPerMinuteFeedRate.familiarityTier,
          FamiliarityTier.rare,
        );
      });

      test('mCode is common', () {
        expect(GCodeCommandType.mCode.familiarityTier, FamiliarityTier.common);
      });

      test('comment and empty have no tier (null)', () {
        expect(GCodeCommandType.comment.familiarityTier, isNull);
        expect(GCodeCommandType.empty.familiarityTier, isNull);
      });
    });

    group('backward compatibility', () {
      test('isMovementCommand still works for motion commands', () {
        final rapid = GCodeCommand.parse('G0 X10', 1);
        expect(rapid.isMovementCommand, isTrue);

        final linear = GCodeCommand.parse('G1 X10 F500', 1);
        expect(linear.isMovementCommand, isTrue);
      });

      test('non-motion G-codes are not movement commands', () {
        final g90 = GCodeCommand.parse('G90', 1);
        expect(g90.isMovementCommand, isFalse);

        final g28 = GCodeCommand.parse('G28', 1);
        expect(g28.isMovementCommand, isFalse);
      });

      test('displayName exists for all new types', () {
        for (final type in GCodeCommandType.values) {
          expect(type.displayName, isNotEmpty);
        }
      });
    });
  });

  group('FamiliarityTier', () {
    test('ordering: common < moderate < rare', () {
      expect(
        FamiliarityTier.common.index,
        lessThan(FamiliarityTier.moderate.index),
      );
      expect(
        FamiliarityTier.moderate.index,
        lessThan(FamiliarityTier.rare.index),
      );
    });

    test('meetsThreshold filters correctly', () {
      // "All" threshold: common meets it, everything meets it
      expect(
        FamiliarityTier.common.meetsThreshold(FamiliarityTier.common),
        isTrue,
      );
      expect(
        FamiliarityTier.moderate.meetsThreshold(FamiliarityTier.common),
        isTrue,
      );
      expect(
        FamiliarityTier.rare.meetsThreshold(FamiliarityTier.common),
        isTrue,
      );

      // "Moderate+" threshold
      expect(
        FamiliarityTier.common.meetsThreshold(FamiliarityTier.moderate),
        isFalse,
      );
      expect(
        FamiliarityTier.moderate.meetsThreshold(FamiliarityTier.moderate),
        isTrue,
      );
      expect(
        FamiliarityTier.rare.meetsThreshold(FamiliarityTier.moderate),
        isTrue,
      );

      // "Rare only" threshold
      expect(
        FamiliarityTier.common.meetsThreshold(FamiliarityTier.rare),
        isFalse,
      );
      expect(
        FamiliarityTier.moderate.meetsThreshold(FamiliarityTier.rare),
        isFalse,
      );
      expect(FamiliarityTier.rare.meetsThreshold(FamiliarityTier.rare), isTrue);
    });
  });
}
