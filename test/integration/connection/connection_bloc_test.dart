import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:rove_application/src/blocs/connection/connection_bloc.dart';
import 'package:rove_application/src/blocs/event_journal/event_journal.dart';
import 'package:rove_infrastructure/testing.dart';

class MockTransportService extends Mock implements TransportService {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

void main() {
  late MockTransportService mockTransport;
  late EventJournal journal;

  /// How many events the bloc published that ask for the operator's
  /// attention.
  int attentionEvents() =>
      journal.state.entries.where((entry) => entry.event.needsAttention).length;

  /// The lines the controller sends. The transport carries each as a
  /// frame that ends the line.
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
      (_) => protocolMessageController.stream.map((line) => '$line\r\n'),
    );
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

  /// A bloc over the app's own drivers and the holder of their sessions,
  /// so the link opens as it does in the app: the probe prompts and reads
  /// the transport, and the identified backend's session completes the
  /// handshake.
  ConnectionBloc buildBloc({Duration timeout = shortTimeout}) {
    late final ConnectionBloc bloc;
    bloc = ConnectionBloc(
      transportService: mockTransport,
      linkSessions: TestBackends(
        link: () => bloc,
        transport: mockTransport,
      ).linkSessions,
      eventJournal: journal,
      handshakeTimeout: timeout,
    );

    return bloc;
  }

  group('ConnectionBloc', () {
    test('initial state is CncDisconnected', () {
      final bloc = buildBloc();
      expect(bloc.state, isA<CncDisconnected>());
      bloc.close();
    });

    group('transition table audit', () {
      /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
      test('valid transitions match spec', () {
        const url = 'ws://test';

        // Disconnected -> TcpConnecting only
        expect(
          ConnectionBloc.isValidTransition(
            const CncDisconnected(),
            const CncTcpConnecting(url: url),
          ),
          isTrue,
        );
        expect(
          ConnectionBloc.isValidTransition(
            const CncDisconnected(),
            const CncProbing(url: url),
          ),
          isFalse,
        );

        // TcpConnecting -> Probing, ConnectionError, Disconnected
        expect(
          ConnectionBloc.isValidTransition(
            const CncTcpConnecting(url: url),
            const CncProbing(url: url),
          ),
          isTrue,
        );
        expect(
          ConnectionBloc.isValidTransition(
            const CncTcpConnecting(url: url),
            const CncConnectionError(reason: .noResponse),
          ),
          isTrue,
        );
        expect(
          ConnectionBloc.isValidTransition(
            const CncTcpConnecting(url: url),
            const CncDisconnected(),
          ),
          isTrue,
        );

        // Probing -> VerifyingAccess, Connected, ConnectionError, Disconnected
        expect(
          ConnectionBloc.isValidTransition(
            const CncProbing(url: url),
            const CncVerifyingAccess(url: url),
          ),
          isTrue,
        );
        expect(
          ConnectionBloc.isValidTransition(
            const CncProbing(url: url),
            const CncConnected(
              url: url,
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.grblHal,
            ),
          ),
          isTrue,
        );

        // VerifyingAccess -> Connected, ConnectionError, Disconnected
        expect(
          ConnectionBloc.isValidTransition(
            const CncVerifyingAccess(url: url),
            const CncConnected(
              url: url,
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.grblHal,
            ),
          ),
          isTrue,
        );

        // Connected -> Disconnected only
        expect(
          ConnectionBloc.isValidTransition(
            const CncConnected(
              url: url,
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.grblHal,
            ),
            const CncDisconnected(),
          ),
          isTrue,
        );
        expect(
          ConnectionBloc.isValidTransition(
            const CncConnected(
              url: url,
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.grblHal,
            ),
            const CncTcpConnecting(url: url),
          ),
          isFalse,
        );

        // ConnectionError -> TcpConnecting, Disconnected
        expect(
          ConnectionBloc.isValidTransition(
            const CncConnectionError(reason: .noResponse),
            const CncTcpConnecting(url: url),
          ),
          isTrue,
        );
        expect(
          ConnectionBloc.isValidTransition(
            const CncConnectionError(reason: .noResponse),
            const CncDisconnected(),
          ),
          isTrue,
        );
      });
    });

    group('happy path (Idle)', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'Connect -> TcpConnecting -> Probing -> VerifyingAccess -> Connected(Idle)',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          // Phase 2: status report → detects Idle
          // Phase 3: $I response → confirms command access
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add('<Idle|MPos:0.000,0.000,0.000>');
            protocolMessageController.add('[VER:3.0.0]');
          });
        },
        wait: const Duration(milliseconds: 200),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          const CncVerifyingAccess(url: testUrl),
          isA<CncConnected>()
              .having((s) => s.url, 'url', testUrl)
              .having(
                (s) => s.machineStatus,
                'machineStatus',
                MachineStatus.idle,
              ),
        ],
        verify: (_) {
          verify(() => mockTransport.connect(testUrl)).called(1);
          verify(() => mockTransport.sendRawBytes(any())).called(1);
          verify(() => mockTransport.sendMessage(any())).called(1);
        },
      );
    });

    group('socket closed by the time the handshake finishes', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'ends as Error(transportFailed), never Connected',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
          when(() => mockTransport.isConnected).thenReturn(false);
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add('<Idle|MPos:0.000,0.000,0.000>');
            protocolMessageController.add('[VER:3.0.0]');
          });
        },
        wait: const Duration(milliseconds: 200),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          isA<CncConnectionError>().having(
            (s) => s.reason,
            'reason',
            ConnectionErrorReason.transportFailed,
          ),
        ],
      );
    });

    group('alarm path', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'Probing -> Connected(Alarm) — skips VerifyingAccess',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add('<Alarm|MPos:0.000,0.000,0.000>');
          });
        },
        wait: const Duration(milliseconds: 200),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          isA<CncConnected>().having(
            (s) => s.machineStatus,
            'machineStatus',
            MachineStatus.alarm,
          ),
        ],
        verify: (_) {
          // $I should NOT be sent for Alarm (command access blocked)
          verifyNever(() => mockTransport.sendMessage(any()));
        },
      );
    });

    group('hold path', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'Probing -> Connected(Hold) — skips VerifyingAccess',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add('<Hold|MPos:0.000,0.000,0.000>');
          });
        },
        wait: const Duration(milliseconds: 200),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          isA<CncConnected>().having(
            (s) => s.machineStatus,
            'machineStatus',
            MachineStatus.hold,
          ),
        ],
        verify: (_) {
          verifyNever(() => mockTransport.sendMessage(any()));
        },
      );
    });

    group('another sender', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        r'status ok but no $I response -> Error(anotherSender)',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          // Status report arrives (Idle) → $I sent automatically
          // No $I response → times out as anotherSender
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add('<Idle|MPos:0.000,0.000,0.000>');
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
        verify: (_) {
          expect(protocolMessageController.hasListener, isFalse);
          verify(() => mockTransport.disconnect()).called(1);
          expect(attentionEvents(), 1);
        },
      );
    });

    group('no response', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'timeout with no messages -> Error(noResponse)',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          // No messages → phase 2 times out
        },
        wait: const Duration(milliseconds: 300),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          isA<CncConnectionError>().having(
            (s) => s.reason,
            'reason',
            ConnectionErrorReason.noResponse,
          ),
        ],
        verify: (_) {
          expect(protocolMessageController.hasListener, isFalse);
          verify(() => mockTransport.disconnect()).called(1);
          expect(attentionEvents(), 1);
        },
      );
    });

    group('no response with welcome banner only', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'welcome banner but no status report -> Error(anotherSender)',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          // Welcome banner arrives but no status report
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add("GrblHAL 1.1f ['\$' for help]");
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

    /// @spec §spec:connection-lifecycle — a superseded connect attempt
    /// emits nothing and tears down nothing of a later attempt.
    group('disconnect during the TCP connect', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'ends as Disconnected, and the attempt starts no protocol',
        setUp: () {
          // The transport connect outlasts the disconnect request.
          when(
            () => mockTransport.connect(any()),
          ).thenAnswer((_) => Future.delayed(const Duration(milliseconds: 50)));
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            bloc.add(const DisconnectRequested());
          });
        },
        wait: const Duration(milliseconds: 300),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncDisconnected(),
        ],
        verify: (_) {
          expect(protocolMessageController.hasListener, isFalse);
          verifyNever(() => mockTransport.sendRawBytes(any()));
          expect(attentionEvents(), 0);
          // Once for the request, and once for the socket that opened
          // after it with no attempt left to own it.
          verify(() => mockTransport.disconnect()).called(2);
        },
      );
    });

    group('disconnect during the handshake', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'ends as Disconnected and reports no task when the timeout passes',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            bloc.add(const DisconnectRequested());
          });
        },
        wait: const Duration(milliseconds: 300),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          const CncDisconnected(),
        ],
        verify: (_) {
          expect(attentionEvents(), 0);
          verify(() => mockTransport.disconnect()).called(1);
        },
      );

      blocTest<ConnectionBloc, CncConnectionState>(
        'a reconnect within the timeout stays connected over its own socket',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            bloc.add(const DisconnectRequested());
          });
          Future.delayed(const Duration(milliseconds: 20), () {
            bloc.add(const ConnectRequested(testUrl));
          });
          Future.delayed(const Duration(milliseconds: 30), () {
            protocolMessageController.add('<Idle|MPos:0.000,0.000,0.000>');
            protocolMessageController.add('[VER:3.0.0]');
          });
        },
        // Past the first attempt's timeout.
        wait: const Duration(milliseconds: 300),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          const CncDisconnected(),
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          const CncVerifyingAccess(url: testUrl),
          isA<CncConnected>(),
        ],
        verify: (bloc) {
          expect(bloc.state, isA<CncConnected>());
          // The requested disconnect closed the first socket. Nothing
          // closed the second.
          verify(() => mockTransport.disconnect()).called(1);
          expect(attentionEvents(), 0);
        },
      );
    });

    /// @spec §spec:derived-state — the link owns the connection state and
    /// the generation that tells one link from the next.
    group('link generation', () {
      Future<void> open(ConnectionBloc bloc) async {
        bloc.add(const ConnectRequested(testUrl));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        protocolMessageController
          ..add('<Idle|MPos:0.000,0.000,0.000>')
          ..add('[VER:3.0.0]');
        await bloc.stream.firstWhere((state) => state is CncConnected);
      }

      test('is null until a socket opens, and increases with each '
          'link', () async {
        when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        final bloc = buildBloc();
        expect(bloc.connectionState, const CncDisconnected());
        expect(bloc.openLinkGeneration, isNull);

        await open(bloc);
        expect(bloc.connectionState, isA<CncConnected>());
        final first = bloc.openLinkGeneration;
        expect(first, isNotNull);

        bloc.add(const DisconnectRequested());
        await bloc.stream.firstWhere((state) => state is CncDisconnected);
        expect(bloc.openLinkGeneration, isNull);

        await open(bloc);
        expect(bloc.openLinkGeneration, greaterThan(first!));
        await bloc.close();
      });

      test('is the handshake\'s generation from the open socket on', () async {
        when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        final bloc = buildBloc();
        bloc.add(const ConnectRequested(testUrl));
        await bloc.stream.firstWhere((state) => state is CncProbing);
        final probing = bloc.openLinkGeneration;
        expect(probing, isNotNull);

        // The handshake listens a turn after it enters probing.
        await Future<void>.delayed(const Duration(milliseconds: 10));
        protocolMessageController
          ..add('<Idle|MPos:0.000,0.000,0.000>')
          ..add('[VER:3.0.0]');
        await bloc.stream.firstWhere((state) => state is CncConnected);
        expect(bloc.openLinkGeneration, probing);
        await bloc.close();
      });
    });

    /// @spec §spec:connection-lifecycle — the bloc is the sole connect
    /// path, so a request it cannot serve leaves the link it holds alone.
    group('a connect requested while a link is held', () {
      late StreamController<bool> transportState;

      setUp(() {
        transportState = StreamController<bool>.broadcast();
        when(
          () => mockTransport.connectionStateStream,
        ).thenAnswer((_) => transportState.stream);
        when(() => mockTransport.connect(any())).thenAnswer((_) async {});
      });

      tearDown(() => transportState.close());

      void identify() => protocolMessageController
        ..add('<Idle|MPos:0.000,0.000,0.000>')
        ..add('[VER:3.0.0]');

      test('while connected, changes nothing of the open link', () async {
        final bloc = buildBloc();
        final states = <CncConnectionState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const ConnectRequested(testUrl));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        identify();
        await bloc.stream.firstWhere((state) => state is CncConnected);
        final connected = bloc.state;
        final generation = bloc.openLinkGeneration;
        states.clear();

        bloc.add(const ConnectRequested('ws://another:81'));
        // Past the handshake timeout of an attempt, had one started.
        await Future<void>.delayed(shortTimeout * 3);

        expect(states, isEmpty);
        expect(bloc.state, connected);
        expect(bloc.openLinkGeneration, generation);
        verify(() => mockTransport.connect(any())).called(1);
        // The identification prompt went out once, for the open link.
        verify(() => mockTransport.sendRawBytes(any())).called(1);
        verifyNever(() => mockTransport.disconnect());
        expect(attentionEvents(), 0);

        // The open link is still followed: its loss ends the connection.
        transportState.add(false);
        await bloc.stream.firstWhere((state) => state is CncDisconnected);

        await sub.cancel();
        await bloc.close();
      });

      test('during the handshake, leaves the attempt in progress to '
          'finish', () async {
        final bloc = buildBloc();
        final states = <CncConnectionState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const ConnectRequested(testUrl));
        await bloc.stream.firstWhere((state) => state is CncProbing);
        final generation = bloc.openLinkGeneration;

        bloc.add(const ConnectRequested(testUrl));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        identify();
        await bloc.stream.firstWhere((state) => state is CncConnected);

        expect(states, [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          const CncVerifyingAccess(url: testUrl),
          isA<CncConnected>(),
        ]);
        expect(bloc.openLinkGeneration, generation);
        verify(() => mockTransport.connect(any())).called(1);
        verify(() => mockTransport.sendRawBytes(any())).called(1);

        await sub.cancel();
        await bloc.close();
      });

      test('during the handshake, leaves an attempt that fails to report '
          'its failure', () async {
        final bloc = buildBloc();
        bloc.add(const ConnectRequested(testUrl));
        await bloc.stream.firstWhere((state) => state is CncProbing);

        bloc.add(const ConnectRequested(testUrl));
        final ended = await bloc.stream
            .firstWhere((state) => state is CncConnectionError)
            .timeout(shortTimeout * 5);

        expect(
          ended,
          isA<CncConnectionError>().having(
            (s) => s.reason,
            'reason',
            ConnectionErrorReason.noResponse,
          ),
        );
        verify(() => mockTransport.connect(any())).called(1);
        expect(attentionEvents(), 1);
        await bloc.close();
      });

      test('during the TCP connect, opens one socket', () async {
        when(
          () => mockTransport.connect(any()),
        ).thenAnswer((_) => Future.delayed(const Duration(milliseconds: 20)));
        final bloc = buildBloc();
        final states = <CncConnectionState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const ConnectRequested(testUrl));
        await bloc.stream.firstWhere((state) => state is CncTcpConnecting);

        bloc.add(const ConnectRequested(testUrl));
        await bloc.stream.firstWhere((state) => state is CncProbing);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        identify();
        await bloc.stream.firstWhere((state) => state is CncConnected);

        expect(states.whereType<CncTcpConnecting>(), hasLength(1));
        expect(states.whereType<CncProbing>(), hasLength(1));
        verify(() => mockTransport.connect(any())).called(1);

        await sub.cancel();
        await bloc.close();
      });

      test('while the link is being torn down, is dropped, and the '
          'teardown ends disconnected', () async {
        final closing = Completer<void>();
        when(
          () => mockTransport.disconnect(),
        ).thenAnswer((_) => closing.future);
        final bloc = buildBloc();
        bloc.add(const ConnectRequested(testUrl));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        identify();
        await bloc.stream.firstWhere((state) => state is CncConnected);

        bloc.add(const DisconnectRequested());
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(bloc.state, isA<CncConnected>());
        bloc.add(const ConnectRequested(testUrl));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        closing.complete();
        await bloc.stream.firstWhere((state) => state is CncDisconnected);

        await Future<void>.delayed(shortTimeout * 3);
        expect(bloc.state, const CncDisconnected());
        verify(() => mockTransport.connect(any())).called(1);
        await bloc.close();
      });
    });

    /// @spec §spec:connection-lifecycle — a failed handshake releases
    /// what the attempt held.
    group('a handshake that fails', () {
      test('stops following the transport and the messages', () async {
        final transportState = StreamController<bool>.broadcast();
        addTearDown(transportState.close);
        when(
          () => mockTransport.connectionStateStream,
        ).thenAnswer((_) => transportState.stream);
        when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        final bloc = buildBloc();

        bloc.add(const ConnectRequested(testUrl));
        await bloc.stream.firstWhere((state) => state is CncProbing);
        expect(transportState.hasListener, isTrue);
        await bloc.stream.firstWhere((state) => state is CncConnectionError);

        expect(transportState.hasListener, isFalse);
        expect(protocolMessageController.hasListener, isFalse);
        verify(() => mockTransport.disconnect()).called(1);

        // A close of the transport after the failure changes no state.
        final states = <CncConnectionState>[];
        final sub = bloc.stream.listen(states.add);
        transportState.add(false);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(states, isEmpty);

        await sub.cancel();
        await bloc.close();
      });
    });

    group('transport failure', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'transport connect throws -> Error(transportFailed)',
        setUp: () {
          when(
            () => mockTransport.connect(any()),
          ).thenThrow(const TransportException('Connection refused'));
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const ConnectRequested(testUrl)),
        wait: const Duration(milliseconds: 100),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          isA<CncConnectionError>().having(
            (s) => s.reason,
            'reason',
            ConnectionErrorReason.transportFailed,
          ),
        ],
        verify: (_) {
          expect(attentionEvents(), 1);
        },
      );
    });

    group('retry after error', () {
      blocTest<ConnectionBloc, CncConnectionState>(
        'Error -> ConnectRequested -> TcpConnecting succeeds',
        setUp: () {
          when(() => mockTransport.connect(any())).thenAnswer((_) async {});
        },
        build: buildBloc,
        seed: () => const CncConnectionError(reason: .noResponse, url: testUrl),
        act: (bloc) {
          bloc.add(const ConnectRequested(testUrl));
          Future.delayed(const Duration(milliseconds: 10), () {
            protocolMessageController.add('<Idle|MPos:0.000,0.000,0.000>');
            protocolMessageController.add('[VER:3.0.0]');
          });
        },
        wait: const Duration(milliseconds: 200),
        expect: () => [
          const CncTcpConnecting(url: testUrl),
          const CncProbing(url: testUrl),
          const CncVerifyingAccess(url: testUrl),
          isA<CncConnected>()
              .having((s) => s.url, 'url', testUrl)
              .having(
                (s) => s.machineStatus,
                'machineStatus',
                MachineStatus.idle,
              ),
        ],
      );
    });
  });
}
