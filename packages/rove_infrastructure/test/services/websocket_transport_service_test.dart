import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';

void main() {
  /// @spec §spec:platform-scope — Native platform scope: dart:io WebSocket (no web build)
  /// @spec §spec:transport — WebSocket transport sends/receives strings, protocol-agnostic
  group('WebSocketTransportService', () {
    late WebSocketTransportService service;

    setUp(() {
      service = WebSocketTransportService();
    });

    tearDown(() {
      service.dispose();
    });

    test('should initialize with correct default state', () {
      expect(service.isConnected, false);
      expect(service.currentUrl, isEmpty);
    });

    group('stream contracts', () {
      test('messageStream emits no events before any connection', () async {
        final events = <String>[];
        final sub = service.messageStream.listen(events.add);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(events, isEmpty);
        await sub.cancel();
      });

      test(
        'connectionStateStream emits no events before any connection',
        () async {
          final events = <bool>[];
          final sub = service.connectionStateStream.listen(events.add);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(events, isEmpty);
          await sub.cancel();
        },
      );

      test('errorStream emits no events before any connection', () async {
        final events = <TransportFailure>[];
        final sub = service.errorStream.listen(events.add);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(events, isEmpty);
        await sub.cancel();
      });

      test('streams are broadcast (multiple listeners allowed)', () {
        final sub1 = service.messageStream.listen((_) {});
        final sub2 = service.messageStream.listen((_) {});
        final sub3 = service.connectionStateStream.listen((_) {});
        final sub4 = service.connectionStateStream.listen((_) {});

        // No exception means broadcast streams work correctly
        sub1.cancel();
        sub2.cancel();
        sub3.cancel();
        sub4.cancel();
      });
    });

    group('message handling when disconnected', () {
      test('sendMessage is a no-op when not connected', () async {
        final errors = <TransportFailure>[];
        final sub = service.errorStream.listen(errors.add);

        service.sendMessage('test');

        expect(service.isConnected, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(errors, isEmpty);
        await sub.cancel();
      });

      test('sendRawBytes is a no-op when not connected', () async {
        final errors = <TransportFailure>[];
        final sub = service.errorStream.listen(errors.add);

        service.sendRawBytes([0x18]);

        expect(service.isConnected, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(errors, isEmpty);
        await sub.cancel();
      });
    });

    group('connection lifecycle', () {
      test(
        'connect to invalid URL emits error or throws TransportException',
        () async {
          final errors = <TransportFailure>[];
          final connectionStates = <bool>[];
          final errorSub = service.errorStream.listen(errors.add);
          final connSub = service.connectionStateStream.listen(
            connectionStates.add,
          );

          bool threwException = false;
          await runZonedGuarded(
            () async {
              try {
                await service.connect('invalid-url');
              } on Exception catch (_) {
                threwException = true;
              }
              await Future<void>.delayed(const Duration(milliseconds: 200));
            },
            (error, stack) {
              // Async errors from WebSocket internals are acceptable
            },
          );

          final hadError = threwException || errors.isNotEmpty;
          expect(
            hadError,
            isTrue,
            reason: 'Invalid URL must produce an error or exception',
          );

          await errorSub.cancel();
          await connSub.cancel();
        },
      );

      test('disconnect when not connected leaves state unchanged', () async {
        final connectionStates = <bool>[];
        final sub = service.connectionStateStream.listen(connectionStates.add);

        await service.disconnect();

        expect(service.isConnected, isFalse);
        expect(service.currentUrl, isEmpty);

        if (connectionStates.isNotEmpty) {
          expect(connectionStates.last, isFalse);
        }

        await sub.cancel();
      });

      test('disconnect resets currentUrl', () async {
        // Even without a successful connection, disconnect should reset url
        await service.disconnect();
        expect(service.currentUrl, isEmpty);
      });
    });

    group('disposal', () {
      test('dispose sets isConnected to false', () {
        service.dispose();
        expect(service.isConnected, isFalse);
      });

      test('multiple dispose calls do not throw', () {
        service.dispose();
        // Second dispose should not throw
        service.dispose();
        expect(service.isConnected, isFalse);
      });

      test('dispose resets currentUrl', () {
        service.dispose();
        expect(service.currentUrl, isEmpty);
      });
    });

    group('local WebSocket server round-trip', () {
      late HttpServer server;
      late String serverUrl;

      setUp(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        serverUrl = 'ws://127.0.0.1:${server.port}';
        server.transform(WebSocketTransformer()).listen((WebSocket ws) {
          ws.listen((data) {
            // Echo back whatever the client sends
            ws.add('echo:$data');
          });
        });
      });

      tearDown(() async {
        await server.close(force: true);
      });

      test('connect awaits handshake and sets isConnected', () async {
        final states = <bool>[];
        final sub = service.connectionStateStream.listen(states.add);

        await service.connect(serverUrl);
        // Yield to let broadcast stream deliver the event
        await Future<void>.delayed(Duration.zero);

        expect(service.isConnected, isTrue);
        expect(states, contains(true));

        await sub.cancel();
      });

      test(
        'sendMessage delivers data and messageStream receives echo',
        () async {
          await service.connect(serverUrl);

          final completer = Completer<String>();
          final sub = service.messageStream.listen((msg) {
            if (!completer.isCompleted) completer.complete(msg);
          });

          service.sendMessage('hello');

          final echo = await completer.future.timeout(
            const Duration(seconds: 2),
          );
          expect(echo, 'echo:hello');

          await sub.cancel();
        },
      );

      test('disconnect emits false on connectionStateStream', () async {
        await service.connect(serverUrl);

        final states = <bool>[];
        final sub = service.connectionStateStream.listen(states.add);

        await service.disconnect();
        // Yield to let broadcast stream deliver the event
        await Future<void>.delayed(Duration.zero);

        expect(service.isConnected, isFalse);
        expect(states, contains(false));

        await sub.cancel();
      });

      test(
        'a send while the socket is closing is dropped, not thrown',
        () async {
          // A poller keeps sending while a disconnect waits on the close
          // handshake. The link is already closed to senders by then.
          await service.connect(serverUrl);

          final closing = service.disconnect();

          // Send at every step of the close, as a fast poller would.
          const stepsThroughClose = 20;
          for (var step = 0; step < stepsThroughClose; step++) {
            expect(service.isConnected, isFalse, reason: 'step $step');
            expect(() => service.sendRawBytes([0x87]), returnsNormally);
            expect(() => service.sendMessage('G0 X1'), returnsNormally);
            await Future<void>.microtask(() {});
          }
          await closing;
        },
      );

      test('reconnect after disconnect works', () async {
        await service.connect(serverUrl);
        await service.disconnect();

        await service.connect(serverUrl);
        expect(service.isConnected, isTrue);

        final completer = Completer<String>();
        final sub = service.messageStream.listen((msg) {
          if (!completer.isCompleted) completer.complete(msg);
        });

        service.sendMessage('reconnected');

        final echo = await completer.future.timeout(const Duration(seconds: 2));
        expect(echo, 'echo:reconnected');

        await sub.cancel();
      });
    });
  });
}
