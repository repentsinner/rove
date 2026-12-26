import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show IntrospectionKind;
import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Represents a single item in the hierarchical machine state flat list
@immutable
class HierarchicalItem extends Equatable {
  /// The hierarchical level (0-4) determining indentation depth
  final int level;

  /// Display title/label for this item
  final String title;

  /// Optional value to display (null for section headers, actual value for data items)
  final String? value;

  /// Optional subdued trailing annotation rendered after the value
  /// (SPEC §spec:live-introspection). A Pins & Signals leaf carries its
  /// decoded direction and type (`in` `float`) as two aligned columns;
  /// curated coordinate / safety / performance rows carry none.
  final ({String direction, String type})? annotation;

  /// Whether this item represents a section header (for sticky scroll behavior)
  final bool isSection;

  /// The HAL object kind for a Pins & Signals leaf (SPEC
  /// §spec:live-introspection), carried through from the introspection
  /// node so a pinned row can be sampled by name at display rate
  /// (§spec:pinned-status-items). Null for curated coordinate / safety /
  /// performance rows and section headers, which are not HAL-backed.
  final IntrospectionKind? kind;

  const HierarchicalItem({
    required this.level,
    required this.title,
    this.value,
    this.annotation,
    this.isSection = false,
    this.kind,
  });

  /// Create a leaf item (has value, not a section). [annotation] is an
  /// optional subdued trailing label (the decoded type/direction for a
  /// Pins & Signals row); [kind] is the HAL object kind for a Pins &
  /// Signals leaf (null for curated rows).
  const HierarchicalItem.leaf({
    required this.level,
    required this.title,
    required String this.value,
    this.annotation,
    this.kind,
  }) : isSection = false;

  /// Create a section header (no value, is a section)
  const HierarchicalItem.section({required this.level, required this.title})
    : value = null,
      annotation = null,
      isSection = true,
      kind = null;

  /// Whether this item is a leaf/data item (has value and is not a section)
  bool get isLeaf => value != null && !isSection;

  @override
  List<Object?> get props => [level, title, value, annotation, isSection, kind];

  @override
  String toString() {
    final indent = '  ' * level;
    if (isLeaf) {
      return '$indent$title: $value';
    } else if (isSection) {
      return '$indent$title (section)';
    } else {
      return '$indent$title';
    }
  }
}
