import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, FeedRate;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_infrastructure/src/repositories/communication_repository_impl.dart';
import 'package:rove_infrastructure/src/services/communication_coordination_service.dart';
import 'package:rove_infrastructure/testing.dart';

import '../services/communication_coordination_service_test.dart';

/// A link whose state changes with no stream event, as a reader sees it
/// between the owner's change and the delivery of that change.
class _SilentLink implements ConnectionStateProvider {
  @override
  CncConnectionState connectionState = const CncDisconnected();

  @override
  Stream<CncConnectionState> get connectionStateStream => const Stream.empty();

  @override
  int get linkGeneration => 0;
}

void main() {
  /// @spec §spec:connection-lifecycle — CommunicationRepositoryImpl derives state from ConnectionBloc
  group('CommunicationRepositoryImpl', () {
    late FakeTransportService transport;
    late FakeProtocolService protocol;
    late CommunicationCoordinationService coordinationService;
    late FakeConnectionStateProvider connection;
    late CommunicationRepositoryImpl repository;

    setUp(() {
      transport = FakeTransportService();
      protocol = FakeProtocolService(transport);
      coordinationService = CommunicationCoordinationService(
        transportService: transport,
        protocolService: protocol,
      );
      connection = FakeConnectionStateProvider();
      final sessions = TestBackends(link: () => connection).sessions;
      repository = CommunicationRepositoryImpl(
        coordinationService: coordinationService,
        connectionStateProvider: connection,
        messagePlane: SessionMessagePlane(sessions: sessions),
        sessions: sessions,
      );
    });

    tearDown(() {
      repository.dispose();
      connection.close();
    });

    /// @spec §spec:derived-state — the repository holds no copy of the
    /// connection state.
    test('reads the connection state from its owner at the call', () async {
      final link = _SilentLink();
      final sessions = TestBackends(link: () => link).sessions;
      final reader = CommunicationRepositoryImpl(
        coordinationService: coordinationService,
        connectionStateProvider: link,
        messagePlane: SessionMessagePlane(sessions: sessions),
        sessions: sessions,
      );
      addTearDown(reader.dispose);
      expect(await reader.isConnected(), isFalse);

      link.connectionState = const CncConnected(
        url: 'ws://test:81',
        machineStatus: MachineStatus.idle,
        backend: ControllerBackend.grblHal,
      );

      expect(await reader.isConnected(), isTrue);
      expect(await reader.getConnectionUrl(), 'ws://test:81');
    });

    test('isConnected derives from injected stream', () async {
      expect(await repository.isConnected(), isFalse);

      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        await repository.isConnected(),
        isTrue,
        reason: 'isConnected must derive from the injected connection state.',
      );
    });

    test('isConnecting derives from injected stream', () async {
      expect(await repository.isConnecting(), isFalse);

      connection.emit(const CncTcpConnecting(url: 'ws://test:81'));
      await Future<void>.delayed(Duration.zero);

      expect(
        await repository.isConnecting(),
        isTrue,
        reason: 'isConnecting must be true during TcpConnecting phase.',
      );

      connection.emit(const CncProbing(url: 'ws://test:81'));
      await Future<void>.delayed(Duration.zero);

      expect(
        await repository.isConnecting(),
        isTrue,
        reason: 'isConnecting must be true during Probing phase.',
      );

      connection.emit(const CncVerifyingAccess(url: 'ws://test:81'));
      await Future<void>.delayed(Duration.zero);

      expect(
        await repository.isConnecting(),
        isTrue,
        reason: 'isConnecting must be true during VerifyingAccess phase.',
      );
    });

    test('getConnectionUrl derives from injected stream', () async {
      expect(await repository.getConnectionUrl(), isNull);

      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(await repository.getConnectionUrl(), 'ws://test:81');
    });

    test('getDeviceInfo derives from injected stream', () async {
      expect(await repository.getDeviceInfo(), isNull);

      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          deviceInfo: 'GrblHAL 1.1f',
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(await repository.getDeviceInfo(), 'GrblHAL 1.1f');
    });

    test('getDeviceInfoStream follows the connection state', () async {
      // Device identity is what the connection state carries: the backend's
      // strategy reads it off the wire, and it is null when disconnected.
      final values = <String?>[];
      final sub = repository.getDeviceInfoStream().listen(values.add);
      await Future<void>.delayed(Duration.zero);

      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          deviceInfo: 'grblHAL 1.1f [SuperLongBoard]',
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      connection.emit(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);

      expect(values, [null, 'grblHAL 1.1f [SuperLongBoard]', null]);
      await sub.cancel();
    });

    test('getConnectionError derives from injected stream', () async {
      expect(await repository.getConnectionError(), isNull);

      connection.emit(
        const CncConnectionError(reason: ConnectionErrorReason.noResponse),
      );
      await Future<void>.delayed(Duration.zero);

      expect(await repository.getConnectionError(), 'noResponse');
    });

    test('getConnectionStatus returns correct status strings', () async {
      expect(await repository.getConnectionStatus(), 'Disconnected');

      connection.emit(const CncTcpConnecting(url: 'ws://test:81'));
      await Future<void>.delayed(Duration.zero);
      expect(await repository.getConnectionStatus(), 'Connecting...');

      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(await repository.getConnectionStatus(), 'Connected');

      connection.emit(
        const CncConnectionError(reason: ConnectionErrorReason.transportFailed),
      );
      await Future<void>.delayed(Duration.zero);
      expect(await repository.getConnectionStatus(), 'Error: transportFailed');
    });

    test('getConnectionStateStream returns the injected stream', () async {
      final states = <CncConnectionState>[];
      final sub = repository.getConnectionStateStream().listen(states.add);

      connection.emit(const CncTcpConnecting(url: 'ws://test:81'));
      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(states, hasLength(2));
      expect(states[0], isA<CncTcpConnecting>());
      expect(states[1], isA<CncConnected>());

      await sub.cancel();
    });

    test('sendCommand rejects when not connected', () async {
      final result = await repository.sendCommand(const StatusRequestCommand());
      expect(
        result,
        isFalse,
        reason: 'sendCommand must reject when not in CncConnected state.',
      );
    });

    test('sendCommand succeeds when connected', () async {
      await coordinationService.connect('ws://test:81');
      await Future<void>.delayed(Duration.zero);

      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final result = await repository.sendCommand(const StatusRequestCommand());
      expect(
        result,
        isTrue,
        reason: 'sendCommand must succeed when in CncConnected state.',
      );
    });

    /// @spec §spec:grblhal-message-routing — the seam attributes each `ok`
    /// to its originating command and tags the rebroadcast message's console
    /// echo accordingly.
    group('grblHAL origin-tagged routing', () {
      setUp(() async {
        await coordinationService.connect('ws://test:81');
        await Future<void>.delayed(Duration.zero);
        connection.emit(
          const CncConnected(
            url: 'ws://test:81',
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      });

      test('operator command ok is tagged echoToConsole; system ok is '
          'not', () async {
        final routed = <ControllerMessage>[];
        final sub = repository.messageStream.listen(routed.add);

        // Operator-typed console line, then its ok.
        await repository.sendCommand(
          const SystemCommand(r'$pinstate'),
          origin: MessageOrigin.operator,
        );
        transport.simulateMessage('[PINSTATE:0,0,0]');
        transport.simulateMessage('ok');

        // Background poll line (system origin is the default), then its ok.
        await repository.sendCommand(const SystemCommand(r'$pinstate'));
        transport.simulateMessage('[PINSTATE:1,0,0]');
        transport.simulateMessage('ok');
        await Future<void>.delayed(Duration.zero);

        final byContent = {for (final m in routed) m.content: m};
        // Same bytes, opposite console destinations — decided by origin.
        expect(routed.where((m) => m.content == 'ok'), hasLength(2));
        final acks = routed.where((m) => m.content == 'ok').toList();
        expect(acks.first.echoToConsole, isTrue);
        expect(acks.last.echoToConsole, isFalse);
        expect(byContent['[PINSTATE:0,0,0]']!.echoToConsole, isTrue);
        expect(byContent['[PINSTATE:1,0,0]']!.echoToConsole, isFalse);

        await sub.cancel();
      });

      test('background status reports are not echoed', () async {
        final routed = <ControllerMessage>[];
        final sub = repository.messageStream.listen(routed.add);

        transport.simulateMessage('<Idle|MPos:0,0,0>');
        await Future<void>.delayed(Duration.zero);

        expect(routed.single.echoToConsole, isFalse);
        await sub.cancel();
      });

      test('connection error clears in-flight attribution so a stale entry '
          'cannot leak into the next session', () async {
        // An operator command whose ok never arrives (e.g. the session drops
        // mid-command) leaves an entry in the shared router's FIFO.
        await repository.sendCommand(
          const SystemCommand(r'$x'),
          origin: MessageOrigin.operator,
        );

        // The session fails. The router must discard the stale entry so it
        // cannot mis-attribute the next session's acks.
        connection.emit(
          const CncConnectionError(
            url: 'ws://test:81',
            reason: ConnectionErrorReason.noResponse,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        connection.emit(
          const CncConnected(
            url: 'ws://test:81',
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final routed = <ControllerMessage>[];
        final sub = repository.messageStream.listen(routed.add);

        // A background poll's ok in the new session. With the reset, the FIFO
        // is empty → system → silent. Without it, the stale operator entry
        // would echo this ack to the console.
        transport.simulateMessage('ok');
        await Future<void>.delayed(Duration.zero);

        expect(routed.single.echoToConsole, isFalse);
        await sub.cancel();
      });
    });

    /// @spec §spec:grblhal-message-routing — a line reaches the wire only
    /// when every unanswered line plus that line fits in the receive
    /// capacity
    group('grblHAL line admission', () {
      // Two lines fit beside the room the record keeps for its markers,
      // three do not.
      final capacity =
          2 * GrblProtocolService.wireByteCount('G1X1000') +
          GrblOriginRouter.maxHeldMarkers *
              GrblProtocolService.wireByteCount(r'$G');
      const lines = ['G1X1000', 'G1X2000', 'G1X3000'];

      bool onWire(String line) =>
          transport.sentMessages.any((message) => message.contains(line));

      /// Fills the receive buffer with two lines and offers a third.
      Future<bool> offerThird() async {
        transport.simulateMessage('<Idle|MPos:0,0,0|Bf:35,$capacity>');
        await Future<void>.delayed(Duration.zero);
        await repository.sendCommand(SystemCommand(lines[0]));
        await repository.sendCommand(SystemCommand(lines[1]));

        return repository.sendCommand(SystemCommand(lines[2]));
      }

      setUp(() async {
        await coordinationService.connect('ws://test:81');
        await Future<void>.delayed(Duration.zero);
        connection.emit(
          const CncConnected(
            url: 'ws://test:81',
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      });

      test('a line that does not fit is sent when a reply frees room, and '
          'sendCommand then completes true', () async {
        final third = offerThird();
        await Future<void>.delayed(Duration.zero);
        expect(onWire(lines[2]), isFalse);

        transport.simulateMessage('ok');

        expect(await third, isTrue);
        expect(onWire(lines[2]), isTrue);
      });

      test('a realtime command is sent while a line waits', () async {
        unawaited(offerThird());
        await Future<void>.delayed(Duration.zero);

        expect(await repository.sendCommand(const FeedHoldCommand()), isTrue);
        expect(transport.sentRawBytes, isNotEmpty);
        expect(onWire(lines[2]), isFalse);
      });

      for (final (name, ended) in <(String, CncConnectionState)>[
        ('the link closes', const CncDisconnected()),
        (
          'the connection fails',
          const CncConnectionError(
            url: 'ws://test:81',
            reason: ConnectionErrorReason.noResponse,
          ),
        ),
      ]) {
        test('a waiting line is dropped when $name, and sendCommand '
            'completes false', () async {
          final third = offerThird();
          await Future<void>.delayed(Duration.zero);

          connection.emit(ended);

          expect(await third, isFalse);
          expect(onWire(lines[2]), isFalse);
        });
      }

      test('a waiting line is dropped when the controller restarts, and '
          'sendCommand completes false', () async {
        final third = offerThird();
        await Future<void>.delayed(Duration.zero);

        transport.simulateMessage("GrblHAL 1.1f ['\$' or '\$HELP' for help]");

        expect(await third, isFalse);
        expect(onWire(lines[2]), isFalse);
      });
    });

    group('LinuxCNC backend command routing (§spec:backend-seam)', () {
      setUp(() async {
        await coordinationService.connect('ws://test:5710');
        connection.emit(
          const CncConnected(
            url: 'ws://test:5710',
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.linuxCnc,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      });

      test('status request translates to the bridge status frame', () async {
        final result = await repository.sendCommand(
          const StatusRequestCommand(),
        );

        expect(result, isTrue);
        expect(transport.sentMessages, isNotEmpty);
        expect(transport.sentMessages.last, contains('"status"'));
        expect(
          transport.sentRawBytes,
          isEmpty,
          reason: 'no grblHAL realtime bytes on a LinuxCNC connection',
        );
      });

      group('lengths and rates in the controller units '
          '(§spec:linuxcnc-backend)', () {
        final jog = DiscreteJogCommand(
          axis: Axis.x,
          distance: 25.4,
          feedRate: FeedRate.mmPerMin(1524),
        );

        Future<void> reportUnits(double linearUnits) async {
          transport.simulateMessage(
            jsonEncode(
              (LinuxCncScenarios.idle()..stat.linearUnits = linearUnits)
                  .toProto3Json(),
            ),
          );
          await Future<void>.delayed(Duration.zero);
        }

        Map<String, Object?> lastJogAxis() {
          final frame =
              jsonDecode(transport.sentMessages.last) as Map<String, Object?>;
          final args = frame['args']! as Map<String, Object?>;
          return (args['axes']! as List<Object?>).single!
              as Map<String, Object?>;
        }

        /// @spec §spec:derived-state — the units a jog is scaled by and
        /// the units the setup task reads are one fact with one holder
        group('reports whether the controller gave its units', () {
          test('as unknown before a snapshot', () {
            expect(repository.machineUnitsReported, isNull);
          });

          test('as given once a snapshot carries them, and not once one '
              'does not', () async {
            await reportUnits(1.0);
            expect(repository.machineUnitsReported, isTrue);

            await reportUnits(0);
            expect(repository.machineUnitsReported, isFalse);
          });

          test('as unknown on the next link', () async {
            await reportUnits(0);
            connection
              ..emit(const CncDisconnected())
              ..emit(
                const CncConnected(
                  url: 'ws://test:5710',
                  machineStatus: MachineStatus.idle,
                  backend: ControllerBackend.linuxCnc,
                ),
              );
            await Future<void>.delayed(Duration.zero);

            expect(repository.machineUnitsReported, isNull);
          });
        });

        test('refuses a jog before the controller reports its units', () async {
          expect(await repository.sendCommand(jog), isFalse);
          expect(transport.sentMessages, isEmpty);
        });

        test('sends a jog in the units the controller reports', () async {
          await reportUnits(1 / 25.4);

          expect(await repository.sendCommand(jog), isTrue);

          final axis = lastJogAxis();
          expect(axis['velocity'], closeTo(1.0, 1e-12));
          expect(axis['increment'], closeTo(1.0, 1e-12));
        });

        test('refuses a jog once a snapshot arrives without units', () async {
          await reportUnits(1.0);
          await reportUnits(0);

          expect(await repository.sendCommand(jog), isFalse);
        });

        test('forgets the units when the link closes', () async {
          await reportUnits(1.0);
          connection.emit(const CncDisconnected());
          await Future<void>.delayed(Duration.zero);
          connection.emit(
            const CncConnected(
              url: 'ws://test:5710',
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.linuxCnc,
            ),
          );
          await Future<void>.delayed(Duration.zero);

          expect(await repository.sendCommand(jog), isFalse);
        });

        test('sends an app line and an operator line as written', () async {
          // The generator names G21 on an app line; a second G21 would be
          // a modal-group conflict the interpreter rejects.
          await repository.sendCommand(const SystemCommand('G21 G53 G0 Z-5'));
          await repository.sendCommand(
            const SystemCommand('G0 X1'),
            origin: MessageOrigin.operator,
          );

          final mdi = [
            for (final text in transport.sentMessages)
              ((jsonDecode(text) as Map)['args']! as Map)['command'],
          ];
          expect(mdi, ['G21 G53 G0 Z-5', 'G0 X1']);
        });
      });

      test('reports the commands it has no translation for', () {
        expect(repository.translates(const UnlockCommand()), isFalse);
        expect(repository.translates(const StatusRequestCommand()), isTrue);
      });

      test('untranslated commands are refused (control parity '
          'deferred, §spec:deferred-scope)', () async {
        final result = await repository.sendCommand(const UnlockCommand());

        expect(result, isFalse);
        expect(transport.sentMessages, isEmpty);
      });
    });

    test('connect rejects when already connected', () async {
      connection.emit(
        const CncConnected(
          url: 'ws://test:81',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final result = await repository.connect('ws://other:81');
      expect(
        result,
        isFalse,
        reason: 'connect must reject when already connected.',
      );
    });

    test('connect rejects when already connecting', () async {
      connection.emit(const CncTcpConnecting(url: 'ws://test:81'));
      await Future<void>.delayed(Duration.zero);

      final result = await repository.connect('ws://other:81');
      expect(
        result,
        isFalse,
        reason: 'connect must reject when already connecting.',
      );
    });

    /// @spec §spec:backend-seam — the repository answers the link
    /// questions from the connected backend's traits, and holds a default
    /// of its own only for no connection.
    group('link traits', () {
      const realtimeLine = 'feed?';
      const jogLine = r'$J=G91 X1 F100';

      Future<void> connectTo(ControllerBackend backend) async {
        connection.emit(
          CncConnected(
            url: 'ws://test:81',
            machineStatus: MachineStatus.idle,
            backend: backend,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }

      test('follow grblHAL while it is connected', () async {
        await connectTo(ControllerBackend.grblHal);

        expect(repository.canCarryText(realtimeLine), isFalse);
        expect(repository.commandsJog(jogLine), isTrue);
        expect(repository.homedTrailsHomeAnswer, isTrue);
      });

      test('follow LinuxCNC while it is connected', () async {
        await connectTo(ControllerBackend.linuxCnc);

        expect(repository.canCarryText(realtimeLine), isTrue);
        expect(repository.commandsJog(jogLine), isFalse);
        expect(repository.homedTrailsHomeAnswer, isFalse);
      });

      test('carry any text and claim no jog or trailing homed report with '
          'no connection', () {
        expect(repository.canCarryText(realtimeLine), isTrue);
        expect(repository.commandsJog(jogLine), isFalse);
        expect(repository.homedTrailsHomeAnswer, isFalse);
      });
    });
  });
}
