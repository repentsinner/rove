import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';

/// A WebSocket transport that keeps every text frame and realtime byte it
/// writes, in order, so a test can tell what reached the wire after a
/// moment it names.
class RecordingTransport extends WebSocketTransportService {
  /// Every frame written, text as sent and realtime bytes as `0xNN`.
  final List<String> written = [];

  @override
  void sendMessage(String message) {
    written.add(message);
    super.sendMessage(message);
  }

  @override
  void sendRawBytes(List<int> bytes) {
    written.addAll(bytes.map((b) => '0x${b.toRadixString(16)}'));
    super.sendRawBytes(bytes);
  }
}
