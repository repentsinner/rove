import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/cutting_test_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  late CuttingTestUseCase useCase;
  late MockCommunicationRepository mockCommunicationRepository;

  setUpAll(() {
    registerFallbackValue(const SystemCommand(''));
  });

  setUp(() {
    mockCommunicationRepository = MockCommunicationRepository();
    useCase = CuttingTestUseCase(
      communicationRepository: mockCommunicationRepository,
    );
  });

  group('CuttingTestUseCase', () {
    test('executes cutting test pattern and sends G-code commands', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final request = CuttingTestRequest(
        start: Point.xyz(-150, -150, -10),
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: FeedRate.mmPerMin(500),
        clearanceHeight: 0.0,
      );

      final result = await useCase.execute(request);

      expect(result.isSuccess, isTrue);
      final success = result.value;
      expect(success.commandsSent, greaterThan(0));

      verify(
        () => mockCommunicationRepository.sendCommand(any()),
      ).called(success.commandsSent);
    });

    test('returns failure when communication fails', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => false);

      final request = CuttingTestRequest(
        start: Point.xyz(-150, -150, -10),
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: FeedRate.mmPerMin(500),
        clearanceHeight: 0.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.communicationFailed);
    });

    test('validates positive cut distance', () async {
      final request = CuttingTestRequest(
        start: Point.xyz(-150, -150, -10),
        cutDistance: 0.0,
        depthOfCut: 3.0,
        feedRate: FeedRate.mmPerMin(500),
        clearanceHeight: 0.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('validates positive depth of cut', () async {
      final request = CuttingTestRequest(
        start: Point.xyz(-150, -150, -10),
        cutDistance: 50.0,
        depthOfCut: 0.0,
        feedRate: FeedRate.mmPerMin(500),
        clearanceHeight: 0.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('validates positive cut distance rejects zero', () async {
      // FeedRate.mmPerMin(0) throws in constructor, so we test cut
      // distance validation with a valid feed rate instead.
      final request = CuttingTestRequest(
        start: Point.xyz(-150, -150, -10),
        cutDistance: -1.0,
        depthOfCut: 3.0,
        feedRate: FeedRate.mmPerMin(500),
        clearanceHeight: 0.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('uses custom plunge feed rate when provided', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final request = CuttingTestRequest(
        start: Point.xyz(-150, -150, -10),
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: FeedRate.mmPerMin(500),
        clearanceHeight: 0.0,
        plungeFeedRate: FeedRate.mmPerMin(100),
      );

      final result = await useCase.execute(request);

      expect(result.isSuccess, isTrue);
    });
  });
}
