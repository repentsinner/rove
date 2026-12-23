@Tags(['hardware'])
library;

import 'dart:async';
import 'dart:io';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show ConfigurationSettingResult, GrblMessageResultType;
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:test/test.dart';

import 'controller_test_fixture.dart';
import '../utils/test_backends.dart';

/// Hardware integration tests for ConnectionBloc.
///
/// Exercises the connection FSM against a live grblHAL controller in
/// every reachable machine state. Each test:
/// 1. Uses ControllerTestFixture to put the controller into a target state
/// 2. Disconnects the fixture
/// 3. Connects via ConnectionBloc with real transport + protocol
/// 4. Asserts the FSM reaches Connected with the correct MachineStatus
/// 5. Cleans up so the next test starts from Idle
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

  late EventJournal journal;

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

  setUp(() => journal = EventJournal());
  tearDown(() => journal.close());

  /// Connect via ConnectionBloc to [url] and return the terminal state.
  /// Creates fresh transport + protocol services for each attempt.
  Future<CncConnectionState> connectViaBloc(
    String url,
    EventJournal journal, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final transport = WebSocketTransportService();
    final bloc = connectionBlocOver(
      transport,
      journal: journal,
      handshakeTimeout: const Duration(seconds: 5),
    );

    final completer = Completer<CncConnectionState>();
    final sub = bloc.stream.listen((state) {
      if (state is CncConnected || state is CncConnectionError) {
        if (!completer.isCompleted) completer.complete(state);
      }
    });

    bloc.add(ConnectRequested(url));

    try {
      final result = await completer.future.timeout(timeout);
      return result;
    } finally {
      await sub.cancel();

      // Disconnect cleanly
      if (bloc.state is CncConnected) {
        final disconnected = Completer<void>();
        final dSub = bloc.stream.listen((state) {
          if (state is CncDisconnected && !disconnected.isCompleted) {
            disconnected.complete();
          }
        });
        bloc.add(const DisconnectRequested());
        await disconnected.future.timeout(const Duration(seconds: 3));
        await dSub.cancel();
      }

      await bloc.close();
      transport.dispose();

      // Brief pause to let controller clean up the connection
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// Reset the controller to Idle via a raw fixture connection.
  Future<void> resetToIdle() async {
    final fixture = ControllerTestFixture(controllerUrl);
    await fixture.setUp(); // reset sequence → Idle
    await fixture.tearDown();
    // Let the controller settle after reset
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  group('ConnectionBloc hardware: connect in each machine state', () {
    // ── Check ────────────────────────────────────────────────────────

    test('Check: FSM reaches Connected(Check)', () async {
      final fixture = ControllerTestFixture(controllerUrl);
      try {
        await fixture.setUp();
      } on SocketException {
        markTestSkipped('Controller unreachable at $controllerUrl');
        return;
      }

      // Enter check mode
      fixture.send('\$C');
      await Future<void>.delayed(const Duration(seconds: 2));

      // Confirm Check while still connected
      final status = await fixture.requestStatus();
      if (status != .check) {
        await fixture.tearDown();
        markTestSkipped(
          'Controller did not enter Check mode (got $status) — skipping',
        );
        return;
      }

      // Disconnect fixture — free the port for ConnectionBloc
      await fixture.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 500));

      // Connect via ConnectionBloc — should detect Check
      final state = await connectViaBloc(controllerUrl, journal);

      expect(state, isA<CncConnected>());
      final connected = state as CncConnected;
      expect(connected.machineStatus, equals(MachineStatus.check));

      // Clean up — soft reset exits check mode, then re-home
      final ws = await WebSocket.connect(controllerUrl);
      ws.add(String.fromCharCode(0x18)); // soft reset
      await Future<void>.delayed(const Duration(seconds: 2));
      await ws.close();

      await resetToIdle();
    });

    // ── Sleep ─────────────────────────────────────────────────────────

    test('Sleep: FSM reaches Connected(Sleep)', () async {
      final fixture = ControllerTestFixture(controllerUrl);
      try {
        await fixture.setUp();
      } on SocketException {
        markTestSkipped('Controller unreachable at $controllerUrl');
        return;
      }

      // $62 enables the sleep function (default: off).
      final readResult = await fixture.sendAndWait(
        '\$62',
        (msg) => msg.type == GrblMessageResultType.configurationSettingReceived,
      );
      final original62 = (readResult as ConfigurationSettingResult).value;
      await fixture.waitFor(
        (msg) => msg.type == GrblMessageResultType.acknowledgment,
        timeout: const Duration(seconds: 2),
      );

      if (original62 != '1') {
        final setResult = await fixture.sendAndWait(
          '\$62=1',
          (msg) =>
              msg.type == GrblMessageResultType.acknowledgment ||
              msg.type == GrblMessageResultType.errorAdded,
        );
        if (setResult.type == GrblMessageResultType.errorAdded) {
          await fixture.tearDown();
          markTestSkipped(r'Board does not support sleep ($62)');
          return;
        }
      }

      // Enter sleep mode
      fixture.send('\$SLP');
      await Future<void>.delayed(const Duration(seconds: 2));

      // Confirm Sleep while still connected
      final status = await fixture.requestStatus();
      if (status != .sleep) {
        if (original62 != '1') {
          await fixture.sendAndWait(
            '\$62=$original62',
            (msg) =>
                msg.type == GrblMessageResultType.acknowledgment ||
                msg.type == GrblMessageResultType.errorAdded,
          );
        }
        await fixture.tearDown();
        markTestSkipped(
          'Controller did not enter Sleep mode (got $status) — skipping',
        );
        return;
      }

      // Disconnect fixture — free the port for ConnectionBloc
      await fixture.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 500));

      // Connect via ConnectionBloc — should detect Sleep
      final state = await connectViaBloc(controllerUrl, journal);

      expect(state, isA<CncConnected>());
      final connected = state as CncConnected;
      expect(connected.machineStatus, equals(MachineStatus.sleep));

      // Clean up — soft reset wakes from sleep, restore $62, re-home
      final ws = await WebSocket.connect(controllerUrl);
      ws.add(String.fromCharCode(0x18)); // soft reset wakes from sleep
      await Future<void>.delayed(const Duration(seconds: 2));
      if (original62 != '1') {
        ws.add('\$62=$original62\r\n');
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      await ws.close();

      await resetToIdle();
    });

    // ── Door ──────────────────────────────────────────────────────────

    test('Door: FSM reaches Connected(Door)', () async {
      // Door state requires a physical safety door switch or relay.
      //
      // Software-only simulation (via $61 or $14) is unsafe:
      // grblHAL blocks $ setting writes in Door state (system.c
      // gates on Idle|Alarm|EStop|Check). Once in Door with a
      // floating-active pin, $61 cannot be restored, and every
      // soft reset re-reads the pin → Door loop. Recovery requires
      // a power cycle to reach Alarm (cold boot clears homed flag).
      markTestSkipped(
        'Door test requires physical door switch or relay — '
        'software simulation creates unrecoverable Door loop',
      );
    });
  });
}
