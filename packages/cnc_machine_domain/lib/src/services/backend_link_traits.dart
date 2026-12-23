import '../repositories/communication_repository.dart';

/// What the shared communication repository asks about the connected
/// backend's link (§spec:backend-seam). One implementation per controller
/// backend, registered beside its command translator.
///
/// The repository answers the matching [CommunicationRepository] members
/// with these while a backend is connected, and gives its own default
/// while none is.
abstract interface class BackendLinkTraits {
  /// Whether [text] can travel inside a line on this backend's link.
  bool canCarryText(String text);

  /// Whether [line], sent as typed, commands a jog (§spec:jogging).
  bool commandsJog(String line);

  /// Whether the controller can report the machine homed only after it
  /// answers a home command ([HomeCommandAnswered], §spec:homing). Where
  /// it cannot, an unhomed report after the answer is the outcome.
  bool get homedTrailsHomeAnswer;
}
