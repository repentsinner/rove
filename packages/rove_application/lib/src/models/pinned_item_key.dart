import 'package:equatable/equatable.dart';

/// Identity of a pinned Status row (§spec:pinned-status-items), persisted
/// per controller profile.
///
/// The application owns this format (§spec:package-structure, Status panel
/// ownership): the status poll reads a [PinnedHalKey] to choose which HAL
/// pins to sample, and the Status view maps its rows onto a key. A key is
/// a path, so it survives the per-tick rebuild of the Status tree, which
/// carries no row identity.
sealed class PinnedItemKey extends Equatable {
  const PinnedItemKey();

  /// The stored prefix of a HAL key. Saved pins carry it, so it stays fixed
  /// whatever the Status view titles its HAL section.
  static const String _halNamespace = 'Pins & Signals';

  static const String _separator = '/';

  /// The key a saved pin stores as [stored]. Every stored string parses, and
  /// parsing then storing returns the same string.
  factory PinnedItemKey.parse(String stored) {
    const halPrefix = '$_halNamespace$_separator';
    if (stored.startsWith(halPrefix)) {
      return PinnedHalKey(stored.substring(halPrefix.length).split(_separator));
    }
    return PinnedRowKey(stored.split(_separator));
  }

  /// The string this key persists as.
  String get stored;

  /// A key is its stored form: a title may hold the separator (grblHAL's
  /// `Auxiliary I/O`), so the segments the Status tree builds a key from
  /// and the segments its stored form parses to can differ for one row.
  @override
  List<Object?> get props => [stored];
}

/// A pinned HAL object (pin, signal or parameter), identified by the
/// segments of its dotted HAL name. The status poll samples these by name
/// at display rate (§spec:live-introspection, Full-rate value sampling).
final class PinnedHalKey extends PinnedItemKey {
  /// The HAL name's dot-separated segments: `axis.x.pos-cmd` is
  /// `['axis', 'x', 'pos-cmd']`.
  final List<String> segments;

  const PinnedHalKey(this.segments);

  /// The dotted HAL name the bridge samples.
  String get halName => segments.join('.');

  @override
  String get stored =>
      [PinnedItemKey._halNamespace, ...segments].join(PinnedItemKey._separator);
}

/// A pinned curated Status row (a coordinate, a performance or safety
/// value), identified by its section path and leaf title. Not HAL-backed.
final class PinnedRowKey extends PinnedItemKey {
  /// Enclosing section titles, outermost first, then the leaf title.
  final List<String> path;

  const PinnedRowKey(this.path);

  @override
  String get stored => path.join(PinnedItemKey._separator);
}
