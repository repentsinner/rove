import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_infrastructure/testing.dart';

import '../../utils/test_backends.dart';

const _url = 'ws://controller.test';

/// Short enough to wait out in real time. The test runs on real time
/// because the bloc awaits stream-subscription cancels, whose futures
/// complete in the root zone, which fake time does not drive.
const _handshakeTimeout = Duration(milliseconds: 100);

/// How long the attempt has to settle. Routing and the handshake each wait
/// at most one timeout; the rest is margin for a loaded machine, because
/// the test waits for the outcome rather than for a fixed time.
const _settleBound = Duration(seconds: 5);

/// The position of the status report in [_handshake]. The handshake reads
/// the machine state from it, so losing it fails the attempt: a banner
/// with no report reads as another sender holding the controller.
const _statusReport = 1;

/// What a grblHAL controller sends from the open socket to the end of the
/// handshake: its banner, the status report the prompt draws, and the
/// build information and acknowledgment that answer the access probe.
const _handshake = [
  "GrblHAL 1.1f ['\$' or '\$HELP' for help]",
  '<Idle|MPos:0.000,0.000,0.000|FS:0,0>',
  '[VER:1.1f.20250131:]',
  'ok',
];

class _MockTransport extends Mock implements TransportService {}

/// The connection bloc under transport faults on the messages it routes
/// and hands to the handshake (§spec:seam-correctness-testing). The bloc,
/// the backend strategies, and the task list are the real components; the
/// transport and the framer are stand-ins that deliver what the controller
/// sends through a [FaultyInbound].
void main() {
  /// Connects under [faults], waits for the attempt to settle, and returns
  /// the state the bloc settled in, the tasks it reported, and
  /// whether a handshake listener is left on the framer.
  Future<({CncConnectionState state, List<String> taskIds, bool listening})>
  connect(Map<int, MessageFault> faults) async {
    final transport = _MockTransport();
    final messages = StreamController<String>.broadcast(sync: true);
    when(
      () => transport.messageStream,
    ).thenAnswer((_) => messages.stream.map(asTransportFrame));
    when(() => transport.connect(any())).thenAnswer((_) async {});
    when(() => transport.disconnect()).thenAnswer((_) async {});
    when(() => transport.sendRawBytes(any())).thenReturn(null);
    when(() => transport.sendMessage(any())).thenReturn(null);
    when(() => transport.isConnected).thenReturn(true);
    when(
      () => transport.connectionStateStream,
    ).thenAnswer((_) => const Stream<bool>.empty());

    final journal = EventJournal();
    final bloc = connectionBlocOver(
      transport,
      journal: journal,
      handshakeTimeout: _handshakeTimeout,
    );
    final probing = bloc.stream.firstWhere((state) => state is CncProbing);
    bloc.add(const ConnectRequested(_url));
    await probing;
    // The bloc listens for the controller and arms the routing timeout in
    // the microtasks after it enters probing. One turn of the event loop
    // runs them all, and its timer comes due before that timeout does.
    // A pump of many turns could take longer than the timeout on a loaded
    // machine, so the controller would answer an attempt that had failed.
    await Future<void>.delayed(Duration.zero);

    final controller = FaultyInbound(messages.add, faults: faults);
    _handshake.forEach(controller.send);
    controller.flush();
    bool settled(CncConnectionState state) =>
        state is CncConnected || state is CncConnectionError;
    if (!settled(bloc.state)) {
      await bloc.stream.firstWhere(settled).timeout(_settleBound);
    }
    await pumpEventQueue();

    final state = bloc.state;
    final taskIds = [
      for (final task in attentionTasks(journal.state.entries)) task.id,
    ];
    // A connected bloc keeps one listener, for the device information the
    // controller reports later.
    final listening = messages.hasListener;
    await bloc.close();
    await journal.close();
    await messages.close();

    return (state: state, taskIds: taskIds, listening: listening);
  }

  setUpAll(() => registerFallbackValue(const <int>[]));

  test('connects with no fault', () async {
    final outcome = await connect(const {});

    expect(outcome.state, isA<CncConnected>());
    expect(outcome.taskIds, isEmpty);
  });

  for (final fault in MessageFault.values) {
    for (var position = 0; position < _handshake.length; position++) {
      final lost = fault == MessageFault.drop || fault == MessageFault.truncate;
      final fails = lost && position == _statusReport;
      test('${fails ? 'fails with the failure reported' : 'connects'} when '
          'message $position suffers ${fault.name}', () async {
        final outcome = await connect({position: fault});

        if (fails) {
          expect(
            outcome.state,
            isA<CncConnectionError>().having(
              (error) => error.reason,
              'reason',
              ConnectionErrorReason.anotherSender,
            ),
          );
          expect(
            outcome.taskIds,
            contains(UserTaskIds.communicationConnectionError),
          );
          expect(outcome.listening, isFalse);
        } else {
          expect(
            outcome.state,
            isA<CncConnected>().having(
              (connected) => connected.machineStatus,
              'machineStatus',
              MachineStatus.idle,
            ),
          );
          expect(outcome.taskIds, isEmpty);
        }
      });
    }
  }
}
