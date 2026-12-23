import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show IntrospectionKind;
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

/// Builds a small flat list mirroring the curated Status tree shape:
/// nested sections then leaves, the structure the cubit derives keys from.
List<HierarchicalItem> _sampleList() => const [
  HierarchicalItem.section(level: 0, title: 'Realtime Status'),
  HierarchicalItem.section(level: 1, title: 'Position'),
  HierarchicalItem.leaf(level: 2, title: 'X', value: '10.0'),
  HierarchicalItem.leaf(level: 2, title: 'Y', value: '20.0'),
  HierarchicalItem.section(level: 0, title: 'Safety'),
  HierarchicalItem.leaf(level: 1, title: 'E-Stop', value: 'clear'),
];

/// The key a saved pin stored as [stored].
PinnedItemKey _k(String stored) => PinnedItemKey.parse(stored);

/// The keys saved pins stored as [stored].
List<PinnedItemKey> _keys(List<String> stored) => stored.map(_k).toList();

void main() {
  group('pinKeyFor (breadcrumb derivation)', () {
    test('joins section ancestry and leaf title with slashes', () {
      final items = _sampleList();
      expect(pinKeyFor(items, 2), _k('Realtime Status/Position/X'));
      expect(pinKeyFor(items, 5), _k('Safety/E-Stop'));
    });

    test('a row under the Pins & Signals section keys by its HAL name', () {
      const items = [
        HierarchicalItem.section(level: 0, title: 'Realtime Status'),
        HierarchicalItem.leaf(level: 1, title: 'State', value: 'Idle'),
        HierarchicalItem.section(level: 0, title: 'Pins & Signals'),
        HierarchicalItem.section(level: 1, title: 'axis'),
        HierarchicalItem.section(level: 2, title: 'x'),
        HierarchicalItem.leaf(level: 3, title: 'pos-cmd', value: '1.0'),
        HierarchicalItem.leaf(level: 1, title: 'estop-out', value: 'False'),
      ];
      expect(
        pinKeyFor(items, 1),
        const PinnedRowKey(['Realtime Status', 'State']),
      );
      expect(pinKeyFor(items, 5), const PinnedHalKey(['axis', 'x', 'pos-cmd']));
      expect(pinKeyFor(items, 6), const PinnedHalKey(['estop-out']));
    });

    test('returns null for a section row (not pinnable)', () {
      final items = _sampleList();
      expect(pinKeyFor(items, 0), isNull);
      expect(pinKeyFor(items, 1), isNull);
    });
  });

  group('resolvePinnedRows (key -> live row)', () {
    test('resolves a present key to its live label and value', () {
      final items = _sampleList();
      final rows = resolvePinnedRows(
        _keys(['Realtime Status/Position/X']),
        items,
      );
      expect(rows, hasLength(1));
      expect(rows.first.key, _k('Realtime Status/Position/X'));
      // Label is the fully-qualified path (top-level category dropped,
      // rejoined with dots), not the bare leaf, so same-named leaves stay
      // distinguishable in the flat pinned list.
      expect(rows.first.label, 'Position.X');
      expect(rows.first.value, '10.0');
      expect(rows.first.isPresent, isTrue);
    });

    test('qualified label disambiguates same-named leaves', () {
      const items = [
        HierarchicalItem.section(level: 0, title: 'Pins & Signals'),
        HierarchicalItem.section(level: 1, title: 'axis'),
        HierarchicalItem.section(level: 2, title: 'x'),
        HierarchicalItem.leaf(level: 3, title: 'pos-cmd', value: '1.0'),
        HierarchicalItem.section(level: 2, title: 'y'),
        HierarchicalItem.leaf(level: 3, title: 'pos-cmd', value: '2.0'),
      ];
      final rows = resolvePinnedRows(
        _keys([
          'Pins & Signals/axis/x/pos-cmd',
          'Pins & Signals/axis/y/pos-cmd',
        ]),
        items,
      );
      expect(rows.map((r) => r.label), ['axis.x.pos-cmd', 'axis.y.pos-cmd']);
    });

    test('renders an absent key identity-only, holding its slot', () {
      final items = _sampleList();
      final rows = resolvePinnedRows(
        _keys(['Realtime Status/Position/X', 'Pins & Signals/joint.0.pos-fb']),
        items,
      );
      expect(rows, hasLength(2));
      expect(rows[1].key, _k('Pins & Signals/joint.0.pos-fb'));
      expect(rows[1].label, 'joint.0.pos-fb');
      expect(rows[1].value, '—');
      expect(rows[1].isPresent, isFalse);
    });

    test('carries the source leaf annotation onto the pinned row', () {
      const items = [
        HierarchicalItem.section(level: 0, title: 'Pins & Signals'),
        HierarchicalItem.section(level: 1, title: 'joint'),
        HierarchicalItem.section(level: 2, title: '0'),
        HierarchicalItem.leaf(
          level: 3,
          title: 'pos-fb',
          value: '1.0',
          annotation: (direction: 'in', type: 'float'),
        ),
      ];
      final rows = resolvePinnedRows(
        _keys(['Pins & Signals/joint/0/pos-fb']),
        items,
      );
      expect(rows.single.annotation, (direction: 'in', type: 'float'));
    });

    test('an absent key has no annotation', () {
      final items = _sampleList();
      final rows = resolvePinnedRows(
        _keys(['Pins & Signals/joint.0.pos-fb']),
        items,
      );
      expect(rows.single.annotation, isNull);
    });

    test('carries the source leaf kind onto the pinned row', () {
      const items = [
        HierarchicalItem.section(level: 0, title: 'Pins & Signals'),
        HierarchicalItem.section(level: 1, title: 'joint'),
        HierarchicalItem.section(level: 2, title: '0'),
        HierarchicalItem.leaf(
          level: 3,
          title: 'pos-fb',
          value: '1.0',
          kind: IntrospectionKind.pin,
        ),
      ];
      final rows = resolvePinnedRows(
        _keys(['Pins & Signals/joint/0/pos-fb']),
        items,
      );
      expect(rows.single.kind, IntrospectionKind.pin);
    });

    test('a curated leaf pins with a null kind (not HAL-backed)', () {
      final rows = resolvePinnedRows(
        _keys(['Realtime Status/Position/X']),
        _sampleList(),
      );
      expect(rows.single.kind, isNull);
    });

    test('a curated leaf with no annotation pins without one', () {
      final items = _sampleList();
      final rows = resolvePinnedRows(
        _keys(['Realtime Status/Position/X']),
        items,
      );
      expect(rows.single.annotation, isNull);
    });

    test('preserves the persisted order, not the tree order', () {
      final items = _sampleList();
      final rows = resolvePinnedRows(
        _keys(['Safety/E-Stop', 'Realtime Status/Position/X']),
        items,
      );
      expect(
        rows.map((r) => r.key),
        _keys(['Safety/E-Stop', 'Realtime Status/Position/X']),
      );
    });
  });
}
