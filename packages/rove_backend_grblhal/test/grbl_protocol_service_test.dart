import 'dart:async';

import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:protocol — GrblProtocolService interprets grblHAL text protocol
  group('GrblHALProtocolService', () {
    late GrblProtocolService service;

    setUp(() {
      service = GrblProtocolService();
    });

    tearDown(() {
      service.dispose();
    });

    // Underlying classification logic lives in GrblStringMessage.classify().
    // These tests verify the GrblProtocolService public API delegates correctly.
    group('message type determination', () {
      test('should identify status messages', () {
        final messageType = service.determineMessageType(
          '<Idle|MPos:0,0,0|WPos:0,0,0>',
        );
        expect(messageType, GrblStringMessageType.status);
      });

      test('should identify configuration messages', () {
        final messageType = service.determineMessageType('\$130=200.000');
        expect(messageType, GrblStringMessageType.configuration);
      });

      test('should identify welcome messages', () {
        final messageType = service.determineMessageType(
          'Grbl 1.1f [\'\$\' for help]',
        );
        expect(messageType, GrblStringMessageType.welcome);

        final messageType2 = service.determineMessageType(
          'GrblHAL 1.1f [FlexiHAL]',
        );
        expect(messageType2, GrblStringMessageType.welcome);
      });

      test('should identify acknowledgment messages', () {
        final messageType = service.determineMessageType('ok');
        expect(messageType, GrblStringMessageType.acknowledgment);
      });

      test('should identify error messages', () {
        final messageType = service.determineMessageType('error:1');
        expect(messageType, GrblStringMessageType.error);
      });

      test('should identify other messages', () {
        final messageType = service.determineMessageType(
          '[PLUGIN:Spindle sync v1.02]',
        );
        expect(messageType, GrblStringMessageType.other);
      });
    });

    /// @spec §spec:program-execution — flow control counts the bytes a
    /// line takes in the controller's receive buffer
    group('wire byte count', () {
      test('counts the line and its terminator', () {
        expect(GrblProtocolService.wireByteCount('G0 X10'), 7);
        expect(GrblProtocolService.wireByteCount(''), 1);
        expect(GrblProtocolService.wireByteCount('G1 X1.5 Y2.3 F500'), 18);
      });

      test('counts encoded bytes, not characters, outside ASCII', () {
        // "é" is two bytes in UTF-8, "µ" two, and "✓" three.
        expect(GrblProtocolService.wireByteCount('(café)'), 6 + 1 + 1);
        expect(GrblProtocolService.wireByteCount('(5µm ✓)'), 7 + 1 + 2 + 1);
      });
    });

    group('command formatting', () {
      // grblHAL answers a rejected G-code line a second time when another
      // end-of-line character follows it, and answers every line twice in
      // its critical-alarm and sleep loops, which skip no CR/LF pair. A
      // line with one terminator draws one reply in every state.
      test('ends every line with exactly one line feed', () {
        for (final line in [
          'G0 X10',
          '',
          r'$G',
          r'$J=G91 X1 F100',
          r'$X',
          'G99 Q',
        ]) {
          final formatted = service.formatCommand(line);

          expect(formatted, '$line\n');
          expect(formatted.replaceAll(RegExp('[^\r\n]'), ''), '\n');
        }
      });

      test('should format raw bytes commands unchanged', () {
        final formatted = service.formatRawBytesCommand([0x80, 0x81]);
        expect(formatted, [0x80, 0x81]);
      });
    });

    group('message processing', () {
      late List<GrblStringMessage> receivedMessages;
      late StreamSubscription<GrblStringMessage> messageSubscription;

      setUp(() {
        receivedMessages = [];
        messageSubscription = service.grblMessageStream.listen((message) {
          receivedMessages.add(message);
        });
      });

      tearDown(() async {
        await messageSubscription.cancel();
      });

      test('should process single line messages', () async {
        service.processRawMessage('<Idle|MPos:0,0,0>');

        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages.length, 1);
        expect(receivedMessages[0].content, '<Idle|MPos:0,0,0>');
        expect(receivedMessages[0].type, GrblStringMessageType.status);
      });

      test('should process multi-line messages', () async {
        const multilineMessage = 'Line 1\r\nLine 2\r\nok\r\n';

        service.processRawMessage(multilineMessage);

        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages.length, 3);
        expect(receivedMessages[0].content, 'Line 1');
        expect(receivedMessages[1].content, 'Line 2');
        expect(receivedMessages[2].content, 'ok');
        expect(receivedMessages[2].type, GrblStringMessageType.acknowledgment);
      });

      test('should skip empty lines', () async {
        const messageWithEmptyLines = 'Line 1\r\n\r\nLine 2\r\n';

        service.processRawMessage(messageWithEmptyLines);

        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages.length, 2);
        expect(receivedMessages[0].content, 'Line 1');
        expect(receivedMessages[1].content, 'Line 2');
      });
    });

    /// @spec §spec:grblhal-message-routing — every line reaches the router
    /// as it arrives, so a restart or an alarm is seen while a settings
    /// dump is unanswered
    group('framing while a settings dump is unanswered', () {
      late List<GrblStringMessage> receivedMessages;
      late StreamSubscription<GrblStringMessage> messageSubscription;

      setUp(() {
        receivedMessages = [];
        messageSubscription = service.grblMessageStream.listen((message) {
          receivedMessages.add(message);
        });
        service.formatCommand(r'$$');
      });

      tearDown(() async {
        await messageSubscription.cancel();
      });

      test('emits a status report at once', () async {
        service.processRawMessage('<Hold:0|MPos:0.000,0.000,0.000>\r\n');
        await pumpEventQueue();

        expect(receivedMessages, hasLength(1));
        expect(receivedMessages[0].type, GrblStringMessageType.status);
        expect(receivedMessages[0].content, '<Hold:0|MPos:0.000,0.000,0.000>');
      });

      test('emits each settings line before the dump is answered', () async {
        service.processRawMessage('\$130=750.000\r\n\$131=750.000\r\n');
        await pumpEventQueue();

        expect(receivedMessages.map((m) => m.type), [
          GrblStringMessageType.configuration,
          GrblStringMessageType.configuration,
        ]);
      });

      test('emits a restart banner and an alarm with no ok', () async {
        // The controller restarted with the dump in flight, so the dump's
        // ok never comes.
        service.processRawMessage(
          "GrblHAL 1.1f ['\$' or '\$HELP' for help]\r\n"
          'ALARM:1\r\n'
          '[MSG:Reset to continue]\r\n',
        );
        await pumpEventQueue();

        expect(receivedMessages.map((m) => m.content), [
          "GrblHAL 1.1f ['\$' or '\$HELP' for help]",
          'ALARM:1',
          '[MSG:Reset to continue]',
        ]);
        expect(receivedMessages[0].type, GrblStringMessageType.welcome);
      });

      test('keeps the arrival order of status reports and lines', () async {
        service.processRawMessage(
          '\$130=750.000\r\n<Idle|MPos:0.000,0.000,0.000>\r\n\$131=750.000\r\n',
        );
        await pumpEventQueue();

        expect(receivedMessages.map((m) => m.content), [
          r'$130=750.000',
          '<Idle|MPos:0.000,0.000,0.000>',
          r'$131=750.000',
        ]);
      });
    });

    group('cross-frame line reassembly', () {
      late List<GrblStringMessage> receivedMessages;
      late StreamSubscription<GrblStringMessage> messageSubscription;

      setUp(() {
        receivedMessages = [];
        messageSubscription = service.grblMessageStream.listen((message) {
          receivedMessages.add(message);
        });
      });

      tearDown(() async {
        await messageSubscription.cancel();
      });

      test('holds partial line and prepends to next frame', () async {
        // Frame 1: ends mid-line (no trailing newline after "G")
        service.processRawMessage('[GC:G0 G54 G17 G');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Nothing emitted — entire content is a partial line.
        expect(receivedMessages, isEmpty);

        // Frame 2: completes the line
        service.processRawMessage(
          '21 G90 G94 G49 G98 G50 M5 M9 T2 F0 S0.]\r\n',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, hasLength(1));
        expect(
          receivedMessages[0].content,
          '[GC:G0 G54 G17 G21 G90 G94 G49 G98 G50 M5 M9 T2 F0 S0.]',
        );
      });

      test('complete lines emit while partial line is held', () async {
        // Frame contains two complete lines and one partial.
        service.processRawMessage(
          '[G56:0.000,0.000,0.000,0.000]\r\n'
          'ok\r\n'
          '[GC:G0 G54 G17 G',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Two complete lines emitted, partial held.
        expect(receivedMessages, hasLength(2));
        expect(receivedMessages[0].content, '[G56:0.000,0.000,0.000,0.000]');
        expect(receivedMessages[1].content, 'ok');

        // Next frame completes the partial.
        service.processRawMessage('21 G90 G94 M5 M9 T2 F0 S0.]\r\n');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, hasLength(3));
        expect(
          receivedMessages[2].content,
          '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T2 F0 S0.]',
        );
      });

      test('PLUGIN line split across frames reassembles', () async {
        service.processRawMessage(
          '[PLUGIN:HUANYANG P2A VFD v0.10]\r\n'
          '[PLUGIN:SLB Laser PWM swit',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, hasLength(1));
        expect(receivedMessages[0].content, '[PLUGIN:HUANYANG P2A VFD v0.10]');

        service.processRawMessage('ch v0.01]\r\n');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, hasLength(2));
        expect(
          receivedMessages[1].content,
          '[PLUGIN:SLB Laser PWM switch v0.01]',
        );
      });

      test('status report split across frames reassembles', () async {
        // A controller's stream can go out mid-report: the first frame
        // opens the report and the next one closes it.
        service.processRawMessage(
          '<Hold:0|MPos:0.000,0.000,0.000|Bf:100,1023|FS:0,0|TLR:0|FW',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, isEmpty);

        service.processRawMessage(':grblHAL>\r\n');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, hasLength(1));
        expect(
          receivedMessages[0].content,
          '<Hold:0|MPos:0.000,0.000,0.000|Bf:100,1023|FS:0,0|TLR:0|FW:grblHAL>',
        );
        expect(receivedMessages[0].type, GrblStringMessageType.status);
      });

      test(
        'realtime report without trailing newline emits immediately',
        () async {
          service.processRawMessage(
            '<Idle|MPos:0.000,0.000,0.000|Bf:128,1023|FS:0,0>',
          );
          await Future<void>.delayed(const Duration(milliseconds: 10));

          // Real-time reports are self-framing — don't hold them.
          expect(receivedMessages, hasLength(1));
          expect(receivedMessages[0].type, GrblStringMessageType.status);
        },
      );

      test('reset clears pending fragment', () async {
        service.processRawMessage('[GC:G0 G54 G17 G');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(receivedMessages, isEmpty);

        service.reset();

        // New frame should not prepend stale fragment.
        service.processRawMessage('[GC:G0 G54 G17 G21 M5 T0 F0 S0.]\r\n');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(receivedMessages, hasLength(1));
        expect(receivedMessages[0].content, '[GC:G0 G54 G17 G21 M5 T0 F0 S0.]');
      });
    });

    group('polling', () {
      test('polls at 125 Hz', () {
        expect(service.defaultPollingIntervalMs, 8);
      });
    });

    group('service lifecycle', () {
      test('should reset protocol state', () {
        service.reset();
      });

      test('should close message stream on dispose', () async {
        service.dispose();

        // After dispose, the message stream should be done
        final isDone = await service.grblMessageStream.isEmpty;
        expect(isDone, isTrue);
      });

      test('should handle multiple dispose calls without error', () async {
        service.dispose();
        service.dispose();

        // Stream is still closed after double dispose
        final isDone = await service.grblMessageStream.isEmpty;
        expect(isDone, isTrue);
      });
    });
  });
}
