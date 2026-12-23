import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/blocs/machine_state_cubit.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:test/test.dart';

class _MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

StatusUpdate _idle({bool? isHomed, bool? mpgMode}) => StatusUpdate(
  status: MachineStatus.idle,
  safetyState: const SafetyOk(),
  activityState: const ActivityIdle(),
  isHomed: isHomed,
  mpgMode: mpgMode,
);

/// @spec §spec:machine-state-abstraction — the backend adapter holds the
/// homed state and the pendant mode between the reports that change them,
/// and clears them when the controller restarts. The machine state takes
/// each as reported, so a value the adapter cleared reads unknown here.
void main() {
  late StreamController<StatusUpdate> statuses;
  late _MockMachineMessageDistributor distributor;
  late FakeConnectionStateProvider link;
  late MachineStateCubit cubit;

  setUp(() {
    statuses = StreamController.broadcast(sync: true);
    distributor = _MockMachineMessageDistributor();
    when(() => distributor.statusUpdates).thenAnswer((_) => statuses.stream);
    link = FakeConnectionStateProvider.opened();
    cubit = MachineStateCubit(distributor, link: link);
  });

  tearDown(() async {
    await cubit.close();
    await statuses.close();
    await link.close();
  });

  MachineStateUpdated state() => cubit.state as MachineStateUpdated;

  test('the homed state and pendant mode follow each report as is', () {
    statuses.add(_idle(isHomed: true, mpgMode: true));
    expect(state().isHomed, isTrue);
    expect(state().mpgMode, isTrue);

    statuses.add(_idle());
    expect(state().isHomed, isNull);
    expect(state().mpgMode, isNull);
  });

  /// @spec §spec:status-report-watchdog — the cubit feeds and runs the
  /// watchdog; whoever made it disposes it.
  group('the watchdog', () {
    test('handed in is stopped on close and left for its maker to '
        'dispose', () async {
      final watchdog = StatusReportWatchdog(
        readLinkGeneration: () => link.openLinkGeneration,
      );
      addTearDown(watchdog.dispose);
      final watched = MachineStateCubit(
        distributor,
        link: link,
        watchdog: watchdog,
      );
      final staleness = <bool>[];
      final listening = watchdog.staleSignalledChanges.listen(
        staleness.add,
        onDone: () => staleness.add(false),
      );
      addTearDown(listening.cancel);

      await watched.close();

      // The stream is still open: the maker's other readers go on
      // listening.
      expect(staleness, isEmpty);
      expect(watched.watchdog, same(watchdog));
    });

    test('the cubit made is disposed on close', () async {
      final watched = MachineStateCubit(distributor, link: link);
      final done = expectLater(
        watched.watchdog.staleSignalledChanges,
        emitsDone,
      );

      await watched.close();

      await done;
    });
  });

  /// @spec §spec:derived-state — the machine state is a fact of the link
  /// it was reported on.
  group('keyed by the link', () {
    test('reads unknown when the link closes', () {
      statuses.add(_idle());
      link.emit(const CncDisconnected());

      expect(cubit.state, const MachineStateInitial());
    });

    test('a report from a closed link changes nothing, and the next link '
        'reads unknown until its own report', () {
      statuses.add(_idle());
      link.emit(const CncDisconnected());
      statuses.add(_idle());
      expect(cubit.state, const MachineStateInitial());

      link.emit(
        const CncConnected(
          url: 'ws://next.test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      expect(cubit.state, const MachineStateInitial());

      statuses.add(_idle(isHomed: true));
      expect(state().isHomed, isTrue);
    });

    test('a report from a closed link does not reach the watchdog', () {
      fakeAsync((async) {
        final watched = MachineStateCubit(
          distributor,
          link: link,
          watchdog: StatusReportWatchdog(
            readLinkGeneration: () => link.openLinkGeneration,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational),
        );
        statuses.add(_idle());
        link.emit(const CncDisconnected());
        statuses.add(_idle());
        async.elapse(const Duration(seconds: 5));

        link.emit(
          const CncConnected(
            url: 'ws://next.test',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        expect(watched.watchdog.isStale, isFalse);
        watched.close();
        async.flushMicrotasks();
      });
    });
  });
}
