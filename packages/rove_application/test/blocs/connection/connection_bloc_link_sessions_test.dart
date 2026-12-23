import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/blocs/connection/connection_bloc.dart';
import 'package:rove_application/src/blocs/event_journal/event_journal.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockTransportService extends Mock implements TransportService {}

/// The port the bloc opens and closes a link through, scripted. It
/// records the calls it gets, in order, with the transport's.
class _ScriptedLinkSessions implements LinkSessions {
  _ScriptedLinkSessions(this._calls);

  final List<String> _calls;

  /// What the next [open] completes with. Null leaves it pending.
  LinkOpening? opening;

  /// The timeout of each [open].
  final List<Duration> timeouts = [];

  // The test's tear-down closes it.
  // ignore: close_sinks
  final StreamController<String> deviceInfoController =
      StreamController<String>.broadcast();

  @override
  Future<LinkOpening> open({required Duration timeout}) {
    _calls.add('open');
    timeouts.add(timeout);
    final outcome = opening;

    return outcome == null
        ? Completer<LinkOpening>().future
        : Future.value(outcome);
  }

  @override
  void close() => _calls.add('close');

  @override
  Stream<String> get deviceInfo => deviceInfoController.stream;
}

const _url = 'ws://controller';
const _timeout = Duration(seconds: 30);

/// @spec §spec:backend-detection — the connection bloc knows no
/// controller's wire protocol and names no backend. It opens and closes a
/// link through one port, and a connected state carries the backend the
/// link opened with.
void main() {
  late MockTransportService transport;
  late List<String> calls;
  late _ScriptedLinkSessions links;
  late EventJournal journal;
  late ConnectionBloc bloc;

  setUpAll(() => registerFallbackValue(UserTaskSource.cncCommunication));

  setUp(() {
    transport = MockTransportService();
    calls = [];
    links = _ScriptedLinkSessions(calls);
    journal = EventJournal();
    when(() => transport.connect(any())).thenAnswer((_) async {
      calls.add('transport connect');
    });
    when(() => transport.disconnect()).thenAnswer((_) async {
      calls.add('transport disconnect');
    });
    when(() => transport.isConnected).thenReturn(true);
    when(
      () => transport.connectionStateStream,
    ).thenAnswer((_) => const Stream<bool>.empty());
    bloc = ConnectionBloc(
      transportService: transport,
      linkSessions: links,
      eventJournal: journal,
      handshakeTimeout: _timeout,
    );
  });

  tearDown(() async {
    await bloc.close();
    await links.deviceInfoController.close();
    await journal.close();
  });

  LinkOpened opened(ControllerBackend backend) => LinkOpened(
    backend: backend,
    machineStatus: MachineStatus.idle,
    commandAccessVerified: true,
  );

  test('on connect, opens the link once the socket is open, with its '
      'handshake timeout, and sends nothing itself', () async {
    bloc.add(const ConnectRequested(_url));
    await bloc.stream.firstWhere((state) => state is CncProbing);
    await pumpEventQueue();

    expect(calls, ['transport connect', 'open']);
    expect(links.timeouts, [_timeout]);
    verifyNever(() => transport.sendRawBytes(any()));
    verifyNever(() => transport.sendMessage(any()));
  });

  for (final backend in ControllerBackend.values) {
    test('a link that opens as ${backend.name} connects as '
        '${backend.name}', () async {
      links.opening = opened(backend);

      bloc.add(const ConnectRequested(_url));
      final connected = await bloc.stream.firstWhere(
        (state) => state is CncConnected,
      );

      expect(
        connected,
        isA<CncConnected>().having((s) => s.backend, 'backend', backend),
      );
    });
  }

  test('carries the device identity the handshake learned', () async {
    links.opening = const LinkOpened(
      backend: ControllerBackend.linuxCnc,
      machineStatus: MachineStatus.idle,
      commandAccessVerified: true,
      deviceInfo: 'a controller',
    );

    bloc.add(const ConnectRequested(_url));
    final connected = await bloc.stream.firstWhere(
      (state) => state is CncConnected,
    );

    expect((connected as CncConnected).deviceInfo, 'a controller');
  });

  test('skips the verifying phase for a link whose command access was '
      'not verified', () async {
    links.opening = const LinkOpened(
      backend: ControllerBackend.grblHal,
      machineStatus: MachineStatus.alarm,
      commandAccessVerified: false,
    );
    final states = <CncConnectionState>[];
    final sub = bloc.stream.listen(states.add);

    bloc.add(const ConnectRequested(_url));
    await bloc.stream.firstWhere((state) => state is CncConnected);

    expect(states.whereType<CncVerifyingAccess>(), isEmpty);
    await sub.cancel();
  });

  group('a link that does not open', () {
    for (final reason in ConnectionErrorReason.values) {
      test('for ${reason.name} ends in error with that reason, closes the '
          'link, and tells the operator', () async {
        links.opening = LinkOpenFailed(reason);

        bloc.add(const ConnectRequested(_url));
        final ended = await bloc.stream.firstWhere(
          (state) => state is CncConnectionError,
        );

        expect((ended as CncConnectionError).reason, reason);
        expect(calls, [
          'transport connect',
          'open',
          'close',
          'transport disconnect',
        ]);
        final reported = journal.state.entries.single.event;
        expect(reported.needsAttention, isTrue);
        expect(reported.summary, startsWith('Connection failed: '));
      });
    }

    /// @spec §spec:backend-detection — two backends that identify the
    /// same message end the connection in error.
    test('for a controller two backends identified says it was not '
        'identified', () async {
      links.opening = const LinkOpenFailed(
        ConnectionErrorReason.ambiguousController,
      );

      bloc.add(const ConnectRequested(_url));
      await bloc.stream.firstWhere((state) => state is CncConnectionError);

      expect(
        journal.state.entries.single.event.summary,
        'Connection failed: Controller not identified — it answers as '
        'more than one kind of controller',
      );
    });
  });

  group('once connected', () {
    setUp(() async {
      links.opening = opened(ControllerBackend.grblHal);
      bloc.add(const ConnectRequested(_url));
      await bloc.stream.firstWhere((state) => state is CncConnected);
      calls.clear();
    });

    test('a disconnect closes the link before it closes the socket', () async {
      bloc.add(const DisconnectRequested());
      await bloc.stream.firstWhere((state) => state is CncDisconnected);

      expect(calls, ['close', 'transport disconnect']);
    });

    test('shows the device identity the link reports', () async {
      links.deviceInfoController.add('a board');
      final shown = await bloc.stream.firstWhere(
        (state) => state is CncConnected && state.deviceInfo != null,
      );

      expect((shown as CncConnected).deviceInfo, 'a board');
    });

    test('stops following the device identity once disconnected', () async {
      bloc.add(const DisconnectRequested());
      await bloc.stream.firstWhere((state) => state is CncDisconnected);

      expect(links.deviceInfoController.hasListener, isFalse);
    });
  });
}
