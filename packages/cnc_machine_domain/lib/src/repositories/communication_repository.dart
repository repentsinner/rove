import '../entities/connection_state.dart';
import '../entities/controller_message.dart';
import '../entities/distributor_events.dart';
import '../entities/machine_command.dart';
import '../entities/message_origin.dart';

/// Repository interface for CNC communication operations.
///
/// Defines contracts for sending commands to the CNC machine using a
/// type-safe hierarchical command architecture that models controller
/// execution semantics without coupling to infrastructure concerns.
abstract class CommunicationRepository {
  /// Send a command to the machine (unified interface).
  ///
  /// Accepts both real-time and buffered commands through the sealed class
  /// hierarchy. The implementation dispatches to appropriate execution
  /// paths based on the command type.
  ///
  /// [origin] tags the line for grblHAL message-plane separation
  /// (§spec:grblhal-message-routing): operator-typed console input echoes its
  /// reply to the console, while automated system traffic (the default)
  /// updates the UI models silently. Ignored for backends with native plane
  /// separation (LinuxCNC).
  Future<bool> sendCommand(
    MachineCommand command, {
    MessageOrigin origin = MessageOrigin.system,
  });

  /// How many times the controller has printed its start-up banner on
  /// this repository's links (§spec:program-execution "External State
  /// Reconciliation").
  ///
  /// Counted where inbound messages are first classified, in the order
  /// the controller wrote them, so it is current before any consumer hears
  /// of a message that followed the banner. A reader that noted the count
  /// earlier and finds it higher knows the controller restarted in
  /// between, whichever of its streams delivers first. Zero for a backend
  /// that prints no banner.
  int get controllerStartCount;

  /// Whether the controller gave the units its lengths are in on its last
  /// status report on the open link (LinuxCNC `linear_units`,
  /// §spec:linuxcnc-backend). Null before such a report, and on a backend
  /// whose lengths need no scale. The scale that commands are translated
  /// with is held in the same place, so the two cannot disagree
  /// (§spec:derived-state).
  bool? get machineUnitsReported;

  /// Whether the connected backend has a translation for [command]. A
  /// backend without one learns the fact another way: LinuxCNC's snapshot
  /// carries the offsets a grblHAL `$#` query asks for. False while no
  /// backend is connected.
  bool translates(MachineCommand command);

  /// Whether [line], sent as typed on the connected backend, commands a
  /// jog (§spec:jogging). The console sends such a line under the jog
  /// rule. False while no backend is connected.
  bool commandsJog(String line);

  /// Whether the connected controller can report the machine homed only
  /// after it answers a home command ([HomeCommandAnswered], §spec:homing).
  /// grblHAL can: it writes the homed flag in a report after the change.
  /// LinuxCNC's bridge answers after the snapshot that shows the outcome,
  /// so an unhomed report after its answer is the outcome. False while no
  /// backend is connected.
  bool get homedTrailsHomeAnswer;

  /// Whether [text] can travel inside a line on the connected backend, as
  /// the backend's seam judges it. A value typed into a line, such as a
  /// setting's, is checked with this before it is sent. True while no
  /// backend is connected, because nothing would be sent.
  bool canCarryText(String text);

  /// Check if communication is currently active.
  Future<bool> isConnected();

  /// Check if currently attempting to connect.
  Future<bool> isConnecting();

  /// Get the current connection URL.
  Future<String?> getConnectionUrl();

  /// The backend of the active connection, or null when not connected.
  ///
  /// Selects the per-backend program-execution mechanism (§spec:backend-seam, §spec:linuxcnc-program-execution):
  /// grbl streams; LinuxCNC uploads-opens-runs. The capability set already
  /// gates control availability (§spec:machine-state-abstraction); this names the mechanism, never a
  /// UI affordance.
  Future<ControllerBackend?> getConnectionBackend();

  /// Get device information.
  Future<String?> getDeviceInfo();

  /// Get the current connection error.
  Future<String?> getConnectionError();

  /// Get the current connection status.
  Future<String?> getConnectionStatus();

  /// Stream of sealed connection state changes.
  Stream<CncConnectionState> getConnectionStateStream();

  /// Stream of device information updates.
  Stream<String?> getDeviceInfoStream();

  /// Connect to the machine.
  Future<bool> connect(String url);

  /// Disconnect from the machine.
  Future<bool> disconnect();

  /// Stream of messages received from the machine.
  Stream<ControllerMessage> get messageStream;
}
