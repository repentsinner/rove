import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec 8.2.5 -- Real-time override commands for feed, rapid, spindle
  group('GrblFeedOverrideCommand', () {
    test('reset produces 0x90', () {
      const cmd = GrblFeedOverrideReset();
      expect(cmd.toRawBytes(), equals([0x90]));
    });

    test('coarseIncrease produces 0x91', () {
      const cmd = GrblFeedOverrideCoarseIncrease();
      expect(cmd.toRawBytes(), equals([0x91]));
    });

    test('coarseDecrease produces 0x92', () {
      const cmd = GrblFeedOverrideCoarseDecrease();
      expect(cmd.toRawBytes(), equals([0x92]));
    });

    test('fineIncrease produces 0x93', () {
      const cmd = GrblFeedOverrideFineIncrease();
      expect(cmd.toRawBytes(), equals([0x93]));
    });

    test('fineDecrease produces 0x94', () {
      const cmd = GrblFeedOverrideFineDecrease();
      expect(cmd.toRawBytes(), equals([0x94]));
    });

    test('all subtypes are GrblRealtimeCommand', () {
      const commands = <GrblRealtimeCommand>[
        GrblFeedOverrideReset(),
        GrblFeedOverrideCoarseIncrease(),
        GrblFeedOverrideCoarseDecrease(),
        GrblFeedOverrideFineIncrease(),
        GrblFeedOverrideFineDecrease(),
      ];
      for (final cmd in commands) {
        expect(cmd.isRealTimeCommand, isTrue);
        expect(cmd.isTextCommand, isFalse);
        expect(cmd.toGrblString(), isNull);
      }
    });
  });

  group('GrblRapidOverrideCommand', () {
    test('reset produces 0x95', () {
      const cmd = GrblRapidOverrideReset();
      expect(cmd.toRawBytes(), equals([0x95]));
    });

    test('half produces 0x96', () {
      const cmd = GrblRapidOverrideHalf();
      expect(cmd.toRawBytes(), equals([0x96]));
    });

    test('quarter produces 0x97', () {
      const cmd = GrblRapidOverrideQuarter();
      expect(cmd.toRawBytes(), equals([0x97]));
    });

    test('all subtypes are GrblRealtimeCommand', () {
      const commands = <GrblRealtimeCommand>[
        GrblRapidOverrideReset(),
        GrblRapidOverrideHalf(),
        GrblRapidOverrideQuarter(),
      ];
      for (final cmd in commands) {
        expect(cmd.isRealTimeCommand, isTrue);
        expect(cmd.isTextCommand, isFalse);
        expect(cmd.toGrblString(), isNull);
      }
    });
  });

  group('GrblSpindleOverrideCommand', () {
    test('reset produces 0x99', () {
      const cmd = GrblSpindleOverrideReset();
      expect(cmd.toRawBytes(), equals([0x99]));
    });

    test('coarseIncrease produces 0x9A', () {
      const cmd = GrblSpindleOverrideCoarseIncrease();
      expect(cmd.toRawBytes(), equals([0x9A]));
    });

    test('coarseDecrease produces 0x9B', () {
      const cmd = GrblSpindleOverrideCoarseDecrease();
      expect(cmd.toRawBytes(), equals([0x9B]));
    });

    test('fineIncrease produces 0x9C', () {
      const cmd = GrblSpindleOverrideFineIncrease();
      expect(cmd.toRawBytes(), equals([0x9C]));
    });

    test('fineDecrease produces 0x9D', () {
      const cmd = GrblSpindleOverrideFineDecrease();
      expect(cmd.toRawBytes(), equals([0x9D]));
    });

    test('stop produces 0x9E', () {
      const cmd = GrblSpindleOverrideStop();
      expect(cmd.toRawBytes(), equals([0x9E]));
    });

    test('all subtypes are GrblRealtimeCommand', () {
      const commands = <GrblRealtimeCommand>[
        GrblSpindleOverrideReset(),
        GrblSpindleOverrideCoarseIncrease(),
        GrblSpindleOverrideCoarseDecrease(),
        GrblSpindleOverrideFineIncrease(),
        GrblSpindleOverrideFineDecrease(),
        GrblSpindleOverrideStop(),
      ];
      for (final cmd in commands) {
        expect(cmd.isRealTimeCommand, isTrue);
        expect(cmd.isTextCommand, isFalse);
        expect(cmd.toGrblString(), isNull);
      }
    });
  });

  group('Equatable', () {
    test('same feed override commands are equal', () {
      expect(
        const GrblFeedOverrideReset(),
        equals(const GrblFeedOverrideReset()),
      );
    });

    test('same rapid override commands are equal', () {
      expect(
        const GrblRapidOverrideHalf(),
        equals(const GrblRapidOverrideHalf()),
      );
    });

    test('same spindle override commands are equal', () {
      expect(
        const GrblSpindleOverrideStop(),
        equals(const GrblSpindleOverrideStop()),
      );
    });
  });
}
