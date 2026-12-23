@Tags(['hardware'])
library;

import 'dart:io';

import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'controller_test_fixture.dart';

/// First hardware smoke test: connection lifecycle.
///
/// Validates the fixture works end-to-end and that basic connection
/// operations behave correctly against a real grblHAL controller.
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

  late ControllerTestFixture fixture;

  setUp(() async {
    fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
    }
  });

  tearDown(() async => fixture.tearDown());

  group('Connection lifecycle', () {
    test('fixture reaches Idle after reset sequence', () async {
      // The fixture's setUp already ran the reset sequence.
      // Verify machine is Idle by requesting a fresh status report.
      final status = await fixture.requestStatus();
      expect(status, equals(MachineStatus.idle));
    });

    test('status report confirms idle state', () async {
      final result = await fixture.sendRealtimeAndWait(
        0x87,
        (msg) => msg.type == GrblMessageResultType.statusUpdate,
      );

      expect(result, isA<StatusUpdateResult>());
      final statusResult = result as StatusUpdateResult;
      expect(statusResult.status, equals(MachineStatus.idle));
    });

    test('disconnect and reconnect succeeds', () async {
      // Disconnect
      await fixture.tearDown();

      // Reconnect with a fresh fixture
      fixture = ControllerTestFixture(controllerUrl);
      await fixture.setUp();

      final status = await fixture.requestStatus();
      expect(status, equals(MachineStatus.idle));
    });

    test('controller responds to settings query', () async {
      final result = await fixture.sendAndWait(
        '\$\$',
        (msg) => msg.type == GrblMessageResultType.configurationSettingReceived,
      );

      expect(result, isA<ConfigurationSettingResult>());
    });
  });

  group('Hold state recovery', () {
    test('reconnect to controller in Hold detects hold state', () async {
      // Put machine into Run then Hold by sending a long slow move.
      fixture.send('G91 G1 X50 F60');

      // Wait for machine to start running, then send feed hold.
      await Future<void>.delayed(const Duration(seconds: 1));

      // Send feed hold (0x21 = '!')
      fixture.sendRealtime(0x21);

      // Wait for Hold state (poll status to detect it)
      await Future<void>.delayed(const Duration(milliseconds: 500));
      fixture.sendRealtime(0x87);

      final holdStatus = await fixture.waitFor(
        (msg) => msg is StatusUpdateResult && msg.status == .hold,
        timeout: const Duration(seconds: 10),
      );
      expect((holdStatus as StatusUpdateResult).status, MachineStatus.hold);

      // Disconnect (simulating Rove close)
      await fixture.tearDown();

      // Reconnect raw (without reset sequence) to simulate user reconnecting
      // to a controller that's still in Hold.
      final ws = await WebSocket.connect(controllerUrl);
      final parser = GrblMessageParser(GrblRealtimeReportParser());
      final messages = <GrblMessageResult>[];

      final sub = ws.listen(
        wholeLines((line) {
          final result = parser.parseMessage(content: line);
          if (result.isSuccess) messages.add(result.value);
        }),
      );

      // Send status request (0x87) — what the init service does first
      ws.add(String.fromCharCode(0x87));
      await Future<void>.delayed(const Duration(seconds: 2));

      // Find the status update
      final statusMessages = messages.whereType<StatusUpdateResult>().toList();
      expect(
        statusMessages,
        isNotEmpty,
        reason: 'Should receive at least one status report',
      );

      // Machine should still be in Hold
      expect(statusMessages.last.status, equals(MachineStatus.hold));

      // Send cycle start (0x7E = '~') to resume
      ws.add(String.fromCharCode(0x7E));

      // Wait for machine to leave Hold and reach Idle
      await Future<void>.delayed(const Duration(seconds: 10));

      // Clean up: return to absolute mode
      ws.add('G90\r\n');
      await Future<void>.delayed(const Duration(seconds: 1));

      await sub.cancel();
      await ws.close();

      // Re-create fixture for tearDown
      fixture = ControllerTestFixture(controllerUrl);
      await fixture.setUp();
    });
  });
}
