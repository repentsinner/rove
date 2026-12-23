import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/rapid_test_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  late RapidTestUseCase useCase;
  late MockCommunicationRepository mockCommunicationRepository;

  setUpAll(() {
    registerFallbackValue(const SystemCommand(''));
  });

  setUp(() {
    mockCommunicationRepository = MockCommunicationRepository();
    useCase = RapidTestUseCase(
      communicationRepository: mockCommunicationRepository,
    );
  });

  group('RapidTestUseCase', () {
    test('executes rapid test pattern and sends G-code commands', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final request = RapidTestRequest(
        origin: Point.xyz(-150, -150, -10),
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 2,
      );

      final result = await useCase.execute(request);

      expect(result.isSuccess, isTrue);
      final success = result.value;
      expect(success.commandsSent, greaterThan(0));

      // Verify commands were sent — one per G-code line
      verify(
        () => mockCommunicationRepository.sendCommand(any()),
      ).called(success.commandsSent);
    });

    test('returns failure when communication fails', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => false);

      final request = RapidTestRequest(
        origin: Point.xyz(-150, -150, -10),
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 1,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.communicationFailed);
    });

    test('validates positive travel distance', () async {
      final request = RapidTestRequest(
        origin: Point.xyz(-150, -150, -10),
        axis: Axis.x,
        travelDistance: 0.0,
        repetitions: 1,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('validates positive repetitions', () async {
      final request = RapidTestRequest(
        origin: Point.xyz(-150, -150, -10),
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('generates correct number of G-code commands', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final request = RapidTestRequest(
        origin: Point.xyz(-150, -150, -10),
        axis: Axis.y,
        travelDistance: 100.0,
        repetitions: 3,
      );

      final result = await useCase.execute(request);

      expect(result.isSuccess, isTrue);
      // 3 repetitions × 2 moves per rep = 6 commands
      expect(result.value.commandsSent, equals(6));
    });
  });
}
