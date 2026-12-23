import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/discrete_jog_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockMovementRepository extends Mock implements MovementRepository {}

void main() {
  /// @spec §spec:jogging — DiscreteJogUseCase drives fixed-distance step movements
  group('DiscreteJogUseCase', () {
    late DiscreteJogUseCase useCase;
    late MockMovementRepository mockMovementRepository;
    setUpAll(() {
      registerFallbackValue(Axis.x);
      registerFallbackValue(FeedRate.mmPerMin(100.0));
      registerFallbackValue(
        DiscreteJogRequest(
          axis: Axis.x,
          distance: 1.0,
          feedRate: FeedRate.mmPerMin(100.0),
        ),
      );
    });

    setUp(() {
      mockMovementRepository = MockMovementRepository();

      useCase = DiscreteJogUseCase(movementRepository: mockMovementRepository);
    });

    group('execute', () {
      test('should successfully execute discrete jog', () async {
        // Arrange
        when(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        ).thenAnswer((_) async => const Result.success(null));

        final request = DiscreteJogRequest(
          axis: Axis.x,
          distance: 10.0,
          feedRate: FeedRate.mmPerMin(1000.0),
        );

        // Act
        final result = await useCase.execute(request);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.commandSent,
          equals('Jog command executed successfully'),
        );
        expect(result.value.actualDistance, equals(10.0));
        expect(result.value.axis, equals(Axis.x));

        verify(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        ).called(1);
      });

      test('should handle negative distance for reverse direction', () async {
        // Arrange
        when(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        ).thenAnswer((_) async => const Result.success(null));

        final request = DiscreteJogRequest(
          axis: Axis.y,
          distance: -5.0,
          feedRate: FeedRate.mmPerMin(500.0),
        );

        // Act
        final result = await useCase.execute(request);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.commandSent,
          equals('Jog command executed successfully'),
        );
        expect(result.value.actualDistance, equals(-5.0));
        expect(result.value.axis, equals(Axis.y));

        verify(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        ).called(1);
      });

      test('should return failure when communication fails', () async {
        // Arrange
        when(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        ).thenAnswer((_) async => const Result.failure('Communication failed'));

        final request = DiscreteJogRequest(
          axis: Axis.z,
          distance: 1.0,
          feedRate: FeedRate.mmPerMin(100.0),
        );

        // Act
        final result = await useCase.execute(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(JogErrorType.communicationFailed));
        expect(result.error.message, contains('Failed to execute jog'));
      });

      test('should validate feed rate is positive', () async {
        // Arrange & Act
        expect(
          () => DiscreteJogRequest(
            axis: Axis.x,
            distance: 10.0,
            feedRate: FeedRate.mmPerMin(0.0),
          ),
          throwsArgumentError,
        );

        // No need to test the use case since the constructor validates the feed rate

        verifyNever(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        );
      });

      test('should validate distance is not zero', () async {
        // Arrange
        final request = DiscreteJogRequest(
          axis: Axis.x,
          distance: 0.0,
          feedRate: FeedRate.mmPerMin(1000.0),
        );

        // Act
        final result = await useCase.execute(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(JogErrorType.invalidParameters));
        expect(result.error.message, contains('Distance must be non-zero'));

        verifyNever(
          () => mockMovementRepository.executeDiscreteJog(any(), any(), any()),
        );
      });

      /// @spec §spec:jogging — Discrete jog duration cap (5 s at current feed rate)
      group('duration cap', () {
        test(
          'rejects step whose duration exceeds 5 s at the feed rate',
          () async {
            // 100 mm at 1000 mm/min = 6 s — over the 5 s cap.
            final request = DiscreteJogRequest(
              axis: Axis.x,
              distance: 100.0,
              feedRate: FeedRate.mmPerMin(1000.0),
            );

            final result = await useCase.execute(request);

            expect(result.isFailure, isTrue);
            expect(result.error.type, equals(JogErrorType.invalidParameters));
            expect(result.error.message, contains('5'));
            expect(
              result.error.message.toLowerCase(),
              anyOf(contains('feed rate'), contains('continuous')),
            );
            verifyNever(
              () => mockMovementRepository.executeDiscreteJog(
                any(),
                any(),
                any(),
              ),
            );
          },
        );

        test('accepts step at exactly the 5 s boundary', () async {
          when(
            () =>
                mockMovementRepository.executeDiscreteJog(any(), any(), any()),
          ).thenAnswer((_) async => const Result.success(null));
          // 100 mm at 1200 mm/min = 5.0 s exactly.
          final request = DiscreteJogRequest(
            axis: Axis.x,
            distance: 100.0,
            feedRate: FeedRate.mmPerMin(1200.0),
          );

          final result = await useCase.execute(request);

          expect(result.isSuccess, isTrue);
        });

        test('rejects using magnitude of negative distance', () async {
          // -100 mm at 1000 mm/min = 6 s over cap.
          final request = DiscreteJogRequest(
            axis: Axis.x,
            distance: -100.0,
            feedRate: FeedRate.mmPerMin(1000.0),
          );

          final result = await useCase.execute(request);

          expect(result.isFailure, isTrue);
          expect(result.error.type, equals(JogErrorType.invalidParameters));
          verifyNever(
            () =>
                mockMovementRepository.executeDiscreteJog(any(), any(), any()),
          );
        });
      });
    });
  });
}
