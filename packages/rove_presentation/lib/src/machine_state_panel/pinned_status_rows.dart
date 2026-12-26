import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show IntrospectionKind;
import 'package:equatable/equatable.dart';
import 'package:rove_application/rove_application.dart';

import 'hierarchical_item.dart';
import 'machine_state_hierarchy_builder.dart';

/// A single resolved pinned row: the persisted pin [key] paired with the
/// live [label]/[value] of its source row in the current flat list. When the
/// source row is absent from the current snapshot, [isPresent] is false and
/// [value] is the identity-only dash so the slot holds its place
/// (§spec:pinned-status-items).
class PinnedStatusRow extends Equatable {
  final PinnedItemKey key;
  final String label;
  final String value;

  /// Subdued trailing annotation (decoded direction and type for a pinned
  /// Pins & Signals row), carried from the source leaf so the pinned row
  /// matches its tree counterpart (SPEC §spec:live-introspection). Null for
  /// a curated row or an absent key.
  final ({String direction, String type})? annotation;

  /// The HAL object kind when this row is a Pins & Signals leaf
  /// (§spec:live-introspection), else null. A non-null kind marks the row
  /// as HAL-sampleable: its [label] is the HAL node name the bridge reads
  /// at display rate, and the region overlays the sampled value.
  final IntrospectionKind? kind;
  final bool isPresent;

  /// Whether [value] is a last known one ([HierarchicalItem.isOverdue]).
  final bool isOverdue;

  const PinnedStatusRow({
    required this.key,
    required this.label,
    required this.value,
    required this.isPresent,
    this.annotation,
    this.kind,
    this.isOverdue = false,
  });

  /// This row with its value replaced by a display-rate sample
  /// (§spec:live-introspection, Full-rate value sampling); all other fields
  /// keep the slow-tree counterpart's label, annotation, and kind.
  PinnedStatusRow withValue(String value) => PinnedStatusRow(
    key: key,
    label: label,
    value: value,
    isPresent: isPresent,
    annotation: annotation,
    kind: kind,
    isOverdue: isOverdue,
  );

  @override
  List<Object?> get props => [
    key,
    label,
    value,
    annotation,
    kind,
    isPresent,
    isOverdue,
  ];
}

/// Derive the pin key for the row at [index] in [items], or null when the
/// row is a section (sections are not pinnable). The key is the titles of
/// the row's enclosing sections (each the nearest preceding row at a lower
/// level) plus the leaf title; a row under the Pins & Signals section keys
/// by its HAL name instead. Stable across the per-tick rebuild because it
/// depends only on structure, not identity.
PinnedItemKey? pinKeyFor(List<HierarchicalItem> items, int index) {
  if (index < 0 || index >= items.length) return null;
  final item = items[index];
  if (!item.isLeaf) return null;

  final ancestry = <String>[];
  var level = item.level;
  for (var i = index - 1; i >= 0 && level > 0; i--) {
    final candidate = items[i];
    if (candidate.isSection && candidate.level < level) {
      ancestry.insert(0, candidate.title);
      level = candidate.level;
    }
  }
  final path = [...ancestry, item.title];
  if (path.first == MachineStateHierarchyBuilder.pinsSignalsSectionTitle) {
    return PinnedHalKey(path.sublist(1));
  }
  return PinnedRowKey(path);
}

/// Resolve persisted [keys] against the live [items] in persisted order.
/// A present key yields its live label/value; an absent key yields an
/// identity-only row (dash value) that holds its slot.
List<PinnedStatusRow> resolvePinnedRows(
  List<PinnedItemKey> keys,
  List<HierarchicalItem> items,
) {
  final byKey = <PinnedItemKey, HierarchicalItem>{};
  for (var i = 0; i < items.length; i++) {
    final key = pinKeyFor(items, i);
    if (key != null) byKey[key] = items[i];
  }

  return [
    for (final key in keys)
      if (byKey[key] case final item?)
        // byKey holds only leaf items (pinKeyFor returns null otherwise),
        // and a leaf always has a non-null value.
        PinnedStatusRow(
          key: key,
          label: _qualifiedLabel(key),
          value: item.value!,
          annotation: item.annotation,
          kind: item.kind,
          isPresent: true,
          isOverdue: item.isOverdue,
        )
      else
        PinnedStatusRow(
          key: key,
          label: _qualifiedLabel(key),
          value: '—',
          isPresent: false,
        ),
  ];
}

/// Display label for a pinned row. A HAL pin reads as its canonical name
/// (`axis.x.pos-cmd`); a curated row reads as its path with the top-level
/// panel category dropped, rejoined with `.`. Same-named leaves under
/// different parents (`axis.x.foo` vs `axis.y.foo`) stay distinguishable
/// in the flat pinned list — the bare leaf would collapse them. The key
/// remains the stable identity.
String _qualifiedLabel(PinnedItemKey key) => switch (key) {
  PinnedHalKey(:final halName) => halName,
  PinnedRowKey(:final path) when path.length <= 1 => path.join('/'),
  PinnedRowKey(:final path) => path.skip(1).join('.'),
};
