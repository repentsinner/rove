import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/services/communication_coordination_service.dart';

/// Fake transport that exposes stream controllers for test control
class FakeTransportService implements TransportService {
  final StreamController<String> _messageController =
      StreamController<String>.broadcast();
  final StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();
  final StreamController<TransportFailure> _errorController =
      StreamController<TransportFailure>.broadcast();

  bool _isConnected = false;

  /// Recorded raw byte payloads for test verification
  final List<List<int>> sentRawBytes = [];

  /// Recorded text messages for test verification
  final List<String> sentMessages = [];

  @override
  Stream<String> get messageStream => _messageController.stream;

  @override
  Stream<bool> get connectionStateStream => _connectionController.stream;

  @override
  Stream<TransportFailure> get errorStream => _errorController.stream;

  @override
  bool get isConnected => _isConnected;

  @override
  String get currentUrl => 'ws://test:81';

  @override
  Future<void> connect(String url) async {
    _isConnected = true;
    _connectionController.add(true);
  }

  @override
  Future<void> disconnect() async {
    _isConnected = false;
    _connectionController.add(false);
  }

  @override
  void sendMessage(String message) {
    sentMessages.add(message);
  }

  @override
  void sendRawBytes(List<int> bytes) {
    sentRawBytes.add(List.of(bytes));
  }

  @override
  void dispose() {
    _messageController.close();
    _connectionController.close();
    _errorController.close();
  }

  /// Simulate receiving a raw message from the device
  void simulateMessage(String message) {
    _messageController.add(message);
  }

  /// Simulate a transport-level error (e.g. socket reset)
  void simulateTransportError(TransportFailure error) {
    _errorController.add(error);
  }
}

/// Fake protocol service that subscribes to transport on start(),
/// mirroring real GrblProtocolService behavior.
///
/// Key behavior: processRawMessage() emits on the protocol stream
/// and returns null (matching GrblProtocolService's ProtocolService
/// implementation).
class FakeProtocolService implements ProtocolService {
  FakeProtocolService(this._transport);

  final FakeTransportService _transport;
  final StreamController<String> _messageController =
      StreamController<String>.broadcast();
  StreamSubscription<String>? _transportSubscription;

  @override
  Stream<String> get messageStream => _messageController.stream;

  @override
  int get defaultPollingIntervalMs => 8;

  @override
  String? processRawMessage(String rawMessage) {
    // Emit on stream (like real GrblProtocolService via _processCompleteMessage)
    _messageController.add(rawMessage);
    // Return null (like GrblProtocolService.processRawMessage)
    return null;
  }

  @override
  String formatCommand(String command) => '$command\r\n';

  @override
  List<int> formatRawBytesCommand(List<int> bytes) => bytes;

  @override
  void start() {
    // Subscribe to transport, just like real GrblProtocolService._startListening()
    _transportSubscription ??= _transport.messageStream.listen((raw) {
      processRawMessage(raw);
    });
  }

  @override
  void stop() {
    _transportSubscription?.cancel();
    _transportSubscription = null;
  }

  @override
  void reset() {}

  @override
  void dispose() {
    stop();
    _messageController.close();
  }
}

void main() {
  /// @spec §spec:transport — Communication coordination between transport and protocol layers
  group('CommunicationCoordinationService', () {
    late FakeTransportService transport;
    late FakeProtocolService protocol;
    late CommunicationCoordinationService coordination;

    setUp(() {
      transport = FakeTransportService();
      protocol = FakeProtocolService(transport);
      coordination = CommunicationCoordinationService(
        transportService: transport,
        protocolService: protocol,
      );
    });

    tearDown(() {
      coordination.dispose();
    });

    test(
      'each transport message produces exactly one output message',
      () async {
        final messages = <String>[];
        final sub = coordination.messageStream.listen(messages.add);

        // Connect starts protocol processing via transport connection event
        await coordination.connect('ws://test:81');

        // Allow any pending stream events to propagate, then clear
        await Future<void>.delayed(Duration.zero);
        messages.clear();

        // Simulate a status report arriving on the transport
        transport.simulateMessage('<Idle|MPos:0.000,0.000,0.000>');

        // Allow stream propagation through transport → protocol → coordination
        await Future<void>.delayed(Duration.zero);

        expect(
          messages.length,
          equals(1),
          reason:
              'Each transport message must produce exactly one output '
              'message. A count of 2 indicates the coordination service is '
              'double-processing via both a direct transport subscription and '
              'the protocol service stream.',
        );
        expect(messages.first, '<Idle|MPos:0.000,0.000,0.000>');

        await sub.cancel();
      },
    );

    test('multiple rapid messages each produce exactly one output', () async {
      final messages = <String>[];
      final sub = coordination.messageStream.listen(messages.add);

      await coordination.connect('ws://test:81');

      // Allow any pending stream events to propagate, then clear
      await Future<void>.delayed(Duration.zero);
      messages.clear();

      transport.simulateMessage('<Idle|MPos:0.000,0.000,0.000>');
      transport.simulateMessage('ok');
      transport.simulateMessage('<Run|MPos:10.000,5.000,0.000>');

      await Future<void>.delayed(Duration.zero);

      expect(
        messages.length,
        equals(3),
        reason:
            'Three transport messages must produce exactly three output '
            'messages, not six.',
      );

      await sub.cancel();
    });

    /// @spec §spec:connection-lifecycle — Connection lifecycle: transport connect + protocol start
    group('connect and disconnect', () {
      test('connect starts protocol processing', () async {
        await coordination.connect('ws://test:81');
        await Future<void>.delayed(Duration.zero);

        // Verify protocol is started by sending a message through
        final messages = <String>[];
        final sub = coordination.messageStream.listen(messages.add);

        transport.simulateMessage('ok');
        await Future<void>.delayed(Duration.zero);

        expect(messages, hasLength(1));
        expect(messages.first, 'ok');

        await sub.cancel();
      });
    });

    /// @spec §spec:communication-failure-hierarchy — Typed CommunicationFailure error stream
    group('typed error stream', () {
      test('transport errors emit TransportFailure', () async {
        await coordination.connect('ws://test:81');

        final failures = <CommunicationFailure>[];
        final sub = coordination.errorStream.listen(failures.add);

        transport.simulateTransportError(
          const TransportFailure('socket reset'),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(failures, hasLength(1));
        expect(failures.first, isA<TransportFailure>());
        expect(failures.first.message, contains('socket reset'));

        await sub.cancel();
      });
    });
  });
}
