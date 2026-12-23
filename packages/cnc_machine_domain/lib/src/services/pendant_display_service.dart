import '../value_objects/pendant_action.dart';

/// Outbound service interface for sending display updates to the pendant.
///
/// The infrastructure layer implements this interface by encoding
/// domain display data into device-specific feature report packets
/// (e.g., via `mpg_pendant`'s `PendantConnection.updateDisplay`).
abstract class PendantDisplayService {
  /// Send coordinate and status data to the pendant display.
  void updateDisplay(PendantDisplayData data);

  /// Send the display initialization/reset sequence.
  void resetDisplay();
}
