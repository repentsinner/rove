import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/hold_jog_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockMovementRepository extends Mock implements MovementRepository {}

void main() {
  group('HoldJogUseCase', () {
    late HoldJogUseCase useCase;
    late MockMovementRepository repo;

    final feedRate = FeedRate.mmPerMin(6000.0);

    setUpAll(() {
      registerFallbackValue(Axis.x);
      registerFallbackValue(FeedRate.mmPerMin(1.0));
    });

    setUp(() {
      repo = MockMovementRepository();
      useCase = HoldJogUseCase(movementRepository: repo);
      when(
        () => repo.executeContinuousJogCommand(any(), any(), any(), any()),
      ).thenAnswer((_) async => const Result.success(null));
    });

    // Regression (§spec:linuxcnc-jog-control): a button-hold is a *continuous* jog, so each
    // backend renders its native form — LinuxCNC its JOG_CONTINUOUS
    // primitive. Emitting a *discrete* jog made LinuxCNC fake the hold
    // with a large JOG_INCREMENT, which it dispatches unreliably (an
    // axis/direction goes dead until another axis jogs). The hold must
    // never dispatch a discrete jog.
    test(
      'startHold dispatches a continuous jog, never a discrete one',
      () async {
        final result = await useCase.startHold(Axis.x, -1093.6, feedRate);

        expect(result.isSuccess, isTrue);
        verify(
          () => repo.executeContinuousJogCommand(-1093.6, 0.0, null, 6000.0),
        ).called(1);
        verifyNever(() => repo.executeDiscreteJog(any(), any(), any()));
      },
    );

    test('maps the commanded axis to its vector component', () async {
      await useCase.startHold(Axis.y, 250.0, feedRate);
      verify(
        () => repo.executeContinuousJogCommand(0.0, 250.0, null, 6000.0),
      ).called(1);

      await useCase.startHold(Axis.z, -40.0, feedRate);
      verify(
        () => repo.executeContinuousJogCommand(0.0, 0.0, -40.0, 6000.0),
      ).called(1);
    });

    test(
      'refuses a zero-distance hold (already at the edge) without dispatch',
      () async {
        final result = await useCase.startHold(Axis.x, 0.0, feedRate);

        expect(result.isFailure, isTrue);
        verifyNever(
          () => repo.executeContinuousJogCommand(any(), any(), any(), any()),
        );
      },
    );

    test('stopHold sends the real-time jog cancel', () async {
      when(
        () => repo.stopContinuousJog(),
      ).thenAnswer((_) async => const Result.success(null));

      final result = await useCase.stopHold();

      expect(result.isSuccess, isTrue);
      verify(() => repo.stopContinuousJog()).called(1);
    });
  });
}
