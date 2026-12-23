import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('FeedState', () {
    test('should create FeedState with required parameters', () {
      const feedState = FeedState(rate: 100.0, targetRate: 150.0);

      expect(feedState.rate, equals(100.0));
      expect(feedState.targetRate, equals(150.0));
      expect(feedState.units, equals('mm/min')); // default value
    });

    test('should create FeedState with custom units', () {
      const feedState = FeedState(
        rate: 5.0,
        targetRate: 10.0,
        units: 'inch/min',
      );

      expect(feedState.units, equals('inch/min'));
    });

    test('should support equality comparison', () {
      const feedState1 = FeedState(rate: 100.0, targetRate: 150.0);

      const feedState2 = FeedState(rate: 100.0, targetRate: 150.0);

      const feedState3 = FeedState(rate: 200.0, targetRate: 150.0);

      expect(feedState1, equals(feedState2));
      expect(feedState1, isNot(equals(feedState3)));
    });

    test('should create copy with modified values', () {
      const original = FeedState(rate: 50.0, targetRate: 100.0);

      final copy = original.copyWith(rate: 75.0, units: 'inch/min');

      expect(copy.rate, equals(75.0));
      expect(copy.targetRate, equals(100.0)); // unchanged
      expect(copy.units, equals('inch/min'));
    });

    test('should provide meaningful string representation', () {
      const mmFeed = FeedState(rate: 125.5, targetRate: 150.0);

      const inchFeed = FeedState(
        rate: 5.25,
        targetRate: 6.0,
        units: 'inch/min',
      );

      expect(mmFeed.toString(), equals('FeedState(125.5 mm/min)'));
      expect(inchFeed.toString(), equals('FeedState(5.3 inch/min)'));
    });

    test('should handle zero feed rate', () {
      const zeroFeed = FeedState(rate: 0.0, targetRate: 100.0);

      expect(zeroFeed.rate, equals(0.0));
      expect(zeroFeed.toString(), equals('FeedState(0.0 mm/min)'));
    });

    test('should handle high feed rates', () {
      const highFeed = FeedState(rate: 5000.0, targetRate: 5000.0);

      expect(highFeed.rate, equals(5000.0));
      expect(highFeed.toString(), equals('FeedState(5000.0 mm/min)'));
    });

    test('should handle different units correctly', () {
      const customUnits = FeedState(
        rate: 100.0,
        targetRate: 100.0,
        units: 'cm/sec',
      );

      expect(customUnits.units, equals('cm/sec'));
      expect(customUnits.toString(), equals('FeedState(100.0 cm/sec)'));
    });

    test('should maintain precision in string representation', () {
      const preciseFeed = FeedState(rate: 123.456789, targetRate: 150.0);

      // Should show one decimal place
      expect(preciseFeed.toString(), equals('FeedState(123.5 mm/min)'));
    });
  });
}
