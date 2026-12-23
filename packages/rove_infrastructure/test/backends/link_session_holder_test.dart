import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:test/test.dart';

class _MockTransport extends Mock implements TransportService {}

const _timeout = Duration(seconds: 3);

void main() {
  late _MockTransport transport;
  late StreamController<String> frames;
  late StubControllerBackendDriver grblHal;
  late StubControllerBackendDriver linuxCnc;
  late LinkSessionHolder holder;

  /// A holder over two stub drivers: grblHAL identifies a frame that
  /// holds `g`, and LinuxCNC one that holds `l`.
  LinkSessionHolder holderWith({
    Future<BackendHandshakeResult> Function(Duration timeout)? grblHalHandshake,
    String? Function(String message)? grblHalDeviceInfo,
  }) {
    grblHal = StubControllerBackendDriver(
      ControllerBackend.grblHal,
      identificationPrompt: const BinaryWireCommand([0x87]),
      identifies: (frame) => frame.contains('g'),
      handshake: grblHalHandshake,
      deviceInfoFrom: grblHalDeviceInfo,
    );
    linuxCnc = StubControllerBackendDriver(
      ControllerBackend.linuxCnc,
      identifies: (frame) => frame.contains('l'),
    );

    return LinkSessionHolder(
      drivers: ControllerBackendDrivers([grblHal, linuxCnc]),
      transport: transport,
    );
  }

  setUp(() {
    transport = _MockTransport();
    frames = StreamController<String>.broadcast(sync: true);
    when(() => transport.messageStream).thenAnswer((_) => frames.stream);
    when(() => transport.sendRawBytes(any())).thenReturn(null);
    when(() => transport.sendMessage(any())).thenReturn(null);
    holder = holderWith();
  });

  tearDown(() async {
    holder.dispose();
    await frames.close();
  });

  /// @spec §spec:backend-detection — the ports above the seam behave as
  /// on a closed link while no session exists.
  group('with no link open', () {
    test('holds no session, follows no transport, and drops a frame', () {
      holder.receive('g');

      expect(holder.session, isNull);
      expect(holder.connected, isNull);
      expect(frames.hasListener, isFalse);
      expect(grblHal.sessions, isEmpty);
      expect(grblHal.fingerprints, 0);
    });

    test('a close does nothing', () {
      holder.close();

      expect(holder.session, isNull);
    });
  });

  /// @spec §spec:backend-detection — the probe owns the link from the
  /// moment its transport opens until a backend identifies the peer.
  group('while the probe owns the link', () {
    test('sends the drivers\' prompts and nothing else', () {
      unawaited(holder.open(timeout: _timeout));

      verify(() => transport.sendRawBytes([0x87])).called(1);
      verifyNever(() => transport.sendMessage(any()));
      holder.close();
    });

    test('gives what the transport carries to every fingerprint, and to '
        'no backend', () {
      unawaited(holder.open(timeout: _timeout));

      frames
        ..add('x')
        ..add('y');

      expect(grblHal.fingerprinted, ['x', 'y']);
      expect(linuxCnc.fingerprinted, ['x', 'y']);
      expect(holder.session, isNull);
      expect(holder.connected, isNull);
      expect(grblHal.sessions, isEmpty);
      expect(linuxCnc.sessions, isEmpty);
      holder.close();
    });

    test('builds each link\'s fingerprints anew', () async {
      unawaited(holder.open(timeout: _timeout));
      holder.close();
      unawaited(holder.open(timeout: _timeout));

      expect(grblHal.fingerprints, 2);
      holder.close();
    });
  });

  /// @spec §spec:backend-detection — when a fingerprint identifies the
  /// peer, its driver builds the link's session, which receives the
  /// identifying message and everything after it and completes the
  /// handshake.
  group('when a fingerprint identifies the peer', () {
    test('builds the session of that driver alone', () async {
      final opening = holder.open(timeout: _timeout);
      frames.add('l-hello');

      expect(await opening, isA<LinkOpened>());
      expect(holder.session, same(linuxCnc.sessions.single));
      expect(grblHal.sessions, isEmpty);
    });

    test('gives the session the identifying message and every frame '
        'after it, and none before it', () async {
      final opening = holder.open(timeout: _timeout);
      frames
        ..add('before')
        ..add('l-hello')
        ..add('after');
      await opening;
      frames.add('later');

      final framer =
          linuxCnc.sessions.single.protocolService as PassThroughFramer;
      expect(framer.received, ['l-hello', 'after', 'later']);
    });

    test(
      'gives no fingerprint a frame once a session holds the link',
      () async {
        final opening = holder.open(timeout: _timeout);
        frames.add('l-hello');
        await opening;

        frames.add('g');

        expect(grblHal.fingerprinted, ['l-hello']);
        expect(grblHal.sessions, isEmpty);
      },
    );

    test('starts the handshake before the session reads the identifying '
        'message', () async {
      final order = <String>[];
      holder =
          holderWith(
            grblHalHandshake: (_) async {
              order.add('handshake');
              return const BackendHandshakeConnected(
                MachineStatus.idle,
                commandAccessVerified: true,
              );
            },
          )..onOpened(
            (session) => session.protocolService.messageStream.listen(
              (message) => order.add('message $message'),
            ),
          );

      final opening = holder.open(timeout: _timeout);
      frames.add('g');
      await opening;

      expect(order, ['handshake', 'message g']);
    });

    test('gives the handshake the timeout the link was opened with', () async {
      final opening = holder.open(timeout: const Duration(seconds: 7));
      frames.add('g');
      await opening;

      expect(grblHal.sessions.single.handshakes, [const Duration(seconds: 7)]);
    });

    test('opens the link as the session\'s backend, with what the '
        'handshake found', () async {
      holder = holderWith(
        grblHalHandshake: (_) async => const BackendHandshakeConnected(
          MachineStatus.alarm,
          commandAccessVerified: false,
          deviceInfo: 'a controller',
        ),
      );

      final opening = holder.open(timeout: _timeout);
      frames.add('g');

      expect(
        await opening,
        isA<LinkOpened>()
            .having((o) => o.backend, 'backend', ControllerBackend.grblHal)
            .having((o) => o.machineStatus, 'status', MachineStatus.alarm)
            .having((o) => o.commandAccessVerified, 'verified', isFalse)
            .having((o) => o.deviceInfo, 'device info', 'a controller'),
      );
    });

    test('reads as connected only once the handshake has connected '
        'it', () async {
      final handshake = Completer<BackendHandshakeResult>();
      holder = holderWith(grblHalHandshake: (_) => handshake.future);

      final opening = holder.open(timeout: _timeout);
      frames.add('g');
      expect(holder.session, isNotNull);
      expect(holder.connected, isNull);

      handshake.complete(
        const BackendHandshakeConnected(
          MachineStatus.idle,
          commandAccessVerified: true,
        ),
      );
      await opening;

      expect(holder.connected, same(holder.session));
    });
  });

  /// @spec §spec:backend-detection — a session whose handshake fails is
  /// disposed, and the connection ends in error.
  group('when the handshake fails', () {
    test('disposes the session and reports the handshake\'s reason', () async {
      holder = holderWith(
        grblHalHandshake: (_) async =>
            const BackendHandshakeFailed(ConnectionErrorReason.anotherSender),
      );

      final opening = holder.open(timeout: _timeout);
      frames.add('g');

      expect(
        await opening,
        isA<LinkOpenFailed>().having(
          (o) => o.reason,
          'reason',
          ConnectionErrorReason.anotherSender,
        ),
      );
      expect(grblHal.sessions.single.disposed, isTrue);
      expect(holder.session, isNull);
      expect(frames.hasListener, isFalse);
    });
  });

  /// @spec §spec:backend-detection — when more than one fingerprint
  /// identifies the same message, the probe builds no session and the
  /// connection ends in error.
  group('when two fingerprints identify the same message', () {
    test('builds no session and fails as an ambiguous controller', () async {
      final opening = holder.open(timeout: _timeout);
      frames.add('gl');

      expect(
        await opening,
        isA<LinkOpenFailed>().having(
          (o) => o.reason,
          'reason',
          ConnectionErrorReason.ambiguousController,
        ),
      );
      expect(grblHal.sessions, isEmpty);
      expect(linuxCnc.sessions, isEmpty);
      expect(holder.session, isNull);
    });

    test('gives no backend the frames that follow', () async {
      final opening = holder.open(timeout: _timeout);
      frames.add('gl');
      await opening;

      frames.add('g');
      holder.receive('g');

      expect(grblHal.sessions, isEmpty);
      expect(grblHal.fingerprinted, ['gl']);
    });
  });

  /// @spec §spec:backend-detection — silence is a single connection
  /// timeout.
  group('when no fingerprint identifies the peer in time', () {
    test('fails as no response when the peer sent nothing', () {
      fakeAsync((time) {
        LinkOpening? outcome;
        unawaited(
          holder.open(timeout: _timeout).then((opening) => outcome = opening),
        );

        time.elapse(_timeout - const Duration(milliseconds: 1));
        expect(outcome, isNull);
        time.elapse(const Duration(milliseconds: 1));

        expect(
          outcome,
          isA<LinkOpenFailed>().having(
            (o) => o.reason,
            'reason',
            ConnectionErrorReason.noResponse,
          ),
        );
        expect(frames.hasListener, isFalse);
      });
    });

    test('fails as another sender when the peer sent traffic nobody '
        'identified', () {
      fakeAsync((time) {
        LinkOpening? outcome;
        unawaited(
          holder.open(timeout: _timeout).then((opening) => outcome = opening),
        );
        frames.add('ok\r\n');

        time.elapse(_timeout);

        expect(
          outcome,
          isA<LinkOpenFailed>().having(
            (o) => o.reason,
            'reason',
            ConnectionErrorReason.anotherSender,
          ),
        );
      });
    });

    test('gives a frame that arrives after the timeout to no one', () {
      fakeAsync((time) {
        unawaited(holder.open(timeout: _timeout));
        time.elapse(_timeout);

        holder.receive('g');

        expect(grblHal.sessions, isEmpty);
        expect(grblHal.fingerprinted, isEmpty);
      });
    });
  });

  /// @spec §spec:backend-detection — when the link closes its session is
  /// disposed, and the next link gets a session of its own.
  group('when the link closes', () {
    Future<StubBackendSession> openGrblHal() async {
      final opening = holder.open(timeout: _timeout);
      frames.add('g');
      await opening;

      return grblHal.sessions.last;
    }

    test('disposes the session and stops following the transport', () async {
      final session = await openGrblHal();

      holder.close();

      expect(session.disposed, isTrue);
      expect(holder.session, isNull);
      expect(holder.connected, isNull);
      expect(frames.hasListener, isFalse);
    });

    test('drops a frame that arrives afterwards', () async {
      final session = await openGrblHal();
      holder.close();

      holder.receive('late');

      expect((session.protocolService as PassThroughFramer).received, ['g']);
      expect(grblHal.sessions, hasLength(1));
    });

    test('gives the next link a session of its own', () async {
      final first = await openGrblHal();
      holder.close();

      final second = await openGrblHal();

      expect(second, isNot(same(first)));
      expect(second.disposed, isFalse);
      expect(holder.session, same(second));
    });

    test('gives a link to another backend that backend\'s session', () async {
      await openGrblHal();
      holder.close();

      final opening = holder.open(timeout: _timeout);
      frames.add('l-hello');
      await opening;

      expect(holder.session?.backend, ControllerBackend.linuxCnc);
    });

    test('ends an attempt that was still probing, at once', () async {
      final opening = holder.open(timeout: _timeout);

      holder.close();

      expect(await opening, isA<LinkOpenFailed>());
      expect(grblHal.sessions, isEmpty);
    });

    test('ends an attempt whose session was still in its handshake, and '
        'leaves a later link alone when that handshake ends', () async {
      final stalled = Completer<BackendHandshakeResult>();
      var handshakes = 0;
      holder = holderWith(
        grblHalHandshake: (_) => handshakes++ == 0
            ? stalled.future
            : Future.value(
                const BackendHandshakeConnected(
                  MachineStatus.idle,
                  commandAccessVerified: true,
                ),
              ),
      );
      final first = holder.open(timeout: _timeout);
      frames.add('g');
      await pumpEventQueue();
      holder.close();
      expect(grblHal.sessions.single.disposed, isTrue);

      final second = holder.open(timeout: _timeout);
      frames.add('g');
      expect(await second, isA<LinkOpened>());

      stalled.complete(
        const BackendHandshakeFailed(ConnectionErrorReason.anotherSender),
      );
      expect(await first, isA<LinkOpenFailed>());
      expect(holder.connected, same(grblHal.sessions.last));
      expect(grblHal.sessions.last.disposed, isFalse);
    });

    test('an open on an open link closes it first', () async {
      final first = await openGrblHal();

      final second = await openGrblHal();

      expect(first.disposed, isTrue);
      expect(holder.session, same(second));
    });
  });

  group('the device identity a connected controller reports', () {
    setUp(() {
      holder = holderWith(
        grblHalDeviceInfo: (message) =>
            message.startsWith('id:') ? message.substring(3) : null,
      );
    });

    test('is passed on from the session\'s messages, after the '
        'handshake', () async {
      final reported = <String>[];
      final sub = holder.deviceInfo.listen(reported.add);
      final opening = holder.open(timeout: _timeout);
      frames.add('g id:first');
      await opening;

      frames
        ..add('id:board')
        ..add('ok');
      await pumpEventQueue();

      expect(reported, ['board']);
      await sub.cancel();
    });

    test('stops with the link', () async {
      final reported = <String>[];
      final sub = holder.deviceInfo.listen(reported.add);
      final opening = holder.open(timeout: _timeout);
      frames.add('g');
      await opening;

      holder.close();
      frames.add('id:board');
      holder.receive('id:board');
      await pumpEventQueue();

      expect(reported, isEmpty);
      await sub.cancel();
    });
  });

  /// The ports follow each session through these calls: a port
  /// subscribes to a session's streams before the session sees traffic,
  /// and reads what a session holds before it is disposed.
  group('tells its listeners', () {
    test('of a session before it reads the identifying message, and '
        'before it is disposed', () async {
      final events = <String>[];
      holder
        ..onOpened((session) {
          final framer = session.protocolService as PassThroughFramer;
          events.add('opened, read ${framer.received}');
        })
        ..onClosing((session) {
          final stub = session as StubBackendSession;
          events.add('closing, disposed=${stub.disposed}');
        });

      final opening = holder.open(timeout: _timeout);
      frames.add('g');
      await opening;
      holder.close();

      expect(events, ['opened, read []', 'closing, disposed=false']);
    });
  });

  /// A port is built when the composition root first needs it, which can
  /// be after a link opened. It follows that link as it would have had it
  /// been built first.
  test('gives a listener registered on an open link the session that '
      'holds it, at once', () {
    final session = holder.adopt(ControllerBackend.grblHal);
    final given = <BackendSession>[];

    holder.onOpened(given.add);

    expect(given, [session]);
  });

  test('gives a listener registered with no link open nothing until a '
      'session is built', () {
    final given = <BackendSession>[];
    holder.onOpened(given.add);
    expect(given, isEmpty);

    final session = holder.adopt(ControllerBackend.linuxCnc);

    expect(given, [session]);
  });

  group('a session a test adopts', () {
    test('holds the link as connected, with no probe and no '
        'handshake', () {
      final session = holder.adopt(ControllerBackend.linuxCnc);

      expect(holder.session, same(session));
      expect(holder.connected, same(session));
      expect(linuxCnc.sessions.single.handshakes, isEmpty);
      expect(linuxCnc.fingerprints, 0);
    });

    test('can hold the link before it reads as connected', () {
      holder.adopt(ControllerBackend.grblHal, connected: false);

      expect(holder.session, isNotNull);
      expect(holder.connected, isNull);
    });
  });
}
