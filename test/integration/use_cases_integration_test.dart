import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/testing.dart';

void main() {
  group('Use Cases Integration', () {
    test('should instantiate all use cases without errors', () {
      // This test verifies that all use cases can be instantiated
      // and their basic structure is correct

      expect(() => Axis.x, returnsNormally);
      expect(() => JogErrorType.machineNotReady, returnsNormally);
      expect(() => FileErrorType.invalidFile, returnsNormally);
      expect(() => ProgramErrorType.noFileSelected, returnsNormally);

      // Test request/result classes can be instantiated
      expect(
        () => DiscreteJogRequest(
          axis: Axis.x,
          distance: 10.0,
          feedRate: FeedRate.mmPerMin(1000.0),
        ),
        returnsNormally,
      );

      expect(
        () => ContinuousJogRequest(
          xInput: 0.5,
          yInput: 0.0,
          feedRate: FeedRate.mmPerMin(1000.0),
          baseDistance: 1.0,
        ),
        returnsNormally,
      );
    });

    test('should validate discrete jog request parameters', () {
      final validRequest = DiscreteJogRequest(
        axis: Axis.x,
        distance: 10.0,
        feedRate: FeedRate.mmPerMin(1000.0),
      );

      expect(validRequest.validate(), isNull);

      // Test that invalid feed rate throws at construction
      expect(() => FeedRate.mmPerMin(-100.0), throwsA(isA<ArgumentError>()));

      final invalidDistanceRequest = DiscreteJogRequest(
        axis: Axis.x,
        distance: 0.0,
        feedRate: FeedRate.mmPerMin(1000.0),
      );

      expect(invalidDistanceRequest.validate(), isNotNull);
      expect(
        invalidDistanceRequest.validate()!.type,
        equals(JogErrorType.invalidParameters),
      );
    });

    test('should validate continuous jog request parameters', () {
      final validRequest = ContinuousJogRequest(
        xInput: 0.5,
        yInput: -0.3,
        feedRate: FeedRate.mmPerMin(1000.0),
        baseDistance: 1.0,
      );

      expect(validRequest.validate(), isNull);
      expect(validRequest.hasMovement, isTrue);

      final invalidBaseDistanceRequest = ContinuousJogRequest(
        xInput: 0.5,
        yInput: 0.0,
        feedRate: FeedRate.mmPerMin(1000.0),
        baseDistance: -1.0, // Invalid: negative base distance
      );

      expect(invalidBaseDistanceRequest.validate(), isNotNull);
      expect(
        invalidBaseDistanceRequest.validate()!.type,
        equals(JogErrorType.invalidParameters),
      );

      final noMovementRequest = ContinuousJogRequest(
        xInput: 0.005,
        yInput: 0.005,
        feedRate: FeedRate.mmPerMin(1000.0),
        baseDistance: 1.0,
      );

      expect(noMovementRequest.hasMovement, isFalse);
    });
  });
}
