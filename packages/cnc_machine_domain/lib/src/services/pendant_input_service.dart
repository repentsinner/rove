import '../value_objects/pendant_action.dart';

/// Inbound service interface for receiving pendant input events.
///
/// The infrastructure layer implements this interface by wrapping the
/// device-specific pendant driver (e.g., `mpg_pendant`'s
/// `PendantConnection`). The application layer consumes the stream to
/// map pendant actions to CNC machine commands.
abstract class PendantInputService {
  /// Stream of decoded input events from the pendant.
  Stream<PendantInputEvent> get inputEvents;

  /// Current connection status of the pendant.
  PendantConnectionStatus get connectionStatus;

  /// Stream of connection status changes.
  Stream<PendantConnectionStatus> get connectionStatusStream;

  /// Initiate connection to the pendant device.
  Future<void> connect();

  /// Disconnect from the pendant device.
  Future<void> disconnect();
}
