import '../entities/machine_command.dart' as domain;

/// A backend-neutral wire command: the result of translating a domain
/// [domain.MachineCommand] for a specific controller backend (§spec:backend-seam).
///
/// Backends differ in wire *kind* — grblHAL emits realtime bytes or
/// buffered text; LinuxCNC emits a JSON request frame — but the
/// transport already distinguishes binary from text. This sealed form
/// is the contract a [BackendCommandTranslator] returns; the
/// communication repository routes each variant to the matching
/// transport method without knowing which backend produced it.
sealed class BackendWireCommand {
  const BackendWireCommand();
}

/// What becomes of a line the controller's receive buffer has no room for
/// (§spec:grblhal-message-routing).
enum LineAdmission {
  /// The line waits for room and is sent when a reply frees it: a query,
  /// a setting, a console line.
  mayWait,

  /// The line is sent at once or refused. It commands motion or a state
  /// change the operator asked for at this instant, and acting on it later
  /// would move the machine after the operator moved on.
  nowOrNever,
}

/// A text frame sent verbatim over the transport (buffered grbl
/// command line, or a LinuxCNC ProtoJSON request).
final class TextWireCommand extends BackendWireCommand {
  const TextWireCommand(this.text, {this.admission = LineAdmission.mayWait});

  final String text;

  /// Whether the line may wait for room in the receive buffer.
  final LineAdmission admission;
}

/// Raw bytes sent over the transport (grblHAL realtime command).
final class BinaryWireCommand extends BackendWireCommand {
  const BinaryWireCommand(this.bytes);

  final List<int> bytes;
}

/// What translation knows besides the command: the controller's units as
/// it last reported them.
final class TranslationContext {
  const TranslationContext({this.millimetresPerMachineUnit});

  /// Millimetres per controller machine unit, or null before the
  /// controller has reported its units on this link. A backend whose
  /// commands carry lengths in machine units refuses those commands while
  /// this is null.
  final double? millimetresPerMachineUnit;
}

/// Translates domain [domain.MachineCommand]s to a backend's wire form
/// (§spec:backend-seam seam). One implementation per controller backend, which
/// the session of the open link supplies, as it does the handshake
/// (§spec:backend-detection) and the message parser
/// (§spec:connection-lifecycle).
///
/// The generic `CommandTranslator.toGrbl` shape this replaces was a
/// fiction: that translator was entirely grbl. Naming the peers
/// (`GrblCommandTranslator`, `LinuxCncCommandTranslator`) and selecting
/// one at connect removes the per-backend dispatch branch the repository
/// used to carry.
abstract interface class BackendCommandTranslator {
  /// Translate a domain command to its backend wire form, or null when
  /// the backend has no translation for it. A null result is
  /// refused politely by the caller — capability gating keeps
  /// untranslatable commands out of the UI (§spec:deferred-scope).
  BackendWireCommand? translate(
    domain.MachineCommand command, [
    TranslationContext context = const TranslationContext(),
  ]);

  /// The [domain.MachineCommand] subtypes this backend does not translate.
  ///
  /// Declaring them makes a missing translation a decision instead of an
  /// omission: a command is either translated or listed here
  /// (§spec:seam-correctness-testing).
  Set<Type> get unsupportedCommands;
}
