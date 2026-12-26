import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  late MockCommunicationRepository mockCommRepo;
  // The real record of outbound lines. The mock repository records each
  // line in it, as the command seam does, and every message from the
  // controller passes through its plane, which hands a reply to the run
  // that sent the line.
  late GrblOriginRouter router;
  late GrblMessagePlane plane;

  /// The controller's reply to the oldest line in flight, whoever sent it.
  void ok() => plane.inbound('ok');

  void errorMsg(int code) => plane.inbound('error:$code');

  /// The controller restarts and its banner reaches the seam.
  void banner() => plane.inbound("GrblHAL 1.1f ['\$' or '\$HELP' for help]");

  /// Another subsystem sends [line] on the same link.
  void sendForeign(String line) =>
      plane.outbound(TextWireCommand(line), MessageOrigin.system, send: () {});

  setUpAll(() {
    registerFallbackValue(const StatusRequestCommand());
    registerFallbackValue(MessageOrigin.system);
  });

  setUp(() {
    mockCommRepo = MockCommunicationRepository();
    final link = FakeConnectionStateProvider.opened();
    router = GrblOriginRouter(
      openLinkGeneration: () => link.openLinkGeneration,
    );
    plane = GrblMessagePlane(router);

    when(
      () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((invocation) async {
      final command = invocation.positionalArguments.first as SystemCommand;
      return plane.outbound(
        TextWireCommand(command.command),
        invocation.namedArguments[#origin] as MessageOrigin,
        send: () {},
      );
    });
  });

  /// Identity line indices: command index == file line index.
  List<int> identityIndices(int count) => List.generate(count, (i) => i);

  /// A sender on a link whose controller has reported [rxBufferSize] bytes
  /// of receive capacity. The record owns the capacity, so the report is
  /// how a test sets it.
  CharacterCountingStreamingService createService({
    int rxBufferSize = 128,
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) {
    plane.inbound('<Idle|MPos:0,0,0|Bf:35,$rxBufferSize>');
    return CharacterCountingStreamingService(
      communicationRepository: mockCommRepo,
      lineRecord: router,
      bufferStatusStream: bufferStatusStream,
      plannerBlockCapacity: plannerBlockCapacity,
    );
  }

  group('CharacterCountingStreamingService', () {
    test('sends commands up to buffer capacity then waits', () async {
      // Buffer size = 20 bytes. "G0 X10" = 6 chars + 1 = 7 bytes.
      // Two commands = 14 bytes fits. Third = 21 > 20, should wait.
      final service = createService(rxBufferSize: 20);
      final commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

      final progressList = <StreamingProgress>[];
      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final sub = stream.listen(progressList.add);

      // Allow microtasks to flush
      await Future<void>.delayed(Duration.zero);

      // Should have sent 2 commands (14 bytes), not 3 (21 bytes)
      verify(
        () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
      ).called(2);

      // Latest progress should show 2 sent, 0 acked
      expect(progressList.last.commandsSent, 2);
      expect(progressList.last.commandsAcknowledged, 0);
      expect(progressList.last.bytesInFlight, 14);

      await sub.cancel();
    });

    /// @spec §spec:grblhal-message-routing — a line whose reply the record
    /// proves lost is retired, and the run goes on without sending it again
    group('when a reply is lost', () {
      // "G0 X10" is 8 bytes: two fit a 20-byte buffer.
      const commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

      test('the proof of the loss retires the lines, feeds the next, and '
          'ends the run complete', () async {
        final service = createService(rxBufferSize: 20);
        final progressList = <StreamingProgress>[];
        var done = false;
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(3))
            .listen(progressList.add, onDone: () => done = true);
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsSent, 2);

        // Neither line's reply ever comes. Another subsystem's
        // parser-state query, sent after them, is answered, which proves
        // both lost.
        sendForeign(r'$G');
        plane.inbound('[GC:G0 G54]');
        ok();
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsAcknowledged, 2);
        expect(progressList.last.commandsSent, 3);
        expect(progressList.last.errors, isEmpty);

        ok();
        await Future<void>.delayed(Duration.zero);

        expect(done, isTrue);
        expect(progressList.last.isComplete, isTrue);
        verify(
          () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
        ).called(commands.length);
        await sub.cancel();
      });
    });

    /// @spec §spec:program-execution — a line of the run the link refuses
    /// ends the feed with an error
    group('when the link refuses a line of the run', () {
      const commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

      test('the line leaves the count of lines sent, the feed ends with '
          'an error, and the stream stays open', () async {
        var calls = 0;
        when(
          () => mockCommRepo.sendCommand(any(), origin: any(named: 'origin')),
        ).thenAnswer((invocation) async {
          calls++;
          // The second line never reaches the wire.
          if (calls == 2) return false;
          final command = invocation.positionalArguments.first as SystemCommand;

          return plane.outbound(
            TextWireCommand(command.command),
            invocation.namedArguments[#origin] as MessageOrigin,
            send: () {},
          );
        });
        final service = createService();
        final progressList = <StreamingProgress>[];
        final errors = <Object>[];
        var done = false;
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(3))
            .listen(
              progressList.add,
              onError: errors.add,
              onDone: () => done = true,
            );
        await Future<void>.delayed(Duration.zero);

        expect(errors.single, const ProgramLineNotSent(lineIndex: 1));
        expect(progressList.last.commandsSent, 2);
        expect(progressList.last.bytesInFlight, 14);

        // The lines that were sent are answered, and nothing more is fed.
        ok();
        ok();
        await Future<void>.delayed(Duration.zero);

        expect(calls, 3);
        expect(progressList.last.commandsAcknowledged, 2);
        expect(progressList.last.isComplete, isFalse);
        expect(done, isFalse);
        await sub.cancel();
      });
    });

    /// @spec §spec:program-execution — an `ok` frees buffer space for the
    /// run only when the run sent the line it answers
    group('with another subsystem\'s lines on the link', () {
      // "G0 X10" is 7 bytes and "$G" is 3, in a 19-byte buffer.
      const commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];
      const rxBytes = 19;

      test('a reply to a line sent before the run retires no line of '
          'the run', () async {
        sendForeign(r'$G');
        final service = createService(rxBufferSize: rxBytes);
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(3))
            .listen(progressList.add);
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsSent, 2);

        // The controller answers the query first: it was sent first.
        ok();
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsAcknowledged, 0);
        expect(progressList.last.bytesInFlight, 14);
        // The query's 3 bytes came free, which is not room for 7 more.
        expect(progressList.last.commandsSent, 2);

        await sub.cancel();
      });

      test('a line in flight from another subsystem takes room the run '
          'does not fill', () async {
        sendForeign(r'$G');
        sendForeign(r'$G');
        final service = createService(rxBufferSize: rxBytes);
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(3))
            .listen(progressList.add);
        await Future<void>.delayed(Duration.zero);

        // 6 of 19 bytes are taken, so one 7-byte line fits, not two.
        expect(progressList.last.commandsSent, 1);

        await sub.cancel();
      });

      test('a reply to another subsystem\'s line admits the line that '
          'waited for its room', () async {
        sendForeign(r'$G');
        sendForeign(r'$G');
        final service = createService(rxBufferSize: rxBytes);
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(3))
            .listen(progressList.add);
        await Future<void>.delayed(Duration.zero);

        ok();
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsSent, 2);
        expect(progressList.last.commandsAcknowledged, 0);

        await sub.cancel();
      });

      test('a reply to a line sent during the run is not the run\'s', () async {
        final service = createService(rxBufferSize: rxBytes);
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(3))
            .listen(progressList.add);
        await Future<void>.delayed(Duration.zero);
        sendForeign(r'$G');

        // Replies arrive in send order: two lines of the run, then the
        // query.
        ok();
        ok();
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsAcknowledged, 2);
        expect(progressList.last.commandsSent, 3);

        ok();
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsAcknowledged, 2);
        expect(progressList.last.isComplete, isFalse);

        ok();
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsAcknowledged, 3);
        expect(progressList.last.isComplete, isTrue);

        await sub.cancel();
      });
    });

    /// @spec §spec:program-execution — a controller that restarted no
    /// longer holds what the run fed, so the feed ends with its banner
    group('when the controller restarts under the run', () {
      const commands = ['G0 X10', 'G0 Y10', 'G0 Z10', 'G0 X0', 'G0 Y0'];

      Future<List<StreamingProgress>> startRun(
        CharacterCountingStreamingService service,
      ) async {
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram(commands, lineIndices: identityIndices(5))
            .listen(progressList.add);
        addTearDown(sub.cancel);
        await Future<void>.delayed(Duration.zero);

        return progressList;
      }

      test('a reply after the banner feeds nothing, though the record '
          'reads as an empty buffer', () async {
        final service = createService(rxBufferSize: 20);
        final progressList = await startRun(service);
        expect(progressList.last.commandsSent, 2);

        banner();
        expect(
          router.mayFeed(20),
          isTrue,
          reason: 'the record reads as an empty buffer',
        );
        // A line another subsystem sends after the restart, and its reply.
        sendForeign(r'$G');
        ok();
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsSent, 2);
        verify(
          () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
        ).called(2);
      });

      test(
        'a resume or a flow release after the banner feeds nothing',
        () async {
          final service = createService(rxBufferSize: 20);
          final progressList = await startRun(service);

          banner();
          service
            ..pause()
            ..resume()
            ..flowHold()
            ..flowRelease();
          await Future<void>.delayed(Duration.zero);

          expect(progressList.last.commandsSent, 2);
        },
      );

      test('a closed link ends the feed the same way', () async {
        final service = createService(rxBufferSize: 20);
        final progressList = await startRun(service);

        plane.reset();
        service.resume();
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsSent, 2);
      });
    });

    /// @spec §spec:program-execution — a reply retires a line only of the
    /// run that sent the line it answers
    group('after an earlier run stopped without a controller reset', () {
      test('a reply to the earlier run\'s line retires no line of this '
          'run and attaches no error to it', () async {
        final earlier = createService(rxBufferSize: 20);
        final earlierSub = earlier
            .streamProgram(['G0 X10'], lineIndices: [0])
            .listen((_) {});
        await Future<void>.delayed(Duration.zero);
        earlier.stop();
        await earlierSub.cancel();

        final service = createService(rxBufferSize: 20);
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram(['G0 Y10', 'G0 Z10'], lineIndices: [0, 1])
            .listen(progressList.add);
        await Future<void>.delayed(Duration.zero);
        // The earlier line still holds 8 of 20 bytes: one more fits.
        expect(progressList.last.commandsSent, 1);

        // The controller rejects the earlier run's line.
        errorMsg(22);
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsAcknowledged, 0);
        expect(progressList.last.errors, isEmpty);
        expect(progressList.last.commandsSent, 2);

        ok();
        ok();
        await Future<void>.delayed(Duration.zero);

        expect(progressList.last.commandsAcknowledged, 2);
        expect(progressList.last.errors, isEmpty);
        expect(progressList.last.isComplete, isTrue);

        await sub.cancel();
      });
    });

    test('retires oldest command on ok and sends next', () async {
      final service = createService(rxBufferSize: 20);
      final commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

      final progressList = <StreamingProgress>[];
      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final sub = stream.listen(progressList.add);

      await Future<void>.delayed(Duration.zero);

      // 2 sent so far. Send an ok to retire the first.
      ok();
      await Future<void>.delayed(Duration.zero);

      // Now first command retired (7 bytes freed), third should be sent.
      // bytesInFlight: 7 (second) + 7 (third) = 14
      expect(progressList.last.commandsSent, 3);
      expect(progressList.last.commandsAcknowledged, 1);
      expect(progressList.last.bytesInFlight, 14);

      await sub.cancel();
    });

    /// @spec §spec:program-execution — the feed ends at the first line the
    /// controller refuses
    test('retires a refused line, reports it, ends the feed with an error, '
        'and keeps the stream open', () async {
      final service = createService(rxBufferSize: 20);
      final commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

      final progressList = <StreamingProgress>[];
      final errors = <Object>[];
      var done = false;
      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final sub = stream.listen(
        progressList.add,
        onError: errors.add,
        onDone: () => done = true,
      );

      await Future<void>.delayed(Duration.zero);

      errorMsg(22);
      await Future<void>.delayed(Duration.zero);

      // An error retires the line as an ok does.
      expect(progressList.last.commandsAcknowledged, 1);
      expect(progressList.last.errors.single.errorCode, 22);
      expect(progressList.last.errors.single.lineIndex, 0);
      expect(progressList.last.errors.single.commandText, 'G0 X10');
      expect(
        errors.single,
        const ProgramLineRefused(lineIndex: 0, errorCode: 22),
      );

      // The room the line freed admits nothing more.
      expect(progressList.last.commandsSent, 2);

      // The controller refuses the line it still holds with the held
      // error, and nothing more is fed or reported.
      errorMsg(22);
      await Future<void>.delayed(Duration.zero);

      expect(progressList.last.commandsSent, 2);
      expect(progressList.last.errors, hasLength(1));
      expect(errors, hasLength(1));
      expect(done, isFalse);
      verify(
        () => mockCommRepo.sendCommand(any(), origin: MessageOrigin.program),
      ).called(2);

      await sub.cancel();
    });

    test('a refusal of the last line ends the feed with an error, not as '
        'complete', () async {
      final service = createService();
      final errors = <Object>[];
      var done = false;
      final sub = service
          .streamProgram(['G0 X10'], lineIndices: identityIndices(1))
          .listen((_) {}, onError: errors.add, onDone: () => done = true);
      await Future<void>.delayed(Duration.zero);

      errorMsg(20);
      await Future<void>.delayed(Duration.zero);
      // A resume, as when the operator releases a hold, ends nothing.
      service.resume();
      await Future<void>.delayed(Duration.zero);

      expect(
        errors.single,
        const ProgramLineRefused(lineIndex: 0, errorCode: 20),
      );
      expect(done, isFalse);
      await sub.cancel();
    });

    test('completes when all sent and all acknowledged', () async {
      final service = createService();
      final commands = ['G0 X10', 'G1 Y20'];

      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final progressList = <StreamingProgress>[];
      bool streamDone = false;

      final sub = stream.listen(
        progressList.add,
        onDone: () => streamDone = true,
      );

      await Future<void>.delayed(Duration.zero);

      // Both should be sent (buffer is large enough)
      expect(progressList.last.commandsSent, 2);

      // Ack both
      ok();
      await Future<void>.delayed(Duration.zero);
      ok();
      await Future<void>.delayed(Duration.zero);

      expect(progressList.last.isComplete, true);
      expect(progressList.last.commandsAcknowledged, 2);
      expect(streamDone, true);

      await sub.cancel();
    });

    test('pause stops sending but keeps listening for acks', () async {
      final service = createService();
      final commands = ['G0 X10', 'G0 Y10', 'G0 Z10'];

      final progressList = <StreamingProgress>[];
      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final sub = stream.listen(progressList.add);

      await Future<void>.delayed(Duration.zero);

      // All 3 sent. Pause and ack — should still process acks.
      service.pause();
      ok();
      await Future<void>.delayed(Duration.zero);

      expect(progressList.last.commandsAcknowledged, 1);

      await sub.cancel();
    });

    test('pause prevents sending new commands, resume resumes', () async {
      // Buffer = 12 bytes. "AAAA" = 4+2=6 bytes. Two fit (12), third waits.
      final service = createService(rxBufferSize: 12);
      final commands = ['AAAA', 'BBBB', 'CCCC'];

      final progressList = <StreamingProgress>[];
      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final sub = stream.listen(progressList.add);

      await Future<void>.delayed(Duration.zero);
      expect(progressList.last.commandsSent, 2);

      // Pause before acking
      service.pause();

      // Ack first — frees space, but paused so third should NOT be sent
      ok();
      await Future<void>.delayed(Duration.zero);
      expect(progressList.last.commandsSent, 2);
      expect(progressList.last.commandsAcknowledged, 1);

      // Resume — should now send third
      service.resume();
      await Future<void>.delayed(Duration.zero);
      expect(progressList.last.commandsSent, 3);

      await sub.cancel();
    });

    test('stop clears queue and completes stream', () async {
      final service = createService();
      final commands = ['G0 X10', 'G0 Y10'];

      bool streamDone = false;
      final stream = service.streamProgram(
        commands,
        lineIndices: identityIndices(commands.length),
      );
      final sub = stream.listen((_) {}, onDone: () => streamDone = true);

      await Future<void>.delayed(Duration.zero);

      service.stop();
      await Future<void>.delayed(Duration.zero);

      expect(streamDone, true);

      await sub.cancel();
    });

    test('handles empty command list', () async {
      final service = createService();

      bool streamDone = false;
      final progressList = <StreamingProgress>[];
      final stream = service.streamProgram([], lineIndices: const []);
      final sub = stream.listen(
        progressList.add,
        onDone: () => streamDone = true,
      );

      await Future<void>.delayed(Duration.zero);

      // Empty program: 0 sent, 0 acked, complete
      expect(progressList.last.isComplete, true);
      expect(streamDone, true);

      await sub.cancel();
    });

    test('factory creates independent service instances', () {
      final factory = CharacterCountingStreamingServiceFactory(
        communicationRepository: mockCommRepo,
        lineRecord: router,
      );

      final s1 = factory.create();
      final s2 = factory.create();

      expect(s1, isNot(same(s2)));
      expect(s1, isA<CharacterCountingStreamingService>());
      expect(s2, isA<CharacterCountingStreamingService>());
    });

    group('flow hold (§spec:streaming-flow-hold)', () {
      test('a release with no hold in force reports no progress', () async {
        final service = createService(rxBufferSize: 20);
        final progressList = <StreamingProgress>[];
        final sub = service
            .streamProgram([
              'G0 X10',
              'G0 Y10',
              'G0 Z10',
            ], lineIndices: identityIndices(3))
            .listen(progressList.add);
        await Future<void>.delayed(Duration.zero);
        final reported = progressList.length;

        service.flowRelease();
        await Future<void>.delayed(Duration.zero);

        expect(progressList, hasLength(reported));
        await sub.cancel();
      });

      test('a repeated hold is released by one release', () async {
        final service = createService(rxBufferSize: 20);
        final sub = service
            .streamProgram([
              'G0 X10',
              'G0 Y10',
              'G0 Z10',
            ], lineIndices: identityIndices(3))
            .listen((_) {});
        await Future<void>.delayed(Duration.zero);

        service
          ..flowHold()
          ..flowHold();
        expect(service.isFlowHeld, isTrue);
        service.flowRelease();

        expect(service.isFlowHeld, isFalse);
        await sub.cancel();
      });
    });

    group('Bf:-based planner-drain inference', () {
      late StreamController<
        ({int plannerBlocksAvailable, int rxBytesAvailable})
      >
      bufferStatusController;

      setUp(() {
        bufferStatusController =
            StreamController<
              ({int plannerBlocksAvailable, int rxBytesAvailable})
            >.broadcast();
      });

      tearDown(() {
        bufferStatusController.close();
      });

      test('sets executingLineIndex mid-stream when planner drains', () async {
        // Simulate M6 held-ok scenario:
        // 3 commands: "G0 X10", "T2 M6", "S12000 M3".
        // Buffer=128: all 3 sent immediately.
        // grblHAL acks G0 X10 and T2 M6 (parsed into planner), then
        // holds ok on S12000 M3 (can't execute until M6 completes).
        // Planner drains through M6 → Bf: at capacity.
        // executingLineIndex = last acked = T2 M6 (lineIndex=1).
        final service = createService(
          bufferStatusStream: bufferStatusController.stream,
          plannerBlockCapacity: 15,
        );

        final commands = ['G0 X10', 'T2 M6', 'S12000 M3'];
        final progressList = <StreamingProgress>[];
        final stream = service.streamProgram(
          commands,
          lineIndices: identityIndices(commands.length),
        );
        final sub = stream.listen(progressList.add);

        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsSent, 3);

        // Ack G0 X10 (lineIndex=0)
        ok();
        await Future<void>.delayed(Duration.zero);
        // Ack T2 M6 (lineIndex=1) — grblHAL holds ok on next command
        ok();
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.commandsAcknowledged, 2);

        // Bf: drain — planner executed through M6
        bufferStatusController.add((
          plannerBlocksAvailable: 15,
          rxBytesAvailable: 128,
        ));
        await Future<void>.delayed(Duration.zero);

        // Last acked is T2 M6 (lineIndex=1)
        expect(progressList.last.executingLineIndex, 1);

        await sub.cancel();
      });

      test(
        'does not set executingLineIndex when planner not drained',
        () async {
          // 3 commands, ack first only — pending still has 2 commands.
          // Bf: reports planner NOT drained (10 of 15) → no inference.
          final service = createService(
            bufferStatusStream: bufferStatusController.stream,
            plannerBlockCapacity: 15,
          );

          final commands = ['G0 X10', 'M6', 'G1 Y20'];
          final progressList = <StreamingProgress>[];
          final stream = service.streamProgram(
            commands,
            lineIndices: identityIndices(commands.length),
          );
          final sub = stream.listen(progressList.add);

          await Future<void>.delayed(Duration.zero);

          // Ack first only — pending has [M6, G1 Y20]
          ok();
          await Future<void>.delayed(Duration.zero);

          // Bf: reports planner NOT drained (only 10 of 15 available)
          bufferStatusController.add((
            plannerBlocksAvailable: 10,
            rxBytesAvailable: 128,
          ));
          await Future<void>.delayed(Duration.zero);

          // executingLineIndex should remain null
          expect(progressList.last.executingLineIndex, isNull);

          await sub.cancel();
        },
      );

      test(
        'executingLineIndex uses lineIndices mapping, not command index',
        () async {
          // 3 commands map to file lines 5, 10, 18 (sparse, not identity).
          // grblHAL acks G0 X10 (line=5) and T2 M6 (line=10), holds ok
          // on S12000 M3 (line=18). Planner drains through M6.
          // executingLineIndex = last acked = 10, not command index 1.
          final service = createService(
            bufferStatusStream: bufferStatusController.stream,
            plannerBlockCapacity: 15,
          );

          final commands = ['G0 X10', 'T2 M6', 'S12000 M3'];
          final lineIndices = [5, 10, 18]; // sparse file line mapping
          final progressList = <StreamingProgress>[];
          final stream = service.streamProgram(
            commands,
            lineIndices: lineIndices,
          );
          final sub = stream.listen(progressList.add);

          await Future<void>.delayed(Duration.zero);
          expect(progressList.last.commandsSent, 3);

          // Ack G0 X10 (line=5)
          ok();
          await Future<void>.delayed(Duration.zero);
          // Ack T2 M6 (line=10) — grblHAL holds ok on next
          ok();
          await Future<void>.delayed(Duration.zero);

          // Bf: drain — planner executed through M6
          bufferStatusController.add((
            plannerBlocksAvailable: 15,
            rxBytesAvailable: 128,
          ));
          await Future<void>.delayed(Duration.zero);

          // Last acked is T2 M6 = file line 10
          expect(progressList.last.executingLineIndex, 10);

          await sub.cancel();
        },
      );

      test('clears executingLineIndex when planner refills', () async {
        // After planner drains (executingLineIndex set), new commands enter
        // the planner (plannerBlocksAvailable < capacity). The stale drain
        // inference must clear so Ln: becomes the primary line source.
        final service = createService(
          bufferStatusStream: bufferStatusController.stream,
          plannerBlockCapacity: 15,
        );

        final commands = ['G0 X10', 'T2 M6', 'S12000 M3'];
        final progressList = <StreamingProgress>[];
        final stream = service.streamProgram(
          commands,
          lineIndices: identityIndices(commands.length),
        );
        final sub = stream.listen(progressList.add);

        await Future<void>.delayed(Duration.zero);

        // Ack G0 X10, T2 M6
        ok();
        await Future<void>.delayed(Duration.zero);
        ok();
        await Future<void>.delayed(Duration.zero);

        // Planner drains — executingLineIndex set
        bufferStatusController.add((
          plannerBlocksAvailable: 15,
          rxBytesAvailable: 128,
        ));
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.executingLineIndex, 1);

        // Planner refills — executingLineIndex must clear
        bufferStatusController.add((
          plannerBlocksAvailable: 12,
          rxBytesAvailable: 128,
        ));
        await Future<void>.delayed(Duration.zero);
        expect(progressList.last.executingLineIndex, isNull);

        await sub.cancel();
      });

      test('executingLineIndex is null without bufferStatusStream', () async {
        // Service created without Bf: stream — should never set
        // executingLineIndex.
        final service = createService();

        final commands = ['M5', 'M3'];
        final progressList = <StreamingProgress>[];
        final stream = service.streamProgram(
          commands,
          lineIndices: identityIndices(commands.length),
        );
        final sub = stream.listen(progressList.add);

        await Future<void>.delayed(Duration.zero);

        ok();
        await Future<void>.delayed(Duration.zero);
        ok();
        await Future<void>.delayed(Duration.zero);

        // All progress snapshots should have null executingLineIndex
        for (final p in progressList) {
          expect(p.executingLineIndex, isNull);
        }

        await sub.cancel();
      });
    });
  });
}
