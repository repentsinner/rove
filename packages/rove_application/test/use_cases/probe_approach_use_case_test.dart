import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/probe_approach_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  late ProbeApproachUseCase useCase;
  late MockCommunicationRepository mockCommunicationRepository;

  setUpAll(() {
    registerFallbackValue(const SystemCommand(''));
  });

  setUp(() {
    mockCommunicationRepository = MockCommunicationRepository();
    useCase = ProbeApproachUseCase(
      communicationRepository: mockCommunicationRepository,
    );
  });

  group('ProbeApproachUseCase', () {
    test('executes probe approach and G38.2 probe command', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final request = ProbeApproachRequest(
        probeTarget: Point.xyz(-150, -150, -80),
        standoffDistance: 5.0,
        approachFeedRate: FeedRate.mmPerMin(200),
        clearanceHeight: 0.0,
        probeFeedRate: FeedRate.mmPerMin(50),
        probeDistance: 10.0,
      );

      final result = await useCase.execute(request);

      expect(result.isSuccess, isTrue);
      final success = result.value;
      // Approach commands + 1 probe command
      expect(success.commandsSent, greaterThan(0));
      expect(success.probeCommandSent, isTrue);

      verify(
        () => mockCommunicationRepository.sendCommand(any()),
      ).called(success.commandsSent);
    });

    test('returns failure when approach communication fails', () async {
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => false);

      final request = ProbeApproachRequest(
        probeTarget: Point.xyz(-150, -150, -80),
        standoffDistance: 5.0,
        approachFeedRate: FeedRate.mmPerMin(200),
        clearanceHeight: 0.0,
        probeFeedRate: FeedRate.mmPerMin(50),
        probeDistance: 10.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.communicationFailed);
    });

    test('validates positive standoff distance', () async {
      final request = ProbeApproachRequest(
        probeTarget: Point.xyz(-150, -150, -80),
        standoffDistance: 0.0,
        approachFeedRate: FeedRate.mmPerMin(200),
        clearanceHeight: 0.0,
        probeFeedRate: FeedRate.mmPerMin(50),
        probeDistance: 10.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('validates positive probe distance', () async {
      final request = ProbeApproachRequest(
        probeTarget: Point.xyz(-150, -150, -80),
        standoffDistance: 5.0,
        approachFeedRate: FeedRate.mmPerMin(200),
        clearanceHeight: 0.0,
        probeFeedRate: FeedRate.mmPerMin(50),
        probeDistance: 0.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('validates positive probe distance rejects negative', () async {
      // FeedRate.mmPerMin(0) throws in constructor, so we test probe
      // distance validation with a negative value instead.
      final request = ProbeApproachRequest(
        probeTarget: Point.xyz(-150, -150, -80),
        standoffDistance: 5.0,
        approachFeedRate: FeedRate.mmPerMin(200),
        clearanceHeight: 0.0,
        probeFeedRate: FeedRate.mmPerMin(50),
        probeDistance: -1.0,
      );

      final result = await useCase.execute(request);

      expect(result.isFailure, isTrue);
      expect(result.error.type, MotionPlanErrorType.invalidParameters);
    });

    test('sends probe command after approach commands', () async {
      final sentCommands = <MachineCommand>[];
      when(() => mockCommunicationRepository.sendCommand(any())).thenAnswer((
        invocation,
      ) async {
        sentCommands.add(
          invocation.positionalArguments.first as MachineCommand,
        );
        return true;
      });

      final request = ProbeApproachRequest(
        probeTarget: Point.xyz(-150, -150, -80),
        standoffDistance: 5.0,
        approachFeedRate: FeedRate.mmPerMin(200),
        clearanceHeight: 0.0,
        probeFeedRate: FeedRate.mmPerMin(50),
        probeDistance: 10.0,
      );

      final result = await useCase.execute(request);
      expect(result.isSuccess, isTrue);

      // The probe travels relative to the standoff, in millimetres like the
      // approach, and the last command leaves the controller absolute.
      final probe = sentCommands[sentCommands.length - 2] as SystemCommand;
      expect(probe.command, startsWith('G21 G91 G38.2'));
      expect((sentCommands.last as SystemCommand).command, 'G90');
    });
  });
}
