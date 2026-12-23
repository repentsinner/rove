@Tags(['hardware'])
library;

import 'dart:io';

import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'controller_test_fixture.dart';

/// Hardware test: hold-state initialization recovery.
///
/// Validates that the init sequence (and by extension the parser/transport
/// layer) correctly handles reconnecting to a controller in Hold state.
/// This is the protocol-level validation for the hold-state-init-recovery
/// workstream.
void main() {
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen(
    (record) =>
        print('${record.level.name}: ${record.loggerName}: ${record.message}'),
  );

  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  group('Hold state init recovery', () {
    test(
      'status report from Hold-state controller parses correctly',
      skip:
          'hw-test-fix-transient-setup: closing WebSocket triggers firmware soft reset, clearing Hold state before reconnect',
      () async {
        // Phase 1: Reset to Idle, start a move, feed hold.
        final fixture = ControllerTestFixture(controllerUrl);
        try {
          await fixture.setUp();
        } on SocketException {
          markTestSkipped('Controller unreachable at $controllerUrl');

          return;
        }

        fixture.send('G91 G1 X50 F60');
        await Future<void>.delayed(const Duration(seconds: 1));
        fixture.sendRealtime(0x21); // feed hold

        // Poll for Hold state
        await Future<void>.delayed(const Duration(milliseconds: 500));
        fixture.sendRealtime(0x87);
        await fixture.waitFor(
          (msg) => msg is StatusUpdateResult && msg.status == .hold,
          timeout: const Duration(seconds: 10),
        );
        await fixture.tearDown();

        // Phase 2: Reconnect raw — no reset sequence.
        // This simulates what the init service sees on reconnect.
        final ws = await WebSocket.connect(controllerUrl);
        final parser = GrblMessageParser(GrblRealtimeReportParser());
        final messages = <GrblMessageResult>[];

        final sub = ws.listen(
          wholeLines((line) {
            final result = parser.parseMessage(content: line);
            if (result.isSuccess) {
              print('PARSED: ${result.value.type} — $line');
              messages.add(result.value);
            }
          }),
        );

        // Send status request — the first thing the init service does.
        ws.add(String.fromCharCode(0x87));
        await Future<void>.delayed(const Duration(seconds: 2));

        // Verify we got a status report parsed as statusUpdate (not unknown).
        final statusMessages = messages
            .whereType<StatusUpdateResult>()
            .toList();
        expect(
          statusMessages,
          isNotEmpty,
          reason:
              'Status report from Hold controller must parse as '
              'statusUpdate, not unknown',
        );
        expect(
          statusMessages.last.status,
          equals(MachineStatus.hold),
          reason: 'Controller should still be in Hold',
        );

        // Phase 3: Clean up — resume and return to Idle.
        ws.add(String.fromCharCode(0x7E)); // cycle start
        await Future<void>.delayed(const Duration(seconds: 10));
        ws.add('G90\r\n');
        await Future<void>.delayed(const Duration(seconds: 1));

        await sub.cancel();
        await ws.close();
      },
    );

    test(
      'full reconnect: hold detected, resume, reaches Idle',
      skip:
          'hw-test-fix-transient-setup: closing WebSocket triggers firmware soft reset, clearing Hold state before reconnect',
      () async {
        // Phase 1: Get into Hold state.
        final fixture = ControllerTestFixture(controllerUrl);
        try {
          await fixture.setUp();
        } on SocketException {
          markTestSkipped('Controller unreachable at $controllerUrl');

          return;
        }

        fixture.send('G91 G1 X50 F60');
        await Future<void>.delayed(const Duration(seconds: 1));
        fixture.sendRealtime(0x21); // feed hold

        await Future<void>.delayed(const Duration(milliseconds: 500));
        fixture.sendRealtime(0x87);
        await fixture.waitFor(
          (msg) => msg is StatusUpdateResult && msg.status == .hold,
          timeout: const Duration(seconds: 10),
        );
        await fixture.tearDown();

        // Phase 2: Fresh fixture reconnect — full reset sequence.
        // This sends soft reset which clears Hold and returns to Alarm,
        // then unlock + home gets to Idle.
        final fixture2 = ControllerTestFixture(controllerUrl);
        await fixture2.setUp();

        final status = await fixture2.requestStatus();
        expect(
          status,
          equals(MachineStatus.idle),
          reason: 'Full reset sequence should recover from Hold to Idle',
        );

        // Clean up: return to absolute mode
        await fixture2.sendAndWait(
          'G90',
          (msg) => msg.type == GrblMessageResultType.acknowledgment,
        );
        await fixture2.tearDown();
      },
    );
  });
}
