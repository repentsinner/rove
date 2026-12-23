import '../entities/controller_message.dart';
import '../entities/machine_command.dart';
import '../entities/message_origin.dart';
import 'backend_command_translator.dart';

/// What happens to a message on its way across the command seam, besides
/// translation (§spec:backend-seam).
///
/// One implementation per controller backend, supplied by the session
/// its driver builds for a link.
/// Backends differ in how much the app has to reconstruct. LinuxCNC's
/// bridge separates the operator's traffic from the system's, so its
/// messages need nothing. grblHAL multiplexes everything over one
/// channel, so the app tracks what it sent to decide which replies the
/// operator should see (§spec:grblhal-message-routing).
abstract interface class MessagePlane {
  /// Turn a raw inbound protocol message into a domain message, deciding
  /// its type and whether it echoes to the operator console.
  ///
  /// Call exactly once per message: a backend may track state per message.
  ControllerMessage inbound(String rawMessage);

  /// Sends [wire] on behalf of [origin] by calling [send], and records it
  /// where the backend attributes replies. Completes with
  /// whether it was sent. [command] is what [wire] translates, and a
  /// backend that attributes replies names it on the reply
  /// ([ControllerMessage.answeredCommand]).
  ///
  /// A backend whose link has a finite receive buffer may hold [wire] back
  /// and call [send] later, when there is room. When it sends at once it
  /// calls [send] before this returns, and an exception from [send]
  /// propagates with nothing recorded.
  Future<bool> outbound(
    BackendWireCommand wire,
    MessageOrigin origin, {
    required void Function() send,
    MachineCommand? command,
  });

  /// Gives the plane [sendLine], with which it sends a line of its own on
  /// the open link: a backend that attributes replies by order sends one
  /// to prove that an earlier reply was lost.
  void attachLink(void Function(String line) sendLine);

  /// Millimetres per machine unit as the controller last reported them on
  /// this link, or null before it has. Translation reads it for commands
  /// that carry lengths in machine units.
  double? get millimetresPerMachineUnit;

  /// Whether the last status frame on this link carried the controller's
  /// units, or null when no frame that carries them has arrived, as on a
  /// backend whose lengths need none.
  bool? get machineUnitsReported;

  /// How many times the controller has printed its start-up banner, as
  /// counted when each inbound message was classified.
  int get controllerStartCount;

  /// Forget everything in flight and drop what waits to be sent: the
  /// session ended, so its replies will never arrive.
  void reset();
}
