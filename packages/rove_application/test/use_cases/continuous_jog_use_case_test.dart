import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/continuous_jog_use_case.dart';
import 'package:rove_application/src/use_cases/discrete_jog_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockMovementRepository extends Mock implements MovementRepository {}

class MockBufferManagementService extends Mock
    implements BufferManagementService {}

class MockCommandTimingService extends Mock implements CommandTimingService {}

void main() {
  /// @spec §spec:jogging — ContinuousJogUseCase drives smooth proportional movement
  group('ContinuousJogUseCase', () {
    late ContinuousJogUseCase useCase;
    late MockMovementRepository mockMovementRepository;
    late MockBufferManagementService mockBufferManagementService;
    late MockCommandTimingService mockCommandTimingService;
    setUpAll(() {
      registerFallbackValue(
        ContinuousJogRequest(
          xInput: 0.0,
          yInput: 0.0,
          feedRate: FeedRate.mmPerMin(100.0),
          baseDistance: 1.0,
        ),
      );
    });

    setUp(() {
      mockMovementRepository = MockMovementRepository();
      mockBufferManagementService = MockBufferManagementService();
      mockCommandTimingService = MockCommandTimingService();

      // Set up default stubs for the services
      when(
        () =>
            mockBufferManagementService.calculateCommandInterval(any(), any()),
      ).thenReturn(8); // 8ms interval (125Hz)
      when(
        () => mockBufferManagementService.calculateBufferUtilization(
          any(),
          any(),
        ),
      ).thenReturn(0.5); // 50% buffer utilization
      when(
        () => mockBufferManagementService.isMeaningfulMove(any(), any()),
      ).thenReturn(true); // All moves are meaningful by default
      when(
        () =>
            mockBufferManagementService.isMeaningfulMove3D(any(), any(), any()),
      ).thenReturn(true); // All 3D moves are meaningful by default
      when(
        () => mockCommandTimingService.shouldSendCommand(
          any(),
          any(),
          now: any(named: 'now'),
        ),
      ).thenReturn(true);

      useCase = ContinuousJogUseCase(
        movementRepository: mockMovementRepository,
        bufferManagementService: mockBufferManagementService,
        commandTimingService: mockCommandTimingService,
      );
    });

    group('startContinuousJog', () {
      test(
        'should successfully start continuous jog with basic input',
        () async {
          // Arrange
          when(
            () => mockMovementRepository.executeContinuousJogCommand(
              any(),
              any(),
              any(),
              any(),
            ),
          ).thenAnswer((_) async => const Result.success(null));

          final request = ContinuousJogRequest(
            xInput: 0.5,
            yInput: -0.3,
            feedRate: FeedRate.mmPerMin(1000.0),
            baseDistance: 1.0,
          );

          // Act
          final result = await useCase.startContinuousJog(request);

          // Assert
          expect(result.isSuccess, isTrue);
          expect(
            result.value.commandSent,
            equals('Continuous jog command executed'),
          );
          expect(result.value.filteredInput.x, closeTo(0.5, 0.001));
          expect(result.value.filteredInput.y, closeTo(-0.3, 0.001));
          expect(
            result.value.wasFiltered,
            isFalse,
          ); // No filtering in simplified architecture

          verify(
            () => mockMovementRepository.executeContinuousJogCommand(
              any(),
              any(),
              any(),
              any(),
            ),
          ).called(1);
        },
      );

      test('should handle 3D joystick input with Z-axis', () async {
        // Arrange
        when(
          () => mockMovementRepository.executeContinuousJogCommand(
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async => const Result.success(null));

        final request = ContinuousJogRequest(
          xInput: 0.5,
          yInput: -0.3,
          zInput: 0.2,
          feedRate: FeedRate.mmPerMin(800.0),
          baseDistance: 2.0,
        );

        // Act
        final result = await useCase.startContinuousJog(request);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.commandSent,
          equals('Continuous jog command executed'),
        );
        expect(result.value.filteredInput.x, closeTo(0.5, 0.001));
        expect(result.value.filteredInput.y, closeTo(-0.3, 0.001));

        verify(
          () => mockMovementRepository.executeContinuousJogCommand(
            any(),
            any(),
            any(),
            any(),
          ),
        ).called(1);
      });

      test('should return failure when communication fails', () async {
        // Arrange
        when(
          () => mockMovementRepository.executeContinuousJogCommand(
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async => const Result.failure('Communication failed'));

        final request = ContinuousJogRequest(
          xInput: 0.5,
          yInput: 0.0,
          feedRate: FeedRate.mmPerMin(1000.0),
          baseDistance: 1.0,
        );

        // Act
        final result = await useCase.startContinuousJog(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(JogErrorType.communicationFailed));
        expect(
          result.error.message,
          contains('Failed to send continuous jog command to machine'),
        );
      });

      test('should return failure when request has no movement', () async {
        // Arrange
        final request = ContinuousJogRequest(
          xInput: 0.0,
          yInput: 0.0,
          feedRate: FeedRate.mmPerMin(1000.0),
          baseDistance: 1.0,
        );

        // Act
        final result = await useCase.startContinuousJog(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(JogErrorType.invalidParameters));
        expect(
          result.error.message,
          contains('No meaningful movement detected in input'),
        );

        verifyNever(
          () => mockMovementRepository.executeContinuousJogCommand(
            any(),
            any(),
            any(),
            any(),
          ),
        );
      });
    });

    group('stopContinuousJog', () {
      test('should successfully stop continuous jog', () async {
        // Arrange
        when(
          () => mockMovementRepository.stopContinuousJog(),
        ).thenAnswer((_) async => const Result.success(null));

        // Act
        final result = await useCase.stopContinuousJog();

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.commandSent, equals('0x85')); // Jog cancel command

        verify(() => mockMovementRepository.stopContinuousJog()).called(1);
      });

      test('should return failure when communication fails', () async {
        // Arrange
        when(
          () => mockMovementRepository.stopContinuousJog(),
        ).thenAnswer((_) async => const Result.failure('Communication failed'));

        // Act
        final result = await useCase.stopContinuousJog();

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(JogErrorType.communicationFailed));
        expect(
          result.error.message,
          contains('Failed to send jog stop command'),
        );
      });
    });

    group('performance requirements', () {
      test('should complete within reasonable time', () async {
        // Arrange
        when(
          () => mockMovementRepository.executeContinuousJogCommand(
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async => const Result.success(null));

        final request = ContinuousJogRequest(
          xInput: 0.5,
          yInput: 0.0,
          feedRate: FeedRate.mmPerMin(1000.0),
          baseDistance: 1.0,
        );

        // Act
        final stopwatch = Stopwatch()..start();
        final result = await useCase.startContinuousJog(request);
        stopwatch.stop();

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          stopwatch.elapsedMilliseconds,
          lessThan(100), // Relaxed timeout for test environment
          reason: 'Use case should complete within reasonable time',
        );
      });
    });
  });
}
