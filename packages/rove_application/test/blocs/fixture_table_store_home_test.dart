import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  setUpAll(() {
    registerFallbackValue(const StatusRequestCommand());
  });

  group('FixtureTableCubit.storeHomePosition', () {
    late MockMachineMessageDistributor mockDistributor;
    late MockCommunicationRepository mockCommRepo;
    late StreamController<FixtureOffsetUpdate> fixtureController;
    late FixtureTableCubit cubit;

    setUp(() {
      mockDistributor = MockMachineMessageDistributor();
      mockCommRepo = MockCommunicationRepository();
      fixtureController = StreamController<FixtureOffsetUpdate>.broadcast();

      when(
        () => mockDistributor.fixtureOffsetUpdates,
      ).thenAnswer((_) => fixtureController.stream);
      when(
        () => mockDistributor.firmwareWelcomeUpdates,
      ).thenAnswer((_) => const Stream.empty());

      when(() => mockCommRepo.sendCommand(any())).thenAnswer((_) async => true);

      cubit = FixtureTableCubit(
        mockDistributor,
        mockCommRepo,
        link: FakeConnectionStateProvider.opened(),
      );
    });

    tearDown(() async {
      await cubit.close();
      await fixtureController.close();
    });

    test('sends G28.1 when gCodeNumber is 28', () async {
      await cubit.storeHomePosition(28);

      final captured = verify(
        () => mockCommRepo.sendCommand(captureAny()),
      ).captured;

      expect(captured, hasLength(1));
      final storeCmd = captured[0] as SystemCommand;
      expect(storeCmd.command, 'G28.1');
    });

    test('sends G30.1 when gCodeNumber is 30', () async {
      await cubit.storeHomePosition(30);

      final captured = verify(
        () => mockCommRepo.sendCommand(captureAny()),
      ).captured;

      expect(captured, hasLength(1));
      final storeCmd = captured[0] as SystemCommand;
      expect(storeCmd.command, 'G30.1');
    });

    // The accepted store line owes the offsets through the fact refresh,
    // which sends the one query whose answer counts as fresh
    // (§spec:derived-state). A query of its own would bypass the refresh
    // gate and answer for the refresh.
    test('sends no offsets query of its own', () async {
      await cubit.storeHomePosition(28);

      verifyNever(
        () => mockCommRepo.sendCommand(const FixtureOffsetsRequestCommand()),
      );
    });

    test('throws ArgumentError for invalid gCodeNumber', () {
      expect(() => cubit.storeHomePosition(29), throwsA(isA<ArgumentError>()));
    });

    test('throws ArgumentError for gCodeNumber 0', () {
      expect(() => cubit.storeHomePosition(0), throwsA(isA<ArgumentError>()));
    });
  });
}
