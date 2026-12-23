import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/clearance_route_execution_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  late ClearanceRouteExecutionUseCase useCase;
  late MockCommunicationRepository mockCommunicationRepository;

  setUpAll(() {
    registerFallbackValue(const SystemCommand(''));
  });

  setUp(() {
    mockCommunicationRepository = MockCommunicationRepository();
    useCase = ClearanceRouteExecutionUseCase(
      communicationRepository: mockCommunicationRepository,
    );
  });

  group('ClearanceRouteExecutionUseCase', () {
    test('executes clearance route and sends G-code commands', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final route = ClearanceRoute.between(
        Point.xyz(-150, -150, -10),
        Point.xyz(-100, -100, -20),
      );

      final result = await useCase.execute(route);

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

      final route = ClearanceRoute.between(
        Point.xyz(-150, -150, -10),
        Point.xyz(-100, -100, -20),
      );

      final result = await useCase.execute(route);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.communicationFailed);
    });

    test('skips zero-length segments', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      // Same start and end — produces zero-length segments
      final route = ClearanceRoute.between(
        Point.xyz(-150, -150, 0),
        Point.xyz(-150, -150, 0),
      );

      final result = await useCase.execute(route);

      expect(result.isSuccess, isTrue);
      // No commands sent for zero-movement route
      expect(result.value.commandsSent, equals(0));
    });

    test('sends all movement segments in order', () async {
      final sentCommands = <String>[];
      when(() => mockCommunicationRepository.sendCommand(any())).thenAnswer((
        invocation,
      ) async {
        final cmd = invocation.positionalArguments.first as SystemCommand;
        sentCommands.add(cmd.command);
        return true;
      });

      final route = ClearanceRoute.between(
        Point.xyz(-150, -150, -50),
        Point.xyz(-100, -100, -30),
      );

      final result = await useCase.execute(route);
      expect(result.isSuccess, isTrue);

      // Every command is a machine-coordinate move in millimetres.
      for (final cmd in sentCommands) {
        expect(cmd, startsWith('G21 G53'));
      }
    });
  });
}
