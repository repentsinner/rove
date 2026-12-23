/// Shares the operator's pinned HAL node names from the UI layer down to
/// the display-rate status poll (SPEC §spec:live-introspection, Full-rate
/// value sampling).
///
/// The pinned region (§spec:pinned-status-items) writes the current set of
/// pinned HAL node names; the status poll reads the latest set when
/// building each request, so the bridge samples those names by value every
/// frame and the pinned rows refresh at display rate.
///
/// A plain mutable holder, not a stream: the poll reads the latest set
/// synchronously each tick, and the set changes rarely (only when the
/// operator pins, unpins, reorders, or switches profile). Decouples the
/// domain status service from the application's pinned-set view-model — the
/// service depends on this holder, never on the cubit.
class PinnedHalNamesProvider {
  List<String> _names = const [];

  /// The current pinned HAL node names (dotted, e.g. `axis.x.pos-cmd`).
  /// Empty when nothing HAL-backed is pinned.
  List<String> get names => _names;

  set names(List<String> value) => _names = List.unmodifiable(value);
}
