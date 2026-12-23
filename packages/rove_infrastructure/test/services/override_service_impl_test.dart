import 'dart:async';
import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/services/override_service_impl.dart';

/// Minimal MessageDistributor exposing only the override stream the
/// service subscribes to; other members throw if touched.
class FakeMessageDistributor implements MessageDistributor {
  final _overrides = StreamController<OverrideUpdate>.broadcast();

  void emitOverride(OverrideUpdate update) => _overrides.add(update);

  @override
  Stream<OverrideUpdate> get overrideUpdates => _overrides.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// Fake communication repository that records sent commands.
class FakeCommunicationRepository implements CommunicationRepository {
  final List<MachineCommand> sentCommands = [];

  /// Whether the link takes the next command.
  bool accepts = true;

  @override
  Future<bool> sendCommand(
    MachineCommand command, {
    MessageOrigin origin = MessageOrigin.system,
  }) async {
    sentCommands.add(command);
    return accepts;
  }

  @override
  int get controllerStartCount => 0;

  @override
  bool? get machineUnitsReported => null;

  @override
  bool commandsJog(String line) => false;

  @override
  bool get homedTrailsHomeAnswer => false;

  @override
  bool translates(MachineCommand command) => true;

  @override
  bool canCarryText(String text) => true;

  @override
  Future<bool> connect(String url) async => true;

  @override
  Future<bool> disconnect() async => true;

  @override
  Future<String?> getConnectionError() async => null;

  @override
  Future<String?> getConnectionStatus() async => null;

  @override
  Future<String?> getConnectionUrl() async => null;

  @override
  Future<ControllerBackend?> getConnectionBackend() async => null;

  @override
  Future<String?> getDeviceInfo() async => null;

  @override
  Stream<String?> getDeviceInfoStream() => const Stream.empty();

  @override
  Future<bool> isConnected() async => true;

  @override
  Future<bool> isConnecting() async => false;

  @override
  Stream<CncConnectionState> getConnectionStateStream() => const Stream.empty();

  @override
  Stream<ControllerMessage> get messageStream => const Stream.empty();
}

void main() {
  late FakeCommunicationRepository fakeRepo;
  late OverrideServiceImpl service;

  setUp(() {
    fakeRepo = FakeCommunicationRepository();
    service = OverrideServiceImpl(
      communicationRepository: fakeRepo,
      link: FakeConnectionStateProvider.opened(),
      messageDistributor: FakeMessageDistributor(),
    );
  });

  group('adjustFeedOverride', () {
    test('reset sends FeedOverrideCommand with reset adjustment', () {
      service.adjustFeedOverride(FeedOverrideAction.reset);
      expect(fakeRepo.sentCommands, hasLength(1));
      final cmd = fakeRepo.sentCommands.first as FeedOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.reset);
    });

    test('coarseIncrease sends FeedOverrideCommand with coarseIncrease', () {
      service.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      final cmd = fakeRepo.sentCommands.first as FeedOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.coarseIncrease);
    });

    test('coarseDecrease sends FeedOverrideCommand with coarseDecrease', () {
      service.adjustFeedOverride(FeedOverrideAction.coarseDecrease);
      final cmd = fakeRepo.sentCommands.first as FeedOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.coarseDecrease);
    });

    test('fineIncrease sends FeedOverrideCommand with fineIncrease', () {
      service.adjustFeedOverride(FeedOverrideAction.fineIncrease);
      final cmd = fakeRepo.sentCommands.first as FeedOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.fineIncrease);
    });

    test('fineDecrease sends FeedOverrideCommand with fineDecrease', () {
      service.adjustFeedOverride(FeedOverrideAction.fineDecrease);
      final cmd = fakeRepo.sentCommands.first as FeedOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.fineDecrease);
    });
  });

  group('adjustRapidOverride', () {
    test('reset sends RapidOverrideCommand with reset', () {
      service.adjustRapidOverride(RapidOverrideAction.reset);
      final cmd = fakeRepo.sentCommands.first as RapidOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.reset);
    });

    test('half sends RapidOverrideCommand with half', () {
      service.adjustRapidOverride(RapidOverrideAction.half);
      final cmd = fakeRepo.sentCommands.first as RapidOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.half);
    });

    test('quarter sends RapidOverrideCommand with quarter', () {
      service.adjustRapidOverride(RapidOverrideAction.quarter);
      final cmd = fakeRepo.sentCommands.first as RapidOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.quarter);
    });
  });

  group('adjustSpindleOverride', () {
    test('reset sends SpindleOverrideCommand with reset', () {
      service.adjustSpindleOverride(SpindleOverrideAction.reset);
      final cmd = fakeRepo.sentCommands.first as SpindleOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.reset);
    });

    test('coarseIncrease sends SpindleOverrideCommand with coarseIncrease', () {
      service.adjustSpindleOverride(SpindleOverrideAction.coarseIncrease);
      final cmd = fakeRepo.sentCommands.first as SpindleOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.coarseIncrease);
    });

    test('coarseDecrease sends SpindleOverrideCommand with coarseDecrease', () {
      service.adjustSpindleOverride(SpindleOverrideAction.coarseDecrease);
      final cmd = fakeRepo.sentCommands.first as SpindleOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.coarseDecrease);
    });

    test('fineIncrease sends SpindleOverrideCommand with fineIncrease', () {
      service.adjustSpindleOverride(SpindleOverrideAction.fineIncrease);
      final cmd = fakeRepo.sentCommands.first as SpindleOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.fineIncrease);
    });

    test('fineDecrease sends SpindleOverrideCommand with fineDecrease', () {
      service.adjustSpindleOverride(SpindleOverrideAction.fineDecrease);
      final cmd = fakeRepo.sentCommands.first as SpindleOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.fineDecrease);
    });

    test('stop sends SpindleOverrideCommand with stop', () {
      service.adjustSpindleOverride(SpindleOverrideAction.stop);
      final cmd = fakeRepo.sentCommands.first as SpindleOverrideCommand;
      expect(cmd.adjustment, OverrideAdjustment.stop);
    });
  });

  // The resolved absolute target an absolute backend (LinuxCNC) needs.
  // Computed from the controller-reported current percentage and the
  // relative action (§spec:linuxcnc-display-supplant).
  group('resolves an absolute target from the reported current value', () {
    late FakeMessageDistributor distributor;
    late FakeConnectionStateProvider link;
    late OverrideServiceImpl resolving;

    setUp(() {
      distributor = FakeMessageDistributor();
      link = FakeConnectionStateProvider.opened();
      resolving = OverrideServiceImpl(
        communicationRepository: fakeRepo,
        link: link,
        messageDistributor: distributor,
      );
    });

    int? lastFeedTarget() =>
        (fakeRepo.sentCommands.last as FeedOverrideCommand).targetPercent;

    Future<void> reportCurrent(int feed, int rapids, int spindle) async {
      distributor.emitOverride(
        OverrideUpdate(
          feedOverride: feed,
          rapidsOverride: rapids,
          spindleOverride: spindle,
        ),
      );
      // Let the broadcast deliver before the next adjustment.
      await Future<void>.delayed(Duration.zero);
    }

    test('defaults to 100% before any status arrives', () {
      resolving.adjustFeedOverride(FeedOverrideAction.coarseDecrease);
      final cmd = fakeRepo.sentCommands.first as FeedOverrideCommand;
      expect(cmd.targetPercent, 90); // 100 − 10
    });

    test('coarse step resolves against the reported current', () async {
      await reportCurrent(70, 100, 100);
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      final cmd = fakeRepo.sentCommands.last as FeedOverrideCommand;
      expect(cmd.targetPercent, 80); // 70 + 10
    });

    test('fine step resolves against the reported current', () async {
      await reportCurrent(100, 100, 88);
      resolving.adjustSpindleOverride(SpindleOverrideAction.fineDecrease);
      final cmd = fakeRepo.sentCommands.last as SpindleOverrideCommand;
      expect(cmd.targetPercent, 87); // 88 − 1
    });

    test('reset resolves to 100% regardless of current', () async {
      await reportCurrent(40, 25, 60);
      resolving.adjustFeedOverride(FeedOverrideAction.reset);
      final cmd = fakeRepo.sentCommands.last as FeedOverrideCommand;
      expect(cmd.targetPercent, 100);
    });

    test('rapid half/quarter resolve to fixed levels', () async {
      await reportCurrent(100, 100, 100);
      resolving.adjustRapidOverride(RapidOverrideAction.quarter);
      final quarter = fakeRepo.sentCommands.last as RapidOverrideCommand;
      expect(quarter.targetPercent, 25);
      resolving.adjustRapidOverride(RapidOverrideAction.half);
      final half = fakeRepo.sentCommands.last as RapidOverrideCommand;
      expect(half.targetPercent, 50);
    });

    test('spindle stop resolves to 0%', () async {
      await reportCurrent(100, 100, 100);
      resolving.adjustSpindleOverride(SpindleOverrideAction.stop);
      final cmd = fakeRepo.sentCommands.last as SpindleOverrideCommand;
      expect(cmd.targetPercent, 0);
    });

    // Rapid taps before the next status poll must each step from the
    // in-flight target, not the stale reported base, so steps don't
    // collapse onto one value (§spec:linuxcnc-display-supplant).
    test('back-to-back coarse increases step optimistically, no stale '
        'base reuse', () async {
      await reportCurrent(100, 100, 100);
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      // No intervening status update — the second tap must resolve from
      // the in-flight 110, not the stale reported 100.
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);

      final commands = fakeRepo.sentCommands
          .whereType<FeedOverrideCommand>()
          .toList();
      expect(commands[commands.length - 2].targetPercent, 110); // 100 + 10
      expect(commands.last.targetPercent, 120); // 110 + 10, not 110
    });

    test('a later status report reconciles the optimistic value', () async {
      await reportCurrent(100, 100, 100);
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease); // → 110
      // The controller clamped to 105; the next status overwrites the
      // optimistic 110 so a subsequent tap steps from 105.
      await reportCurrent(105, 100, 100);
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      final cmd = fakeRepo.sentCommands.last as FeedOverrideCommand;
      expect(cmd.targetPercent, 115); // 105 + 10
    });

    /// @spec §spec:derived-state — the percentages are the controller's,
    /// keyed by the link generation
    test('a percentage of one link is unreported on the next', () async {
      await reportCurrent(70, 100, 100);
      link
        ..emit(const CncDisconnected())
        ..emit(
          const CncConnected(
            url: FakeConnectionStateProvider.openedUrl,
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );

      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), 110); // 100 + 10, not 70 + 10
    });

    test('a target of one link does not carry to the next', () async {
      await reportCurrent(100, 100, 100);
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      link
        ..emit(const CncDisconnected())
        ..emit(
          const CncConnected(
            url: FakeConnectionStateProvider.openedUrl,
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );

      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), 110);
    });

    test('a target the link refused is withdrawn', () async {
      await reportCurrent(100, 100, 100);
      fakeRepo.accepts = false;
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      await pumpEventQueue();

      fakeRepo.accepts = true;
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), 110); // the refused 110 never took effect
    });

    test('a refused target gives way to the percentage reported before '
        'it', () async {
      await reportCurrent(70, 100, 100);
      fakeRepo.accepts = false;
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      await pumpEventQueue();

      fakeRepo.accepts = true;
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), 80);
    });

    // LinuxCNC clamps a target to its maximum and reports the maximum
    // again. Each report is the base of the next tap, so targets past the
    // clamp do not pile up and the first tap down takes effect.
    test('taps past a clamp do not pile up', () async {
      const clamp = 120;
      await reportCurrent(clamp, 100, 100);

      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), clamp + 10);
      await reportCurrent(clamp, 100, 100);

      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), clamp + 10);
      await reportCurrent(clamp, 100, 100);

      resolving.adjustFeedOverride(FeedOverrideAction.coarseDecrease);
      expect(lastFeedTarget(), clamp - 10);
    });

    test('a report of the target confirms it', () async {
      await reportCurrent(100, 100, 100);
      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      await reportCurrent(110, 100, 100);
      // A later change the controller made on its own is the base.
      await reportCurrent(60, 100, 100);

      resolving.adjustFeedOverride(FeedOverrideAction.coarseIncrease);
      expect(lastFeedTarget(), 70);
    });

    // The resolver floors at 0% so a decrease from below one step does
    // not emit a negative target the bridge would reject
    // (§spec:linuxcnc-display-supplant).
    test(
      'coarse decrease below one step floors at 0%, never negative',
      () async {
        await reportCurrent(5, 100, 100);
        resolving.adjustFeedOverride(FeedOverrideAction.coarseDecrease);
        final cmd = fakeRepo.sentCommands.last as FeedOverrideCommand;
        expect(cmd.targetPercent, 0); // 5 − 10 clamped to 0, not −5
      },
    );
  });
}
