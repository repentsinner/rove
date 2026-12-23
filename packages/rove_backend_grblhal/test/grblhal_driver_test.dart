import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/rove_backend_grblhal.dart';
import 'package:rove_backend_grblhal/src/grblhal_session.dart';
import 'package:test/test.dart';

class _MockTransport extends Mock implements TransportService {}

class _MockPrograms extends Mock implements ProgramDirectorySource {}

class _MockCommunication extends Mock implements CommunicationRepository {}

Never _unused() => throw StateError('the test reads no part that needs this');

void main() {
  /// @spec §spec:backend-seam — grblHAL's driver holds what the app knows
  /// of grblHAL before a link exists, and builds its session for a link.
  group('GrblHalDriver', () {
    late FakeConnectionStateProvider link;
    late _MockTransport transport;
    late _MockPrograms programs;
    late GrblHalDriver driver;

    setUp(() {
      link = FakeConnectionStateProvider.opened();
      transport = _MockTransport();
      programs = _MockPrograms();
      driver = GrblHalDriver(
        transport: transport,
        link: () => link,
        communication: _unused,
        settings: _unused,
        userTasks: _unused,
        programDirectory: programs,
      );
    });

    test('serves grblHAL', () {
      expect(driver.backend, ControllerBackend.grblHal);
    });

    /// @spec §spec:backend-detection — grblHAL sends its banner only
    /// after a reset, so the driver prompts a running controller for a
    /// status report with a real-time byte, which a bridge ignores.
    test('prompts with the real-time request for a complete report', () {
      expect(
        driver.identificationPrompt,
        isA<BinaryWireCommand>().having((c) => c.bytes, 'bytes', [0x87]),
      );
    });

    /// @spec §spec:backend-detection
    group('builds a fingerprint that', () {
      test('identifies a status report and a banner', () {
        expect(
          driver.fingerprint().read('<Idle|MPos:0.000,0.000,0.000>\r\n'),
          isNotNull,
        );
        expect(
          driver.fingerprint().read("GrblHAL 1.1f ['\$' for help]\r\n"),
          isNotNull,
        );
      });

      test('holds its own framing, apart from another probe\'s', () {
        final first = driver.fingerprint();
        final second = driver.fingerprint();
        expect(first, isNot(same(second)));

        expect(first.read('<Idle|MPos:0.000,'), isNull);

        // The second read no start of a line, so the end of one is no
        // status report to it.
        expect(second.read('0.000,0.000>\r\n'), isNull);
        expect(first.read('0.000,0.000>\r\n'), isNotNull);
      });
    });

    test('polls at the interval grblHAL reports at, known without a '
        'link', () {
      link.emit(const CncDisconnected());

      expect(driver.statusPollingIntervalMs, 8);
    });

    test('asks for no shared service to build a session', () {
      var lookups = 0;
      final lazy = GrblHalDriver(
        transport: transport,
        link: () => link,
        communication: () {
          lookups++;
          return _unused();
        },
        settings: _unused,
        userTasks: _unused,
        programDirectory: programs,
      );

      final session = lazy.openSession()
        ..messagePlane
        ..protocolService
        ..commandTranslator
        ..linkTraits;
      lazy
        ..identificationPrompt
        ..fingerprint();
      expect(lookups, 0);

      expect(() => session.messageParser, throwsStateError);
      expect(lookups, 1);
    });
  });

  /// @spec §spec:backend-detection — a session holds grblHAL's objects for
  /// one link, and the next link's session reads no state it held.
  group('GrblHalSession', () {
    late FakeConnectionStateProvider link;
    late _MockPrograms programs;
    late GrblHalDriver driver;
    late GrblHalSession session;

    setUp(() {
      link = FakeConnectionStateProvider.opened();
      programs = _MockPrograms();
      driver = GrblHalDriver(
        transport: _MockTransport(),
        link: () => link,
        communication: _unused,
        settings: _unused,
        userTasks: _unused,
        programDirectory: programs,
      );
      session = driver.openSession();
    });

    test('serves grblHAL', () {
      expect(session.backend, ControllerBackend.grblHal);
    });

    test('frames with one line feed and reassembles lines', () async {
      final framed = <String>[];
      final subscription = session.protocolService.messageStream.listen(
        framed.add,
      );

      expect(session.protocolService.formatCommand(r'$I'), '\$I\n');
      session.protocolService
        ..processRawMessage('<Idle|MPos:0.000,')
        ..processRawMessage('0.000,0.000>\r\nok\r\n');
      await pumpEventQueue();

      expect(framed, ['<Idle|MPos:0.000,0.000,0.000>', 'ok']);
      await subscription.cancel();
    });

    /// @spec §spec:grblhal-message-routing — one record of what was sent
    /// serves the plane, the handshake and the senders.
    test('counts a banner its plane classifies, and tells the record it '
        'holds', () {
      final epoch = session.originRouter.epoch;
      expect(session.messagePlane.controllerStartCount, 0);

      session.messagePlane.inbound("GrblHAL 1.1f ['\$' or '\$HELP' for help]");

      expect(session.messagePlane.controllerStartCount, 1);
      expect(session.originRouter.epoch, isNot(epoch));
    });

    /// @spec §spec:backend-seam — a seam only some backends implement is
    /// an optional member of the session.
    group('as a sender-paced controller\'s session', () {
      test('has the link motion record, which is its record of outbound '
          'lines', () {
        expect(session.linkMotionRecord, same(session.originRouter));
      });

      test('has no interpreter validation and no program upload', () {
        expect(session.interpreterValidation, isNull);
        expect(session.programUpload, isNull);
      });

      test('has the code tables, a sender and a check-mode validation, '
          'each built once from the shared services', () {
        final communication = _MockCommunication();
        when(
          () => communication.messageStream,
        ).thenAnswer((_) => const Stream.empty());
        final supplied = GrblHalDriver(
          transport: _MockTransport(),
          link: () => link,
          communication: () => communication,
          settings: _unused,
          userTasks: _unused,
          programDirectory: programs,
        ).openSession();
        addTearDown(supplied.dispose);

        expect(supplied.alarmErrorMetadata, isNotNull);
        expect(supplied.alarmErrorMetadata, same(supplied.alarmErrorMetadata));
        expect(supplied.commandStreaming, same(supplied.commandStreaming));
        expect(
          supplied.checkModeValidation,
          same(supplied.checkModeValidation),
        );
      });
    });

    test('holds no machine units, because its wire takes none', () {
      session.messagePlane.inbound('<Idle|MPos:0.000,0.000,0.000>');

      expect(session.messagePlane.millimetresPerMachineUnit, isNull);
      expect(session.messagePlane.machineUnitsReported, isNull);
    });

    test('translates for grblHAL and answers its link traits', () {
      final wire = session.commandTranslator.translate(
        const SoftResetCommand(),
      );

      expect(wire, isA<BinaryWireCommand>());
      expect(session.linkTraits.commandsJog(r'$J=G91 X1 F100'), isTrue);
      expect(session.linkTraits.homedTrailsHomeAnswer, isTrue);
    });

    test('hands out the program directory its driver was given', () {
      expect(session.programDirectory, same(programs));
    });

    test('builds each part once', () {
      expect(session.messagePlane, same(session.messagePlane));
      expect(session.protocolService, same(session.protocolService));
    });

    /// @spec §spec:backend-detection — the session completes its
    /// backend's handshake over its own framer.
    group('completes the handshake', () {
      test('on the messages its framer carries, with the probe its '
          'transport is asked to write', () async {
        final transport = _MockTransport();
        final handshaking = GrblHalDriver(
          transport: transport,
          link: () => link,
          communication: _unused,
          settings: _unused,
          userTasks: _unused,
          programDirectory: programs,
        ).openSession();

        final result = handshaking.performHandshake(
          timeout: const Duration(seconds: 30),
        );
        handshaking.protocolService
          ..processRawMessage('<Idle|MPos:0.000,0.000,0.000>\r\n')
          ..processRawMessage('[VER:1.1f.20240101:]\r\n');

        expect(
          await result,
          isA<BackendHandshakeConnected>()
              .having((r) => r.machineStatus, 'status', MachineStatus.idle)
              .having((r) => r.commandAccessVerified, 'verified', isTrue),
        );
        verify(() => transport.sendMessage('\$I\n')).called(1);
      });

      test('and ends it at once when the session is disposed', () async {
        final result = session.performHandshake(
          timeout: const Duration(seconds: 30),
        );

        session.dispose();

        expect(
          await result,
          isA<BackendHandshakeFailed>().having(
            (r) => r.reason,
            'reason',
            ConnectionErrorReason.transportFailed,
          ),
        );
      });

      test('reads the device identity off the banner', () {
        expect(
          session.deviceInfoFrom("GrblHAL 1.1f ['\$' for help]"),
          isNotNull,
        );
        expect(session.deviceInfoFrom('ok'), isNull);
      });
    });

    group('and the session of the next link', () {
      test('are built apart, part by part', () {
        final next = driver.openSession();

        expect(next, isNot(same(session)));
        expect(next.protocolService, isNot(same(session.protocolService)));
        expect(next.messagePlane, isNot(same(session.messagePlane)));
      });

      test('share no fragment of a line the first left unfinished', () async {
        session.protocolService.processRawMessage('<Idle|MPos:0.000,');
        session.dispose();

        final next = driver.openSession();
        final framed = <String>[];
        final subscription = next.protocolService.messageStream.listen(
          framed.add,
        );
        next.protocolService.processRawMessage('ok\r\n');
        await pumpEventQueue();

        expect(framed, ['ok']);
        await subscription.cancel();
      });

      /// @spec §spec:grblhal-message-routing — the record of what was sent
      /// is one link's.
      test('share no record of the lines the first sent', () async {
        final sent = await session.messagePlane.outbound(
          const TextWireCommand('G0 X1'),
          MessageOrigin.program,
          send: () {},
        );
        expect(sent, isTrue);
        expect(session.linkMotionRecord.unansweredRunLines, 1);

        final next = driver.openSession();

        expect(next.originRouter, isNot(same(session.originRouter)));
        expect(next.linkMotionRecord.unansweredRunLines, 0);
      });

      test('share no count of the banners the first classified', () {
        session.messagePlane.inbound(
          "GrblHAL 1.1f ['\$' or '\$HELP' for help]",
        );
        session.dispose();

        expect(driver.openSession().messagePlane.controllerStartCount, 0);
      });
    });

    group('disposed', () {
      test('ends its framer\'s stream', () async {
        final done = expectLater(
          session.protocolService.messageStream,
          emitsDone,
        );

        session.dispose();

        await done;
      });

      /// @spec §spec:grblhal-message-routing — a line in flight when the
      /// link closes is never answered, so the record lets it go.
      test('discards the lines in flight, which starts a new epoch of the '
          'record', () async {
        final epoch = session.originRouter.epoch;
        final sent = session.messagePlane.outbound(
          const TextWireCommand('G0 X1'),
          MessageOrigin.operator,
          send: () {},
        );
        expect(await sent, isTrue);

        session.dispose();

        expect(session.originRouter.epoch, isNot(epoch));
      });

      test('builds no part it was never asked for', () {
        var lookups = 0;
        final lazy = GrblHalDriver(
          transport: _MockTransport(),
          link: () => link,
          communication: () {
            lookups++;
            return _unused();
          },
          settings: _unused,
          userTasks: _unused,
          programDirectory: programs,
        );

        lazy.openSession().dispose();

        expect(lookups, 0);
      });
    });
  });
}
