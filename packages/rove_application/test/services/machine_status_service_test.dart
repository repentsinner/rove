import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/services/machine_status_service.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockProtocolService extends Mock implements ProtocolService {}

void main() {
  group('MachineStatusService', () {
    late MachineStatusService statusService;
    late MockCommunicationRepository mockCommunicationRepository;
    late MockProtocolService mockProtocolService;

    setUpAll(() => registerFallbackValue(const StatusRequestCommand()));

    setUp(() {
      mockCommunicationRepository = MockCommunicationRepository();
      mockProtocolService = MockProtocolService();

      // Setup mock behaviors
      when(
        () => mockCommunicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => true);
      when(() => mockProtocolService.defaultPollingIntervalMs).thenReturn(8);

      statusService = MachineStatusService(
        communicationRepository: mockCommunicationRepository,
        protocolService: mockProtocolService,
        pinnedHalNamesProvider: PinnedHalNamesProvider(),
      );
    });

    test('should read polling interval from protocol service', () {
      expect(statusService.pollingIntervalMs, equals(8));
      expect(statusService.isPolling, isFalse);
      verify(() => mockProtocolService.defaultPollingIntervalMs).called(1);
    });

    test(
      'should not start polling when communication is not connected',
      () async {
        // Communication not connected
        when(
          () => mockCommunicationRepository.isConnected(),
        ).thenAnswer((_) async => false);

        final result = await statusService.startStatusUpdates();

        expect(result, isFalse);
        expect(statusService.isPolling, isFalse);
        verifyNever(() => mockCommunicationRepository.sendCommand(any()));
      },
    );

    test(
      'should start polling successfully when communication is connected',
      () async {
        // Communication connected
        when(
          () => mockCommunicationRepository.isConnected(),
        ).thenAnswer((_) async => true);

        final result = await statusService.startStatusUpdates();

        expect(result, isTrue);
        expect(statusService.isPolling, isTrue);
      },
    );

    test('forwards the provider\'s pinned HAL names on each poll '
        '(§spec:live-introspection)', () async {
      when(
        () => mockCommunicationRepository.isConnected(),
      ).thenAnswer((_) async => true);

      // A provider holding the operator's pinned HAL names; the service
      // must read it and pass the names down to each status request.
      final provider = PinnedHalNamesProvider()
        ..names = ['joint.0.pos-fb', 'spindle-speed'];
      final service = MachineStatusService(
        communicationRepository: mockCommunicationRepository,
        protocolService: mockProtocolService,
        pinnedHalNamesProvider: provider,
      );

      await service.startStatusUpdates();
      // Let at least one 8ms poll fire.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      service.stopStatusUpdates();

      final captured = verify(
        () => mockCommunicationRepository.sendCommand(captureAny()),
      ).captured;
      expect(captured, isNotEmpty);
      expect(
        captured.last,
        const StatusRequestCommand(
          pinnedHalNames: ['joint.0.pos-fb', 'spindle-speed'],
        ),
      );
    });

    test('should stop polling successfully', () async {
      // Start polling first
      when(
        () => mockCommunicationRepository.isConnected(),
      ).thenAnswer((_) async => true);
      await statusService.startStatusUpdates();

      final result = statusService.stopStatusUpdates();

      expect(result, isTrue);
      expect(statusService.isPolling, isFalse);
    });

    test('should dispose resources properly', () async {
      when(
        () => mockCommunicationRepository.isConnected(),
      ).thenAnswer((_) async => true);
      await statusService.startStatusUpdates();

      statusService.dispose();

      expect(statusService.isPolling, isFalse);
    });
  });
}
