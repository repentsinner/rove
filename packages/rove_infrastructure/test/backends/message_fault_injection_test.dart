import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_handshake.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_handshake.dart';
import 'package:rove_domain/rove_domain.dart' hide MachineConfiguration, Result;
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_infrastructure/src/repositories/communication_repository_impl.dart';
import 'package:rove_infrastructure/src/services/communication_coordination_service.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

import '../services/communication_coordination_service_test.dart'
    show FakeProtocolService, FakeTransportService;

const String _url = 'ws://controller';

/// A connected session with every collaborator above the transport real:
/// coordination service, message plane and origin router, communication
/// repository, and the backend parsers. Only the transport is a fake, and
/// what the controller sends reaches it through a [FaultyInbound].
class _Session {
  _Session._(this.backend, Map<int, MessageFault> faults) {
    final protocol = FakeProtocolService(transport);
    repository = CommunicationRepositoryImpl(
      coordinationService: CommunicationCoordinationService(
        transportService: transport,
        protocolService: protocol,
      ),
      connectionStateProvider: _connectionState,
      messagePlane: SessionMessagePlane(sessions: sessions),
      sessions: sessions,
    );
    _parser = SessionMessageParser(sessions);
    _messages = repository.messageStream.listen((message) {
      received.add(message);
      updates.addAll(_parser.parse(message));
    });
    controller = FaultyInbound(transport.simulateMessage, faults: faults);
    addTearDown(() async {
      await _messages.cancel();
      _parser.dispose();
      repository.dispose();
      await _connectionState.close();
    });
  }

  /// Connect to a controller of [backend] whose messages suffer [faults].
  static Future<_Session> connect(
    ControllerBackend backend, {
    Map<int, MessageFault> faults = const {},
  }) async {
    final session = _Session._(backend, faults);
    await session.transport.connect(_url);
    session.establish();
    await pumpEventQueue();
    if (backend == ControllerBackend.grblHal) {
      // The controller's first status report, from which the record of
      // outbound lines learns the receive capacity. It is not one of the
      // messages a fault is counted against.
      session.transport.simulateMessage(_idleAndEmpty);
      await pumpEventQueue();
      session.received.clear();
      session.updates.clear();
    }
    return session;
  }

  final ControllerBackend backend;
  final FakeTransportService transport = FakeTransportService();
  final FakeConnectionStateProvider _connectionState =
      FakeConnectionStateProvider();

  /// The record of outbound lines the repository and the sender share,
  /// with a bound short enough to wait out in a test.
  late final GrblOriginRouter originRouter = GrblOriginRouter(
    openLinkGeneration: () => _connectionState.openLinkGeneration,
    lostReplyBound: _lostReplyBound,
  );

  /// The sessions of the real drivers, with grblHAL's plane on
  /// [originRouter] and its parser reading no alarm or error text.
  late final LinkSessionHolder sessions =
      TestBackends(link: () => _connectionState).sessionsWith(
        grblHal: BackendParts(
          messagePlane: GrblMessagePlane(originRouter),
          messageParser: GrblHalBackendParser(
            GrblMessageParser(GrblRealtimeReportParser()),
            FakeAlarmErrorMetadataRepository(),
            link: _connectionState,
            pendantMode: () => null,
          ),
        ),
      );
  late final CommunicationRepositoryImpl repository;
  late final SessionMessageParser _parser;
  late final StreamSubscription<ControllerMessage> _messages;

  /// The controller's side of the link.
  late FaultyInbound controller;

  /// Every message that crossed the plane, as the plane routed it.
  final List<ControllerMessage> received = [];

  /// Every update the backend parser made of them.
  final List<MachineUpdate> updates = [];

  void establish() => _connectionState.emit(
    CncConnected(
      url: _url,
      machineStatus: MachineStatus.idle,
      backend: backend,
    ),
  );

  /// The connection drops and comes back.
  Future<void> reconnect() async {
    _connectionState.emit(const CncDisconnected());
    establish();
    await pumpEventQueue();
  }

  /// The controller sends [messages], and they arrive.
  Future<void> controllerSends(List<String> messages) async {
    messages.forEach(controller.send);
    controller.flush();
    await pumpEventQueue();
  }

  /// The controller sits idle with its receive buffer empty past the
  /// record's bound, and answers the marker the record then sends, if it
  /// sends one. This is how a lost reply is proven and the record put
  /// right.
  Future<void> idlePastTheBound() async {
    await Future<void>.delayed(_lostReplyBound * 2);
    final sentBefore = transport.sentMessages.length;
    transport.simulateMessage(_idleAndEmpty);
    await pumpEventQueue();
    if (transport.sentMessages.length == sentBefore) return;
    expect(transport.sentMessages.last.trimRight(), _parserStateQuery);
    transport
      ..simulateMessage(_parserState)
      ..simulateMessage(_ok);
    await pumpEventQueue();
  }

  /// Whether the console echoed the reply to a command of [origin] sent
  /// now: the observable sign of whose reply the plane took it for.
  Future<bool> replyEchoes(MessageOrigin origin) async {
    await repository.sendCommand(const SystemCommand('G4 P0'), origin: origin);
    final before = received.length;
    transport.simulateMessage(_ok);
    await pumpEventQueue();
    return received[before].echoToConsole;
  }
}

const String _ok = 'ok';

/// The record's marker, and the report the controller answers it with
/// before its acknowledgement.
const String _parserStateQuery = r'$G';
const String _parserState = '[GC:G0 G54]';

/// How long the record waits, with a line unanswered and none sent, before
/// an idle controller with an empty buffer draws its marker.
const Duration _lostReplyBound = Duration(milliseconds: 20);
const String _welcomeBanner = "GrblHAL 1.1f ['\$' for help]";
const String _runningStatus = '<Run|MPos:1.000,2.000,3.000|FS:500,0>';
const int _rejectedErrorCode = 20;

/// Eight moves of seven bytes each on the wire.
const List<String> _program = [
  'G1 X1',
  'G1 X2',
  'G1 X3',
  'G1 X4',
  'G1 X5',
  'G1 X6',
  'G1 X7',
  'G1 X8',
];

/// Room for three program lines, so the sender waits on acknowledgments
/// for most of the run.
const int _rxBufferSize = 24;

/// The status report of an idle controller whose receive buffer is empty.
const String _idleAndEmpty =
    '<Idle|MPos:0.000,0.000,0.000|Bf:35,$_rxBufferSize>';

/// More turns than any run here needs: a run still going after this many
/// is stalled.
const int _maxControllerTurns = 64;

/// One sender-paced run against a scripted controller.
class _Run {
  _Run(this._session, {Map<int, List<String>> replies = const {}})
    : _replies = replies;

  final _Session _session;

  /// What the controller answers the line at each index with, where it is
  /// not a lone `ok`.
  final Map<int, List<String>> _replies;

  late final CharacterCountingStreamingService _service =
      CharacterCountingStreamingService(
        communicationRepository: _session.repository,
        lineRecord: _session.originRouter,
      );

  final List<StreamingProgress> progress = [];

  /// Whether the run ended: the sender closed its progress stream.
  bool ended = false;

  /// The error the sender ended the feed with, or null.
  Object? feedEnding;

  StreamingProgress get last => progress.last;

  /// The program lines the sender put on the wire, in order.
  List<String> get sentLines => [
    for (final line in _session.transport.sentMessages) line.trimRight(),
  ];

  /// Lines on the wire when the run started, and lines of the run the
  /// controller has answered.
  late final int _alreadySent;
  int _answered = 0;

  /// Feed the program, with the controller answering each line it has
  /// received, until the sender has nothing more to send.
  Future<void> run() async {
    _alreadySent = _session.transport.sentMessages.length;
    final subscription = _service
        .streamProgram(
          _program,
          lineIndices: [for (var i = 0; i < _program.length; i++) i],
        )
        .listen(
          progress.add,
          onError: (Object error) => feedEnding ??= error,
          onDone: () => ended = true,
        );
    addTearDown(subscription.cancel);

    await serve();
  }

  /// The controller answers each line it has received and not answered,
  /// until the sender has nothing more to send.
  Future<void> serve() async {
    for (var turn = 0; turn < _maxControllerTurns; turn++) {
      await pumpEventQueue();
      final sent = _session.transport.sentMessages.length - _alreadySent;
      if (_answered == sent) {
        _session.controller.flush();
        await pumpEventQueue();
        if (_answered ==
            _session.transport.sentMessages.length - _alreadySent) {
          return;
        }
        continue;
      }
      (_replies[_answered] ?? const [_ok]).forEach(_session.controller.send);
      _answered++;
    }
  }

  /// The controller sits idle past the record's bound, which proves the
  /// lost reply, and then answers what the sender goes on to send.
  Future<void> recover() async {
    await _session.idlePastTheBound();
    // The marker is on the wire and answered; it is not a line of the run.
    _answered = _session.transport.sentMessages.length - _alreadySent;
    await serve();
  }

  void stop() => _service.stop();
}

/// The position, among the messages the controller sends, of the
/// acknowledgment for the fourth program line.
const int _midRunAck = 3;

String _wire(Object message) => jsonEncode((message as dynamic).toProto3Json());

void main() {
  /// @spec §spec:seam-correctness-testing — under an injected transport
  /// fault a sender-paced run reaches a defined state.
  group('grblHAL run under a transport fault', () {
    test('with no fault the run completes', () async {
      final session = await _Session.connect(ControllerBackend.grblHal);
      final run = _Run(session);

      await run.run();

      expect(run.ended, isTrue);
      expect(run.last.isComplete, isTrue);
      expect(run.last.commandsAcknowledged, _program.length);
      expect(run.sentLines, _program);
    });

    test('a duplicated acknowledgment still ends the run complete', () async {
      final session = await _Session.connect(
        ControllerBackend.grblHal,
        faults: {_midRunAck: MessageFault.duplicate},
      );
      final run = _Run(session);

      await run.run();

      expect(run.ended, isTrue);
      expect(run.last.isComplete, isTrue);
      expect(run.last.errors, isEmpty);
      // Every line went out once, and the surplus acknowledgment that
      // arrives after the run retires nothing.
      expect(run.sentLines, _program);
    });

    test('a status report that overtakes its acknowledgment changes '
        'nothing', () async {
      final session = await _Session.connect(
        ControllerBackend.grblHal,
        faults: {_midRunAck: MessageFault.reorder},
      );
      final run = _Run(
        session,
        replies: {
          _midRunAck: [_ok, _runningStatus],
        },
      );

      await run.run();

      expect(run.ended, isTrue);
      expect(run.last.isComplete, isTrue);
      expect(run.last.errors, isEmpty);
      expect(
        session.updates.whereType<StatusUpdate>().single.status,
        MachineStatus.running,
      );
    });

    test(
      'a truncated status report is reported and the run completes',
      () async {
        final session = await _Session.connect(
          ControllerBackend.grblHal,
          faults: {_midRunAck: MessageFault.truncate},
        );
        final run = _Run(
          session,
          replies: {
            _midRunAck: [_runningStatus, _ok],
          },
        );

        await run.run();

        expect(run.ended, isTrue);
        expect(run.last.isComplete, isTrue);
        expect(session.updates.whereType<StatusUpdate>(), isEmpty);
        expect(session.updates.whereType<UnrecognizedMessageUpdate>(), [
          UnrecognizedMessageUpdate(
            content: FaultyInbound.truncated(_runningStatus),
          ),
        ]);
      },
    );

    test('an error that overtakes an acknowledgment ends the feed at that '
        'one error', () async {
      final session = await _Session.connect(
        ControllerBackend.grblHal,
        faults: {_midRunAck - 1: MessageFault.reorder},
      );
      final run = _Run(
        session,
        replies: {
          _midRunAck: ['error:$_rejectedErrorCode'],
        },
      );

      await run.run();

      // The refusal ends the feed; the runner then stops the run.
      expect(
        run.feedEnding,
        isA<ProgramLineRefused>().having(
          (ending) => ending.errorCode,
          'errorCode',
          _rejectedErrorCode,
        ),
      );
      expect(run.last.isComplete, isFalse);
      expect(run.last.errors.map((error) => error.errorCode), [
        _rejectedErrorCode,
      ]);
    });

    // grblHAL replies carry no line identity, so the sender charges each
    // reply to the oldest unacknowledged line. The spec excludes
    // out-of-order acknowledgments from the attribution rule for that
    // reason; this pins what happens instead.
    test('an error that overtakes an acknowledgment is charged to the oldest '
        'unacknowledged line', () async {
      final session = await _Session.connect(
        ControllerBackend.grblHal,
        faults: {_midRunAck - 1: MessageFault.reorder},
      );
      final run = _Run(
        session,
        replies: {
          _midRunAck: ['error:$_rejectedErrorCode'],
        },
      );

      await run.run();

      expect(run.last.errors.single.lineIndex, _midRunAck - 1);
    });

    for (final lostAck in [MessageFault.drop, MessageFault.truncate]) {
      test('a run whose acknowledgment suffers ${lostAck.name} ends, complete '
          'or with an error', () async {
        final session = await _Session.connect(
          ControllerBackend.grblHal,
          faults: {_midRunAck: lostAck},
        );
        final run = _Run(session);

        await run.run();
        expect(run.ended, isFalse, reason: 'a reply is missing');

        await run.recover();

        expect(run.ended, isTrue);
        expect(run.last.isComplete, isTrue);
        expect(run.last.commandsAcknowledged, _program.length);
        // No line was sent twice: the controller executed the line whose
        // reply was lost.
        expect(
          run.sentLines.where((line) => line != _parserStateQuery),
          _program,
        );
      });
    }

    test('stopping a run stalled by a lost acknowledgment recovers the '
        'session', () async {
      final session = await _Session.connect(
        ControllerBackend.grblHal,
        faults: {_midRunAck: MessageFault.drop},
      );
      final stalled = _Run(session);
      await stalled.run();

      // The operator stops the run; the reset makes the controller send
      // its banner, which discards what the plane held in flight.
      stalled.stop();
      await session.controllerSends([_welcomeBanner]);

      expect(stalled.ended, isTrue);
      expect(await session.replyEchoes(MessageOrigin.operator), isTrue);
      expect(await session.replyEchoes(MessageOrigin.system), isFalse);

      session.controller = FaultyInbound(session.transport.simulateMessage);
      final next = _Run(session);
      await next.run();

      expect(next.ended, isTrue);
      expect(next.last.isComplete, isTrue);
      expect(next.last.errors, isEmpty);
    });
  });

  /// @spec §spec:grblhal-message-routing — no injected fault leaves a
  /// reply attributed to a command that did not cause it.
  group('grblHAL reply attribution after a transport fault', () {
    /// The replies to a system `$G` and an operator `$I`, both in flight.
    const exchange = ['[GC:G0 G54]', _ok, '[VER:1.1f.20250131:]', _ok];
    const systemAck = 1;
    const operatorReport = 2;

    /// Run [exchange] under [faults], then report whether a later system
    /// reply and a later operator reply are each taken for what they are.
    Future<({bool operatorEchoes, bool systemEchoes})> attributionAfter(
      Map<int, MessageFault> faults, {
      bool reconnect = false,
    }) async {
      final session = await _Session.connect(
        ControllerBackend.grblHal,
        faults: faults,
      );
      await session.repository.sendCommand(const SystemCommand(r'$G'));
      await session.repository.sendCommand(
        const SystemCommand(r'$I'),
        origin: MessageOrigin.operator,
      );
      await session.controllerSends(exchange);
      if (reconnect) await session.reconnect();
      await session.idlePastTheBound();

      return (
        systemEchoes: await session.replyEchoes(MessageOrigin.system),
        operatorEchoes: await session.replyEchoes(MessageOrigin.operator),
      );
    }

    const intact = (operatorEchoes: true, systemEchoes: false);

    test('holds with no fault', () async {
      expect(await attributionAfter(const {}), intact);
    });

    test('holds after a duplicated acknowledgment', () async {
      expect(
        await attributionAfter({systemAck: MessageFault.duplicate}),
        intact,
      );
    });

    test('holds after a reordered acknowledgment', () async {
      expect(await attributionAfter({systemAck: MessageFault.reorder}), intact);
    });

    test('holds after a truncated report', () async {
      expect(
        await attributionAfter({operatorReport: MessageFault.truncate}),
        intact,
      );
    });

    for (final lostAck in [MessageFault.drop, MessageFault.truncate]) {
      test('holds after an acknowledgment suffers ${lostAck.name}', () async {
        expect(await attributionAfter({systemAck: lostAck}), intact);
      });

      test('holds in the next session after an acknowledgment suffers '
          '${lostAck.name}', () async {
        expect(
          await attributionAfter({systemAck: lostAck}, reconnect: true),
          intact,
        );
      });
    }
  });

  /// @spec §spec:seam-correctness-testing — under an injected transport
  /// fault a LinuxCNC session keeps reporting what the bridge delivered.
  group('LinuxCNC session under a transport fault', () {
    final frames = [
      _wire(LinuxCncScenarios.idle()),
      _wire(LinuxCncScenarios.running()),
      _wire(LinuxCncScenarios.estop()),
    ];
    const faulted = 1;

    /// The machine statuses reported, in order, when the second of
    /// [frames] suffers [fault].
    Future<_Session> sessionWith(MessageFault fault) async {
      final session = await _Session.connect(
        ControllerBackend.linuxCnc,
        faults: {faulted: fault},
      );
      await session.controllerSends(frames);
      return session;
    }

    List<MachineStatus> statuses(_Session session) => [
      for (final update in session.updates.whereType<StatusUpdate>())
        update.status,
    ];

    const expected = {
      MessageFault.drop: [MachineStatus.idle, MachineStatus.alarm],
      MessageFault.duplicate: [
        MachineStatus.idle,
        MachineStatus.running,
        MachineStatus.running,
        MachineStatus.alarm,
      ],
      MessageFault.reorder: [
        MachineStatus.idle,
        MachineStatus.alarm,
        MachineStatus.running,
      ],
      MessageFault.truncate: [MachineStatus.idle, MachineStatus.alarm],
    };

    for (final MapEntry(key: fault, value: reported) in expected.entries) {
      test('a snapshot that suffers ${fault.name} leaves the session '
          'reporting each snapshot that arrived', () async {
        final session = await sessionWith(fault);

        expect(statuses(session), reported);
        // The session is still usable: the next command goes out.
        expect(
          await session.repository.sendCommand(const StatusRequestCommand()),
          isTrue,
        );
      });
    }

    test('a truncated snapshot is reported as unrecognized', () async {
      final session = await sessionWith(MessageFault.truncate);

      expect(session.updates.whereType<UnrecognizedMessageUpdate>(), [
        UnrecognizedMessageUpdate(
          content: FaultyInbound.truncated(frames[faulted]),
        ),
      ]);
    });
  });

  /// @spec §spec:seam-correctness-testing — under an injected transport
  /// fault a connection attempt ends connected or with a reported error.
  group('handshake under a transport fault', () {
    const timeout = Duration(seconds: 5);
    const bridgeProtocolVersion = 1;

    final handshakes = <String, (_Handshake Function(), List<String> script)>{
      'grblHAL': (
        () {
          final transport = FakeTransportService();
          return GrblHalHandshake(
            transportService: transport,
            protocolService: FakeProtocolService(transport),
            originSink: GrblOriginRouter(
              openLinkGeneration: () =>
                  FakeConnectionStateProvider.opened().openLinkGeneration,
            ),
          ).perform;
        },
        const [
          '<Idle|MPos:0.000,0.000,0.000|FS:0,0>',
          '[VER:1.1f.20250131:]',
          _ok,
        ],
      ),
      'LinuxCNC': (
        () =>
            LinuxCncHandshake(transportService: FakeTransportService()).perform,
        [
          _wire(
            lcnc.BridgeHello(
              type: 'hello',
              server: 'linuxcnc-ws',
              serverVersion: '0.1.0',
              linuxcncVersion: '2.9.8',
              protocolVersions: const [bridgeProtocolVersion],
            ),
          ),
          _wire(
            lcnc.VersionSelected(
              type: 'version_selected',
              protocolVersion: bridgeProtocolVersion,
            ),
          ),
          _wire(LinuxCncScenarios.idle()),
        ],
      ),
    };

    /// Run a handshake over [script] under [faults] for the whole
    /// [timeout], on fake time. Returns the result, null if the handshake
    /// is still pending, and whether the handshake still listens.
    ({BackendHandshakeResult? result, bool listening}) handshake(
      _Handshake perform,
      List<String> script,
      Map<int, MessageFault> faults,
    ) => fakeAsync((async) {
      // The cancel future is created here, under fake time: the default
      // one belongs to the root zone, which fake time does not drive.
      final messages = StreamController<String>(
        onCancel: () => Future<void>.value(),
      );
      BackendHandshakeResult? result;
      unawaited(
        perform(
          messages.stream,
          timeout: timeout,
        ).then((value) => result = value),
      );
      final inbound = FaultyInbound(messages.add, faults: faults);
      script.forEach(inbound.send);
      inbound.flush();
      async
        ..elapse(timeout)
        ..flushMicrotasks();
      final listening = messages.hasListener;
      unawaited(messages.close());
      return (result: result, listening: listening);
    });

    for (final MapEntry(key: backend, value: (create, script))
        in handshakes.entries) {
      test('$backend connects with no fault', () {
        final outcome = handshake(create(), script, const {});

        expect(
          outcome.result,
          isA<BackendHandshakeConnected>().having(
            (connected) => connected.machineStatus,
            'machineStatus',
            MachineStatus.idle,
          ),
        );
      });

      for (final fault in MessageFault.values) {
        for (var position = 0; position < script.length; position++) {
          test('$backend handshake ends connected or failed when message '
              '$position suffers ${fault.name}', () {
            final outcome = handshake(create(), script, {position: fault});

            expect(
              outcome.result,
              anyOf(
                isA<BackendHandshakeConnected>().having(
                  (connected) => connected.machineStatus,
                  'machineStatus',
                  MachineStatus.idle,
                ),
                isA<BackendHandshakeFailed>().having(
                  (failed) => failed.reason,
                  'reason',
                  isIn(const [
                    ConnectionErrorReason.anotherSender,
                    ConnectionErrorReason.noResponse,
                  ]),
                ),
              ),
            );
            expect(outcome.listening, isFalse);
          });
        }
      }
    }
  });
}

/// One backend's handshake over the messages of a link its fingerprint
/// identified.
typedef _Handshake =
    Future<BackendHandshakeResult> Function(
      Stream<String> messages, {
      required Duration timeout,
    });
