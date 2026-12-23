import '../services/connection_state_provider.dart';
import 'link_fact.dart';

/// Holds a controller fact for the link that is open
/// (§spec:derived-state, §spec:memoized-derivations).
///
/// It binds a [LinkFact] to the owner of the link, so a holder reads and
/// writes the fact without naming the generation. A fact held on one link
/// reads as absent while the link is closed and on the next link, and no
/// call clears it.
class LinkHeld<T extends Object> {
  /// Keys the fact by the generation [link] reports.
  LinkHeld(ConnectionStateProvider link)
    : this.keyedBy(() => link.openLinkGeneration);

  /// Keys the fact by [openLinkGeneration], which returns the generation
  /// of the open link, or null while the link is closed. It serves a
  /// holder built before the owner of the link is.
  LinkHeld.keyedBy(this._openLinkGeneration);

  final int? Function() _openLinkGeneration;
  final LinkFact<T> _fact = LinkFact<T>();

  /// The value held on the open link, or null when the open link holds
  /// none or the link is closed.
  T? get open => _fact.read(_openLinkGeneration());

  /// Holds [value] as a fact of the open link. A value that arrives with
  /// no link open belongs to no link and is dropped.
  void hold(T value) {
    final generation = _openLinkGeneration();
    if (generation == null) return;
    _fact.hold(value, generation);
  }

  /// Returns the value held on the open link, first holding the one
  /// [create] makes when it holds none. Returns null while the link is
  /// closed.
  ///
  /// It serves a record that gathers a link's facts as they arrive: each
  /// link starts from a record of its own.
  T? openOr(T Function() create) {
    final generation = _openLinkGeneration();
    if (generation == null) return null;
    final held = _fact.read(generation);
    if (held != null) return held;
    final made = create();
    _fact.hold(made, generation);

    return made;
  }

  /// Drops the held value, for a fact the controller may have changed on
  /// the open link.
  void forget() => _fact.forget();
}
