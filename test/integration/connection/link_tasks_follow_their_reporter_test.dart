import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../../utils/test_mocks.dart';
import '../../utils/test_backends.dart';

class _MockTransportService extends Mock implements TransportService {}

const _url = 'ws://controller.invalid:81';
const _handshakeTimeout = Duration(seconds: 1);
const _stepTimeout = Duration(seconds: 5);

/// The connection bloc reports the link's event tasks and the lifecycle
/// hands over the stale-transport condition. A task source has one
/// reporter (§spec:derived-state), so each keeps its own source, and
/// neither removes the other's tasks. The connection bloc, the lifecycle,
/// the machine state with its watchdog, the task repository, the event
/// journal and the Tasks panel's view model are real.
void main() {
  late _MockTransportService transport;
  late StreamController<String> messages;
  late StreamController<bool> transportOpen;
  late StreamController<StatusUpdate> statusUpdates;
  late UserTasksRepositoryImpl tasks;
  late EventJournal journal;
  late UserTasksCubit panel;
  late ConnectionBloc connection;
  late MachineStateCubit machineState;
  late SystemLifecycleCubit lifecycle;

  setUpAll(() => registerFallbackValue(<int>[]));

  setUp(() {
    transport = _MockTransportService();
    messages = StreamController<String>.broadcast();
    transportOpen = StreamController<bool>.broadcast();
    statusUpdates = StreamController<StatusUpdate>.broadcast();
    tasks = UserTasksRepositoryImpl();
    journal = EventJournal();
    panel = UserTasksCubit(tasks, journal);

    when(
      () => transport.messageStream,
    ).thenAnswer((_) => messages.stream.map(asTransportFrame));
    when(() => transport.connect(any())).thenAnswer((_) async {});
    when(() => transport.sendRawBytes(any())).thenReturn(null);
    when(() => transport.sendMessage(any())).thenReturn(null);
    when(() => transport.disconnect()).thenAnswer((_) async {});
    when(() => transport.isConnected).thenReturn(true);
    when(
      () => transport.connectionStateStream,
    ).thenAnswer((_) => transportOpen.stream);

    connection = connectionBlocOver(
      transport,
      journal: journal,
      handshakeTimeout: _handshakeTimeout,
    );

    final distributor = MockMachineMessageDistributor();
    when(
      () => distributor.statusUpdates,
    ).thenAnswer((_) => statusUpdates.stream);
    machineState = MachineStateCubit(distributor, link: connection);
    final initService = MockMachineInitializationService();
    when(() => initService.isInitializationComplete).thenReturn(true);
    when(() => initService.isCommandGated).thenReturn(false);
    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initService,
      userTasksRepository: tasks,
    );
  });

  tearDown(() async {
    await lifecycle.close();
    await machineState.close();
    await connection.close();
    await statusUpdates.close();
    await transportOpen.close();
    await messages.close();
    await panel.close();
    await journal.close();
    tasks.dispose();
  });

  List<String> taskIds() => [for (final t in panel.state) t.id];

  /// Completes when the task ids first satisfy [matcher].
  Future<void> tasksBecome(Matcher matcher) async {
    if (matcher.matches(taskIds(), {})) return;
    await panel.stream
        .map((list) => [for (final t in list) t.id])
        .firstWhere((ids) => matcher.matches(ids, {}))
        .timeout(_stepTimeout);
  }

  /// Runs the grblHAL handshake to an operational, idle machine, then
  /// lets the status reports stop until the watchdog signals staleness.
  Future<void> connectAndGoStale() async {
    final connected = connection.stream
        .firstWhere((s) => s is CncConnected)
        .timeout(_stepTimeout);
    connection.add(const ConnectRequested(_url));
    await pumpEventQueue();
    messages.add('<Idle|MPos:0.000,0.000,0.000>');
    await pumpEventQueue();
    messages.add('[VER:3.0.0]');
    await connected;

    machineState.updateFromStatusUpdate(
      const StatusUpdate(
        status: .idle,
        safetyState: SafetyOk(),
        activityState: ActivityIdle(),
      ),
    );
    await pumpEventQueue();
    expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);

    await tasksBecome(equals([UserTaskIds.transportStale]));
  }

  /// Closes the link from the controller's end and waits for the
  /// lifecycle to hand over the end of staleness.
  Future<void> loseLink() async {
    transportOpen.add(false);
    await tasksBecome(isNot(contains(UserTaskIds.transportStale)));
  }

  test('the hand-over that ends staleness keeps the link-lost task', () async {
    await connectAndGoStale();

    await loseLink();

    expect(taskIds(), [UserTaskIds.communicationDisconnected]);
  });

  test('the link and the lifecycle report under different sources', () async {
    await connectAndGoStale();
    final stale = panel.state.single;

    await loseLink();
    final lost = panel.state.single;

    expect(lost.id, UserTaskIds.communicationDisconnected);
    expect(lost.source, isNot(stale.source));
  });
}
