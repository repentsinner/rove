import '../entities/console_message.dart';
import '../entities/controller_message.dart';
import '../entities/machine_update.dart';

/// Backend seam (SPEC §spec:backend-seam): per-backend message parser.
///
/// Each controller backend registers a parser that maps raw
/// [ControllerMessage]s into typed domain [MachineUpdate]s. The
/// message distributor is backend-neutral — it routes whatever
/// updates the registered parser emits. Protocol-to-domain mapping
/// (including native-state adaptation per §spec:machine-state-abstraction) happens inside the
/// parser, behind this boundary.
abstract interface class BackendMessageParser {
  /// Parse [message] into zero or more domain updates.
  ///
  /// Returns for every input and never throws. A recognized message that
  /// carries no distributable state (an acknowledgment) yields an empty
  /// list; a message the parser does not recognize yields one
  /// `UnrecognizedMessageUpdate` (§spec:seam-correctness-testing).
  List<MachineUpdate> parse(ControllerMessage message);

  /// Backend-neutral console-message stream (§spec:mdi-console).
  ///
  /// Each backend contributes its own console lines: grbl emits its
  /// $EE-enriched error descriptions and raw replies; LinuxCNC emits
  /// the operator/error messages drained from the bridge error channel.
  /// The console renders these without depending on any backend's
  /// message types.
  Stream<ConsoleMessage> get consoleMessages;
}
