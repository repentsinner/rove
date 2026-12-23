import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';

import 'package:rove_application/src/blocs/connection/connection_bloc.dart';
import 'package:rove_application/src/blocs/event_journal/event_journal.dart';
import 'package:rove_infrastructure/testing.dart';

/// Idle status snapshot as the bridge serializes it.
String _idleSnapshotFrame() =>
    jsonEncode(LinuxCncScenarios.idle().toProto3Json());

class MockTransportService extends Mock implements TransportService {}

/// @spec §spec:backend-detection — backend detection: the probe gives what
/// the link carries to each backend's fingerprint, and the first
/// identifying message opens that backend's session. The grblHAL welcome
/// banner identifies grblHAL, whose handshake then completes on the
/// following status report.
void main() {
  late MockTransportService mockTransport;
  late TestBackends backends;
  late EventJournal journal;

  /// What the controller sends: a grblHAL line, which the transport
  /// carries as a frame that ends the line, or a bridge frame, which it
  /// carries as it is.
  late StreamController<String> protocolMessageController;

  const testUrl = 'ws://192.168.1.100:81';
  const shortTimeout = Duration(milliseconds: 100);

  setUpAll(() {
    registerFallbackValue(UserTaskSource.cncCommunication);
    registerFallbackValue(
      UserTask(
        id: 'test',
        type: .error,
        source: .cncCommunication,
        title: 'test',
        description: 'test',
        defaultAction: dismissAction,
      ),
    );
  });

  setUp(() {
    mockTransport = MockTransportService();
    journal = EventJournal();
    protocolMessageController = StreamController<String>.broadcast();

    when(() => mockTransport.messageStream).thenAnswer(
      (_) => protocolMessageController.stream.map(
        (message) => message.startsWith('{') ? message : '$message\r\n',
      ),
    );
    when(() => mockTransport.connect(any())).thenAnswer((_) async {});
    when(() => mockTransport.sendRawBytes(any())).thenReturn(null);
    when(() => mockTransport.sendMessage(any())).thenReturn(null);
    when(() => mockTransport.disconnect()).thenAnswer((_) async {});
    when(() => mockTransport.isConnected).thenReturn(true);
    when(
      () => mockTransport.connectionStateStream,
    ).thenAnswer((_) => const Stream<bool>.empty());
  });

  tearDown(() async {
    await protocolMessageController.close();
    await journal.close();
  });

  /// A bloc over the app's own drivers and the holder of their sessions.
  ConnectionBloc buildBloc() {
    late final ConnectionBloc bloc;
    backends = TestBackends(link: () => bloc, transport: mockTransport);
    bloc = ConnectionBloc(
      transportService: mockTransport,
      linkSessions: backends.linkSessions,
      eventJournal: journal,
      handshakeTimeout: shortTimeout,
    );

    return bloc;
  }

  group('backend detection (§spec:backend-detection)', () {
    blocTest<ConnectionBloc, CncConnectionState>(
      'welcome banner opens a grblHAL session, which connects',
      build: buildBloc,
      act: (bloc) {
        bloc.add(const ConnectRequested(testUrl));
        Future.delayed(const Duration(milliseconds: 10), () {
          // Banner identifies grblHAL (routing input), status report
          // completes phase 2, [VER] confirms command access.
          protocolMessageController.add("GrblHAL 1.1f ['\$' for help]");
          protocolMessageController.add('<Idle|MPos:0.000,0.000,0.000>');
          protocolMessageController.add('[VER:3.0.0]');
        });
      },
      wait: const Duration(milliseconds: 300),
      expect: () => [
        const CncTcpConnecting(url: testUrl),
        const CncProbing(url: testUrl),
        const CncVerifyingAccess(url: testUrl),
        isA<CncConnected>().having(
          (s) => s.machineStatus,
          'machineStatus',
          MachineStatus.idle,
        ),
      ],
    );

    blocTest<ConnectionBloc, CncConnectionState>(
      'bridge hello opens a LinuxCNC session, which connects',
      build: buildBloc,
      act: (bloc) {
        bloc.add(const ConnectRequested(testUrl));
        Future.delayed(const Duration(milliseconds: 10), () {
          // Hello identifies LinuxCNC (routing input, §spec:backend-detection); the
          // strategy selects v1 and connects on the first snapshot.
          protocolMessageController.add(
            '{"type":"hello","server":"linuxcnc-ws",'
            '"server_version":"0.1.0","linuxcnc_version":"2.9.8",'
            '"protocol_versions":[1]}',
          );
          protocolMessageController.add(
            '{"type":"version_selected","protocol_version":1}',
          );
          protocolMessageController.add(_idleSnapshotFrame());
        });
      },
      wait: const Duration(milliseconds: 300),
      expect: () => [
        const CncTcpConnecting(url: testUrl),
        const CncProbing(url: testUrl),
        const CncVerifyingAccess(url: testUrl),
        isA<CncConnected>()
            .having((s) => s.backend, 'backend', ControllerBackend.linuxCnc)
            .having((s) => s.machineStatus, 'machineStatus', MachineStatus.idle)
            .having((s) => s.deviceInfo, 'deviceInfo', 'LinuxCNC 2.9.8'),
      ],
    );

    blocTest<ConnectionBloc, CncConnectionState>(
      'unidentifiable chatter only -> Error(anotherSender)',
      build: buildBloc,
      act: (bloc) {
        bloc.add(const ConnectRequested(testUrl));
        Future.delayed(const Duration(milliseconds: 10), () {
          // Messages that identify no backend: routing times out.
          protocolMessageController.add('[MSG:Some chatter]');
          protocolMessageController.add('ok');
        });
      },
      wait: const Duration(milliseconds: 300),
      expect: () => [
        const CncTcpConnecting(url: testUrl),
        const CncProbing(url: testUrl),
        isA<CncConnectionError>().having(
          (s) => s.reason,
          'reason',
          ConnectionErrorReason.anotherSender,
        ),
      ],
    );
  });

  /// @spec §spec:backend-detection — the session is the record of which
  /// backend holds the link, and a connected state carries its session's
  /// backend.
  group('the session that holds the link', () {
    const hello =
        '{"type":"hello","server":"linuxcnc-ws",'
        '"server_version":"0.1.0","linuxcnc_version":"2.9.8",'
        '"protocol_versions":[1]}';

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 10));

    test('does not exist before a message identifies a backend', () async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      expect(backends.linkSessions.session, isNull);

      bloc.add(const ConnectRequested(testUrl));
      await settle();
      expect(bloc.state, isA<CncProbing>());
      expect(backends.linkSessions.session, isNull);

      protocolMessageController.add('[MSG:Some chatter]');
      await settle();
      expect(backends.linkSessions.session, isNull);
    });

    test('exists from the identifying message on, while the handshake '
        'still runs', () async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.add(const ConnectRequested(testUrl));
      await settle();

      protocolMessageController.add(hello);
      await settle();

      expect(bloc.state, isA<CncProbing>());
      expect(
        backends.linkSessions.session?.backend,
        ControllerBackend.linuxCnc,
      );
      expect(backends.linkSessions.connected, isNull);
    });

    test('gives the connected state its backend', () async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.add(const ConnectRequested(testUrl));
      await settle();

      protocolMessageController
        ..add("GrblHAL 1.1f ['\$' for help]")
        ..add('<Idle|MPos:0.000,0.000,0.000>')
        ..add('[VER:3.0.0]');
      await settle();

      expect(
        bloc.state,
        isA<CncConnected>().having(
          (s) => s.backend,
          'backend',
          ControllerBackend.grblHal,
        ),
      );
      expect(
        backends.linkSessions.connected?.backend,
        ControllerBackend.grblHal,
      );
    });

    test('is disposed by a disconnect', () async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.add(const ConnectRequested(testUrl));
      await settle();
      protocolMessageController.add(hello);
      await settle();
      final session = backends.linkSessions.session!;

      bloc.add(const DisconnectRequested());
      await settle();

      expect(bloc.state, isA<CncDisconnected>());
      expect(backends.linkSessions.session, isNull);
      await expectLater(session.protocolService.messageStream, emitsDone);
    });

    test('is disposed when its handshake fails', () async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.add(const ConnectRequested(testUrl));
      await settle();
      // The hello opens the session, and nothing completes the handshake.
      protocolMessageController.add(hello);
      await settle();
      final session = backends.linkSessions.session!;
      await Future<void>.delayed(shortTimeout * 3);

      expect(bloc.state, isA<CncConnectionError>());
      expect(backends.linkSessions.session, isNull);
      await expectLater(session.protocolService.messageStream, emitsDone);
    });

    test('of the next link is another one', () async {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.add(const ConnectRequested(testUrl));
      await settle();
      protocolMessageController.add(hello);
      await settle();
      final first = backends.linkSessions.session;
      bloc.add(const DisconnectRequested());
      await settle();

      bloc.add(const ConnectRequested(testUrl));
      await settle();
      protocolMessageController.add("GrblHAL 1.1f ['\$' for help]");
      await settle();

      final second = backends.linkSessions.session;
      expect(second, isNotNull);
      expect(second, isNot(same(first)));
      expect(second?.backend, ControllerBackend.grblHal);
    });
  });
}
