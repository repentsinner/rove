import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/check_mode_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_backend_grblhal/src/grblhal_command_translator.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

const _banner = 'GrblHAL 1.1f [some info]';

/// What grblHAL writes when `$C` turns check mode on, and off.
const _enabled = '[MSG:Enabled]';
const _disabled = '[MSG:Disabled]';

/// Longer than the service waits for the controller to toggle check mode.
const _pastToggleWait = Duration(seconds: 6);

/// The controller's parser state in its default modes, and the words of it
/// the validation sends back after leaving check mode.
const _defaultParserState =
    '[GC:G0 G54 G17 G21 G90 G94 G40 G49 G98 G50 M5 M9 T0 F0 S0.]';
const _defaultModes = 'G54 G17 G21 G90 G94 G98';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  late MockCommunicationRepository mockCommRepo;
  late StreamController<ControllerMessage> messageController;

  // The real record of outbound lines. The mock repository records each
  // line in it, as the command seam does, and every message from the
  // controller passes through its plane before the service sees it.
  late GrblOriginRouter router;
  late GrblMessagePlane plane;

  /// The controller writes [raw], which reaches the service as the plane
  /// classified it.
  void receive(String raw) => messageController.add(plane.inbound(raw));

  /// The controller leaves check mode as grblHAL does: it reports the
  /// toggle, answers it, and resets.
  void leaveCheckMode() {
    receive(_disabled);
    receive('ok');
    receive(_banner);
  }

  /// Every line the validation fed, in order.
  late List<BackendWireCommand> programLines;

  /// What the controller reports, at once, when asked for its parser
  /// state.
  late String parserState;

  /// Every text line that reached the wire, in order: the validation's,
  /// the toggles, and the empty lines the record sends.
  late List<String> wire;

  /// The check-mode toggles on [wire].
  Iterable<String> toggles() => wire.where((line) => line == r'$C');

  /// Another subsystem sends [line] on the same link.
  void sendForeign(String line) =>
      plane.outbound(TextWireCommand(line), MessageOrigin.system, send: () {});

  setUpAll(() {
    registerFallbackValue(const CheckModeToggleCommand());
    registerFallbackValue(MessageOrigin.system);
  });

  setUp(() {
    mockCommRepo = MockCommunicationRepository();
    messageController = StreamController<ControllerMessage>.broadcast();
    programLines = [];
    wire = [];
    parserState = _defaultParserState;

    final link = FakeConnectionStateProvider.opened();
    router = GrblOriginRouter(
      openLinkGeneration: () => link.openLinkGeneration,
    );
    plane = GrblMessagePlane(router)..attachLink(wire.add);

    when(
      () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((invocation) async {
      final translated = const GrblCommandTranslator().translate(
        invocation.positionalArguments.first as MachineCommand,
      );
      final origin =
          invocation.namedArguments[#origin] as MessageOrigin? ??
          MessageOrigin.system;
      if (translated != null) {
        if (origin == MessageOrigin.program) programLines.add(translated);

        final sent = plane.outbound(
          translated,
          origin,
          send: () {
            if (translated case TextWireCommand(:final text)) wire.add(text);
          },
        );
        if (translated case TextWireCommand(text: r'$G')) {
          scheduleMicrotask(() {
            receive(parserState);
            receive('ok');
          });
        }

        return sent;
      }
      return true;
    });
  });

  tearDown(() {
    messageController.close();
  });

  /// A validation on a link whose controller has reported [rxBufferSize]
  /// bytes of receive capacity.
  CheckModeStreamingService createService({int rxBufferSize = 128}) {
    plane.inbound('<Idle|MPos:0,0,0|Bf:35,$rxBufferSize>');
    // A broadcast stream's cancel future belongs to the root zone, which
    // fake time does not drive. Each listener's cancel completes in the
    // zone that cancels it.
    final messages = Stream<ControllerMessage>.multi((listener) {
      final sub = messageController.stream.listen(listener.addSync);
      listener.onCancel = () {
        unawaited(sub.cancel());

        return Future<void>.value();
      };
    });

    return CheckModeStreamingService(
      communicationRepository: mockCommRepo,
      messageStream: messages,
      lineRecord: router,
    );
  }

  group('CheckModeStreamingService', () {
    group('enter check mode protocol', () {
      test('sends CheckModeToggleCommand and waits for [MSG:Enabled] and '
          'the ok', () async {
        final service = createService();

        // Start validation in a future, simulate protocol responses
        final validateFuture = service.validate(['G0 X10']);

        await Future<void>.delayed(Duration.zero);

        // Verify check mode toggle was sent
        verify(
          () => mockCommRepo.sendCommand(const CheckModeToggleCommand()),
        ).called(1);

        // The controller turns check mode on, then answers the toggle.
        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        // Now command streaming begins — ack the command
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        leaveCheckMode();

        final report = await validateFuture;
        expect(report.results.length, 1);
        expect(report.results.first.ok, true);
      });

      /// A validation of one line under fake time: the controller writes
      /// [script] after the toggle, and the clock runs past the entry wait.
      ({bool fed, Object? error}) enterWith(List<String> script) =>
          fakeAsync((async) {
            final service = createService();
            Object? error;
            unawaited(
              service
                  .validate(['G0 X10'])
                  .then<void>((_) {}, onError: (Object e) => error = e),
            );
            async.flushMicrotasks();
            script.forEach(receive);
            async
              ..flushMicrotasks()
              ..elapse(_pastToggleWait);

            return (fed: programLines.isNotEmpty, error: error);
          });

      test('enters when [MSG:Enabled] comes before the ok, as grblHAL '
          'writes them', () {
        final entry = enterWith([_enabled, 'ok']);
        expect(entry.error, isNull);
        expect(entry.fed, isTrue);
      });

      test('enters when the ok comes before [MSG:Enabled]', () {
        final entry = enterWith(['ok', _enabled]);
        expect(entry.error, isNull);
        expect(entry.fed, isTrue);
      });

      test('times out without [MSG:Enabled]', () {
        final entry = enterWith(['ok']);
        expect(entry.error, isA<TimeoutException>());
        expect(entry.fed, isFalse);
      });

      test('times out without the ok', () {
        final entry = enterWith([_enabled]);
        expect(entry.error, isA<TimeoutException>());
        expect(entry.fed, isFalse);
      });

      test('times out when the controller writes neither', () {
        final entry = enterWith([]);
        expect(entry.error, isA<TimeoutException>());
        expect(entry.fed, isFalse);
      });
    });

    group('stream commands', () {
      /// @spec §spec:program-execution — a reply counts for the feed only
      /// when the feed sent the line it answers
      test('shares the link: another subsystem\'s line takes room, and its '
          'reply is no result', () async {
        // "G0 X10" is 7 bytes and "$G" is 3, in 19 bytes beside the room
        // the record keeps for its markers.
        final service = createService(
          rxBufferSize:
              19 +
              GrblOriginRouter.maxHeldMarkers *
                  GrblProtocolService.wireByteCount(r'$G'),
        );
        final validateFuture = service.validate(['G0 X10', 'G0 Y10']);
        await Future<void>.delayed(Duration.zero);
        receive('ok');
        // Sent after the toggle is answered and before the feed starts.
        sendForeign(r'$G');
        sendForeign(r'$G');
        receive(_enabled);
        await Future<void>.delayed(Duration.zero);

        // 6 of 19 bytes are taken, so one 7-byte line fits, not two.
        verify(
          () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
        ).called(1);

        // The controller rejects one query and answers the other.
        receive('error:8');
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        verify(
          () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
        ).called(1);

        receive('ok');
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        leaveCheckMode();

        final report = await validateFuture;
        expect(report.results.map((r) => r.ok), [true, true]);
      });

      test('feeds nothing after the controller restarts', () async {
        final service = createService(rxBufferSize: 20);
        final validateFuture = service.validate(['G0 X10', 'G0 Y10', 'G0 Z10'])
          // It ends abandoned, which the group below covers.
          ..ignore();
        await Future<void>.delayed(Duration.zero);
        receive('ok');
        receive(_enabled);
        await Future<void>.delayed(Duration.zero);

        receive(_banner);
        sendForeign(r'$G');
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        verify(
          () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
        ).called(2);
        await expectLater(
          validateFuture.timeout(const Duration(seconds: 1)),
          throwsA(isA<CheckModeValidationAbandoned>()),
        );
      });

      test('sends commands with flow control and collects results', () async {
        // Buffer = 20 bytes. "G0 X10" = 6+2 = 8 bytes. Two fit, third waits.
        final service = createService(rxBufferSize: 20);
        final commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

        final validateFuture = service.validate(commands);
        await Future<void>.delayed(Duration.zero);

        // Enter check mode
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        await Future<void>.delayed(Duration.zero);

        // Two commands should have been sent (16 bytes < 20), after the
        // parser-state query and the toggle.
        verify(
          () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
        ).called(4);

        // Ack first command — frees space, third should be sent
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        // Ack second and third
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        // Exit check mode
        leaveCheckMode();

        final report = await validateFuture;
        expect(report.results.length, 3);
        expect(report.hasErrors, false);
        expect(report.results[0].lineIndex, 0);
        expect(report.results[1].lineIndex, 1);
        expect(report.results[2].lineIndex, 2);
      });
    });

    group('error handling', () {
      test('error:N responses produce correct CheckModeLineResult', () async {
        final service = createService();

        final validateFuture = service.validate(['G0 X10', 'INVALID']);
        await Future<void>.delayed(Duration.zero);

        // Enter check mode
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        await Future<void>.delayed(Duration.zero);

        // First command ok, second errors
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive('error:20');
        await Future<void>.delayed(Duration.zero);

        // Exit check mode
        leaveCheckMode();

        final report = await validateFuture;
        expect(report.hasErrors, true);
        expect(report.errors.length, 1);
        expect(report.errors.first.lineIndex, 1);
        expect(report.errors.first.errorCode, 20);
        expect(report.errors.first.ok, false);
      });
    });

    group('exit check mode', () {
      test('sends CheckModeToggleCommand again and waits for the welcome '
          'banner', () async {
        final service = createService();

        final validateFuture = service.validate(['G0 X10']);
        await Future<void>.delayed(Duration.zero);

        // Enter check mode
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        await Future<void>.delayed(Duration.zero);

        // Ack command
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        // The service should now send check mode toggle to exit
        leaveCheckMode();

        await validateFuture;

        // Verify toggle was sent twice (enter + exit)
        verify(
          () => mockCommRepo.sendCommand(const CheckModeToggleCommand()),
        ).called(2);
      });

      /// @spec §spec:backend-seam — leaving check mode resets the
      /// parser, and the controller carries on in the work coordinate
      /// system and units it had
      test('reads the modal state before entering, and sends it back after '
          'the reset that leaves check mode', () async {
        parserState =
            '[GC:G1 G55 G18 G20 G91 G93 G40 G43.1 G99 G51:1,1,2 M3 M8 T2 '
            'F100 S1000.]';
        final service = createService();

        final validateFuture = service.validate(['G0 X10']);
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        leaveCheckMode();
        await validateFuture;

        // The motion mode, the tool length offset, scaling, the spindle and
        // coolant are not sent back: each is a run's, or takes more than
        // its word.
        expect(wire, [
          r'$G',
          r'$C',
          'G0 X10',
          r'$C',
          'G55 G18 G20 G91 G93 G99',
        ]);
      });

      /// @spec §spec:backend-seam — from the toggle that leaves check
      /// mode until the banner that follows it, the link record refuses
      /// every other text line. The reset the toggle causes would cut a
      /// line sent behind it.
      group('between the leaving toggle and the banner', () {
        /// Another subsystem sends [line] on the same link, as a fact
        /// refresh sends a query. Completes with whether it was sent.
        Future<bool> sendOther(String line) => plane.outbound(
          TextWireCommand(line),
          MessageOrigin.refresh,
          send: () => wire.add(line),
        );

        /// The validation [toLeavingToggle] started.
        late Future<CheckModeReport> validation;

        /// Runs a validation of one line up to its leaving toggle.
        Future<void> toLeavingToggle(CheckModeStreamingService service) async {
          validation = service.validate(['G0 X10']);
          await pumpEventQueue();
          receive(_enabled);
          receive('ok');
          await pumpEventQueue();
          receive('ok');
          await pumpEventQueue();
          expect(wire, [r'$G', r'$C', 'G0 X10', r'$C']);
        }

        test('a line another subsystem sends is refused, and never '
            'reaches the wire', () async {
          await toLeavingToggle(createService());

          // Behind the toggle, as a refresh owed during the validation
          // goes out once its last line is answered.
          expect(await sendOther(r'$G'), isFalse);
          receive(_disabled);
          expect(await sendOther(r'$#'), isFalse);
          receive('ok');
          expect(await sendOther(r'$G'), isFalse);
          expect(wire, [r'$G', r'$C', 'G0 X10', r'$C']);

          receive(_banner);
          await validation;
        });

        test('a line sent before the toggle still goes', () async {
          final service = createService();
          validation = service.validate(['G0 X10']);
          await pumpEventQueue();
          receive(_enabled);
          receive('ok');
          await pumpEventQueue();

          // With the validation's line still unanswered, so its toggle
          // has not gone.
          expect(await sendOther(r'$#'), isTrue);
          expect(wire, [r'$G', r'$C', 'G0 X10', r'$#']);

          receive('ok');
          receive('ok');
          await pumpEventQueue();
          leaveCheckMode();
          await validation;
        });

        test('the link takes lines again from the banner on, the '
            'validation\'s own first', () async {
          await toLeavingToggle(createService());

          leaveCheckMode();
          await validation;

          expect(await sendOther(r'$G'), isTrue);
          expect(wire, [r'$G', r'$C', 'G0 X10', r'$C', _defaultModes, r'$G']);
        });

        test('the link stays open when the toggle is not sent', () async {
          final service = createService();
          validation = service.validate(['G0 X10']);
          await pumpEventQueue();
          receive(_enabled);
          receive('ok');
          await pumpEventQueue();
          // The link refuses the leaving toggle, as it does a line it
          // cannot send.
          when(
            () => mockCommRepo.sendCommand(const CheckModeToggleCommand()),
          ).thenAnswer((_) async => false);

          receive('ok');
          await pumpEventQueue();

          expect(wire, [r'$G', r'$C', 'G0 X10']);
          expect(await sendOther(r'$G'), isTrue);
        });

        test('the link takes lines again when the banner never '
            'comes', () {
          fakeAsync((async) {
            final service = createService();
            var ended = false;
            unawaited(service.validate(['G0 X10']).then((_) => ended = true));
            async.flushMicrotasks();
            receive(_enabled);
            receive('ok');
            async.flushMicrotasks();
            receive('ok');
            async.flushMicrotasks();
            bool? refused;
            unawaited(sendOther(r'$G').then((sent) => refused = !sent));
            async.flushMicrotasks();
            expect(refused, isTrue);

            async.elapse(_pastToggleWait);

            expect(ended, isTrue);
            bool? sent;
            unawaited(sendOther(r'$#').then((value) => sent = value));
            async.flushMicrotasks();
            expect(sent, isTrue);
          });
        });
      });

      test('sends nothing back after a restart it did not make', () async {
        parserState =
            '[GC:G0 G55 G17 G20 G90 G94 G40 G49 G98 G50 M5 M9 T0 F0 S0.]';
        final service = createService();

        final validateFuture = service.validate(['G0 X10', 'G0 Y10'])..ignore();
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive(_banner);
        await expectLater(
          validateFuture.timeout(const Duration(seconds: 1)),
          throwsA(isA<CheckModeValidationAbandoned>()),
        );

        expect(wire.where((line) => line.startsWith('G55')), isEmpty);
      });

      /// When a validation of no lines ends under fake time: the
      /// controller enters check mode, then writes [script] after the
      /// second toggle. The validation ends at once, or once the exit wait
      /// runs out.
      ({bool atOnce, bool afterWait}) exitWith(List<String> script) =>
          fakeAsync((async) {
            final service = createService();
            var done = false;
            unawaited(service.validate([]).then((_) => done = true));
            async.flushMicrotasks();
            receive(_enabled);
            receive('ok');
            async.flushMicrotasks();
            script.forEach(receive);
            async.flushMicrotasks();
            final atOnce = done;
            async.elapse(_pastToggleWait);

            return (atOnce: atOnce, afterWait: done);
          });

      test('exits when [MSG:Disabled], the ok and the banner come in '
          'grblHAL\'s order', () {
        expect(exitWith([_disabled, 'ok', _banner]).atOnce, isTrue);
      });

      test('exits when the banner comes before [MSG:Disabled]', () {
        expect(exitWith([_banner, _disabled]).atOnce, isTrue);
      });

      // The banner shows the restart that left check mode. The reset can
      // cut the controller's own [MSG:Disabled] short, and a wait for it
      // would leave the controller in its power-on modes meanwhile.
      test('exits at the banner when [MSG:Disabled] never comes', () {
        expect(exitWith(['ok', _banner]).atOnce, isTrue);
      });

      test('waits out its timeout without the banner', () {
        final exit = exitWith([_disabled, 'ok']);
        expect(exit.atOnce, isFalse);
        expect(exit.afterWait, isTrue);
      });

      test('waits out its timeout when the controller writes neither', () {
        final exit = exitWith([]);
        expect(exit.atOnce, isFalse);
        expect(exit.afterWait, isTrue);
      });
    });

    /// @spec §spec:pre-run-validation — each line of a check-mode
    /// validation gets its own verdict
    group('per-line verdicts', () {
      /// Enters check mode for [commands], answers each line with the
      /// reply in [replies] in turn, and leaves check mode.
      Future<CheckModeReport> validateWith(
        List<String> commands,
        List<String> replies,
      ) async {
        final service = createService();
        final validateFuture = service.validate(commands);
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        for (final reply in replies) {
          receive(reply);
          await Future<void>.delayed(Duration.zero);
        }
        leaveCheckMode();

        return validateFuture;
      }

      test('a refused line\'s held error is cleared, and the lines held '
          'behind it are sent again for verdicts of their own', () async {
        final report = await validateWith(
          ['G0 X10', 'G1 X-999 F0', 'G0 Y5'],
          [
            'ok',
            'error:33',
            // The line held behind the refused one draws the held error,
            // and the empty line clears it.
            'error:33',
            'ok',
            // The line sent again is parsed.
            'ok',
          ],
        );

        expect(report.results, const [
          CheckModeLineResult(lineIndex: 0, ok: true),
          CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 33),
          CheckModeLineResult(lineIndex: 2, ok: true),
        ]);
        expect(wire, [
          r'$G',
          r'$C',
          'G0 X10',
          'G1 X-999 F0',
          'G0 Y5',
          '',
          'G0 Y5',
          r'$C',
          _defaultModes,
        ]);
      });

      test('two refused lines each carry their own code', () async {
        final report = await validateWith(
          ['G21', 'G1 X1', 'G0 X1', 'G4', 'G0 X2'],
          [
            'ok',
            'error:22',
            for (var held = 0; held < 3; held++) 'error:22',
            'ok',
            'ok',
            'error:28',
            'error:28',
            'ok',
            'ok',
          ],
        );

        expect(report.errors, const [
          CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 22),
          CheckModeLineResult(lineIndex: 3, ok: false, errorCode: 28),
        ]);
        expect(report.results.map((r) => r.lineIndex), [0, 1, 2, 3, 4]);
        expect(wire, [
          r'$G',
          r'$C',
          'G21',
          'G1 X1',
          'G0 X1',
          'G4',
          'G0 X2',
          '',
          'G0 X1',
          'G4',
          'G0 X2',
          '',
          'G0 X2',
          r'$C',
          _defaultModes,
        ]);
      });

      test('a refused last line draws one empty line when the validation '
          'ends, ahead of leaving check mode', () async {
        final report = await validateWith(['G21', 'G1 X1'], ['ok', 'error:22']);

        expect(report.errors.single.errorCode, 22);
        expect(wire, [r'$G', r'$C', 'G21', 'G1 X1', '', r'$C', _defaultModes]);
      });
    });

    group('state management', () {
      test('a second validation ends the first and starts once the '
          'controller has left check mode', () async {
        final service = createService();
        final first = service.validate(['G0 X10', 'G0 Y10']);
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        final second = service.validate(['G0 Z10']);
        await Future<void>.delayed(Duration.zero);
        // The first leaves check mode; the second waits for that.
        expect(toggles(), hasLength(2));
        leaveCheckMode();
        await expectLater(
          first.timeout(const Duration(seconds: 1)),
          throwsA(isA<CheckModeValidationAbandoned>()),
        );
        await Future<void>.delayed(Duration.zero);
        expect(toggles(), hasLength(3));

        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        leaveCheckMode();

        final report = await second;
        expect(report.results, const [
          CheckModeLineResult(lineIndex: 0, ok: true),
        ]);
        expect(toggles(), hasLength(4));
      });
    });

    /// @spec §spec:memoized-derivations — a validation is keyed by the
    /// link record's epoch
    group('abandoned', () {
      test('ends at once without a report when the controller restarts, '
          'and sends no exit toggle', () async {
        final service = createService();
        final validateFuture = service.validate(['G0 X10', 'G0 Y10']);
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        receive('ok');
        await Future<void>.delayed(Duration.zero);

        receive(_banner);

        await expectLater(
          validateFuture.timeout(const Duration(seconds: 1)),
          throwsA(isA<CheckModeValidationAbandoned>()),
        );
        // The restart left check mode; a toggle now would enter it.
        expect(toggles(), hasLength(1));
      });

      test('ends when the operator cancels, and leaves check mode once', () {
        fakeAsync((async) {
          final service = createService();
          Object? error;
          var cancelled = false;
          unawaited(
            service
                .validate(['G0 X10', 'G0 Y10'])
                .then<void>((_) {}, onError: (Object e) => error = e),
          );
          async.flushMicrotasks();
          receive(_enabled);
          receive('ok');
          async.flushMicrotasks();

          unawaited(service.cancel().then((_) => cancelled = true));
          async.flushMicrotasks();
          expect(toggles(), hasLength(2));

          leaveCheckMode();
          async.flushMicrotasks();
          expect(cancelled, isTrue);
          expect(error, isA<CheckModeValidationAbandoned>());

          // Nothing toggles check mode on again.
          async.elapse(const Duration(minutes: 1));
          expect(toggles(), hasLength(2));
        });
      });

      // A toggle sent for a validation already cancelled would enter check
      // mode with nothing to leave it.
      test('a validation cancelled before it enters check mode sends no '
          'toggle', () {
        fakeAsync((async) {
          final service = createService();
          Object? error;
          unawaited(
            service
                .validate(['G0 X10'])
                .then<void>((_) {}, onError: (Object e) => error = e),
          );
          unawaited(service.cancel());
          async.flushMicrotasks();

          expect(error, isA<CheckModeValidationAbandoned>());
          expect(toggles(), isEmpty);

          // No step it skipped is left waiting to time out.
          async.elapse(const Duration(minutes: 1));
          expect(toggles(), isEmpty);
        });
      });

      test('cancel is no-op when not validating', () async {
        final service = createService();

        // Should not throw or send any commands
        await service.cancel();

        verifyNever(
          () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
        );
      });
    });

    group('empty command list', () {
      test('validates empty program successfully', () async {
        final service = createService();

        final validateFuture = service.validate([]);
        await Future<void>.delayed(Duration.zero);

        // Enter check mode
        receive('ok');
        await Future<void>.delayed(Duration.zero);
        receive(_enabled);
        await Future<void>.delayed(Duration.zero);

        // No commands to ack — should go straight to exit
        leaveCheckMode();

        final report = await validateFuture;
        expect(report.results, isEmpty);
        expect(report.hasErrors, false);
      });
    });
  });
}
