import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('ActiveCodes', () {
    test('should create ActiveCodes with empty lists by default', () {
      final activeCodes = ActiveCodes();

      expect(activeCodes.gCodes, isEmpty);
      expect(activeCodes.mCodes, isEmpty);
    });

    test('should create ActiveCodes with provided codes', () {
      final activeCodes = ActiveCodes(
        gCodes: ['G90', 'G54', 'G17'],
        mCodes: ['M3', 'M8'],
      );

      expect(activeCodes.gCodes, equals(['G90', 'G54', 'G17']));
      expect(activeCodes.mCodes, equals(['M3', 'M8']));
    });

    test('should support equality comparison', () {
      final activeCodes1 = ActiveCodes(gCodes: ['G90', 'G54'], mCodes: ['M3']);

      final activeCodes2 = ActiveCodes(gCodes: ['G90', 'G54'], mCodes: ['M3']);

      final activeCodes3 = ActiveCodes(gCodes: ['G91', 'G54'], mCodes: ['M3']);

      expect(activeCodes1, equals(activeCodes2));
      expect(activeCodes1, isNot(equals(activeCodes3)));
    });

    test('should create copy with modified values', () {
      final original = ActiveCodes(gCodes: ['G90'], mCodes: ['M3']);

      final copy = original.copyWith(gCodes: ['G90', 'G54']);

      expect(copy.gCodes, equals(['G90', 'G54']));
      expect(copy.mCodes, equals(['M3'])); // unchanged
    });

    test('should return all codes combined', () {
      final activeCodes = ActiveCodes(
        gCodes: ['G90', 'G54', 'G17'],
        mCodes: ['M3', 'M8'],
      );

      final allCodes = activeCodes.allCodes;
      expect(allCodes, equals(['G90', 'G54', 'G17', 'M3', 'M8']));
    });

    test('should check if specific code is active (case insensitive)', () {
      final activeCodes = ActiveCodes(
        gCodes: ['G90', 'G54'],
        mCodes: ['M3', 'M8'],
      );

      expect(activeCodes.hasCode('G90'), isTrue);
      expect(activeCodes.hasCode('g90'), isTrue);
      expect(activeCodes.hasCode('M3'), isTrue);
      expect(activeCodes.hasCode('m3'), isTrue);
      expect(activeCodes.hasCode('G91'), isFalse);
      expect(activeCodes.hasCode('M5'), isFalse);
    });

    test('should provide meaningful string representation', () {
      final activeCodes = ActiveCodes(
        gCodes: ['G90', 'G54'],
        mCodes: ['M3', 'M8'],
      );

      expect(activeCodes.toString(), equals('ActiveCodes(G90, G54, M3, M8)'));
    });

    test('should handle empty codes in string representation', () {
      final emptyCodes = ActiveCodes();

      expect(emptyCodes.toString(), equals('ActiveCodes()'));
    });

    test('should handle only G codes', () {
      final gCodesOnly = ActiveCodes(gCodes: ['G90', 'G17']);

      expect(gCodesOnly.allCodes, equals(['G90', 'G17']));
      expect(gCodesOnly.toString(), equals('ActiveCodes(G90, G17)'));
    });

    test('should handle only M codes', () {
      final mCodesOnly = ActiveCodes(mCodes: ['M3', 'M8', 'M9']);

      expect(mCodesOnly.allCodes, equals(['M3', 'M8', 'M9']));
      expect(mCodesOnly.toString(), equals('ActiveCodes(M3, M8, M9)'));
    });

    test('should maintain order of codes', () {
      final activeCodes = ActiveCodes(
        gCodes: ['G17', 'G90', 'G54'],
        mCodes: ['M8', 'M3'],
      );

      expect(activeCodes.allCodes, equals(['G17', 'G90', 'G54', 'M8', 'M3']));
    });

    test('should handle duplicate codes', () {
      final activeCodes = ActiveCodes(
        gCodes: ['G90', 'G90', 'G54'],
        mCodes: ['M3', 'M3'],
      );

      expect(activeCodes.gCodes, equals(['G90', 'G90', 'G54']));
      expect(activeCodes.hasCode('G90'), isTrue);
    });
  });
}
