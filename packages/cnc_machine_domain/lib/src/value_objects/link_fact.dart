/// A fact held with the generation of the link it was received on
/// (§spec:derived-state, §spec:memoized-derivations).
///
/// The generation is the key. [read] compares it with the open link's
/// generation and returns null on a mismatch, so a fact of one link reads
/// as absent on the next link and while the link is closed. No call has
/// to clear it when the link changes.
class LinkFact<T extends Object> {
  T? _value;
  int? _generation;

  /// Holds [value] as a fact of the link of [generation].
  void hold(T value, int generation) {
    _value = value;
    _generation = generation;
  }

  /// Returns the held value when it was held under [openGeneration], the
  /// generation of the open link, which is null while the link is closed.
  T? read(int? openGeneration) =>
      openGeneration != null && openGeneration == _generation ? _value : null;

  /// Drops the held value, for a fact the controller may have changed on
  /// an open link.
  void forget() {
    _value = null;
    _generation = null;
  }
}
