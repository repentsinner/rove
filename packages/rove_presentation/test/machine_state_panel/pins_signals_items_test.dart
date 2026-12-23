import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

void main() {
  IntrospectionNode node(
    String name, {
    String? value,
    IntrospectionType type = IntrospectionType.bit,
    IntrospectionDirection direction = IntrospectionDirection.in_,
    IntrospectionKind kind = IntrospectionKind.pin,
  }) => IntrospectionNode(
    name: name,
    kind: kind,
    type: type,
    direction: direction,
    value: value,
  );

  group('MachineStateHierarchyBuilder.introspectionItems', () {
    test('empty nodes with no placeholder yields nothing', () {
      expect(
        MachineStateHierarchyBuilder.introspectionItems(const []),
        isEmpty,
      );
    });

    test('empty nodes with placeholder yields header + hint', () {
      final items = MachineStateHierarchyBuilder.introspectionItems(
        const [],
        placeholder: 'Loading…',
      );
      expect(items.map((i) => i.title), ['Pins & Signals', 'Loading…']);
      expect(items.first.level, 0); // top section sits flush at level 0
      expect(items.first.isSection, isTrue);
      expect(items.last.isLeaf, isFalse); // hint is a non-value label
    });

    test('builds a dynamic-depth tree by splitting dotted names', () {
      final items = MachineStateHierarchyBuilder.introspectionItems([
        node('joint.0.pos-fb', value: '1.0'),
        node('joint.0.vel-cmd', value: '0.0'),
        node('joint.1.pos-fb', value: '2.0'),
        node('motion-command-handler.time', value: '291'),
      ]);

      String fmt(HierarchicalItem i) =>
          '${i.level}:${i.title}${i.isSection ? '/section' : '=${i.value}'}';

      // Per-axis dicts nest one extra level (joint/0/leaf); a name with one
      // intermediate segment stays shallow (motion-command-handler/leaf).
      // Levels start at 0 — peer to the curated "Realtime Status"/"System
      // Info" top sections (MachineStateHierarchyBuilder numbers from 0).
      expect(items.map(fmt), [
        '0:Pins & Signals/section',
        '1:joint/section',
        '2:0/section',
        '3:pos-fb=1.0',
        '3:vel-cmd=0.0',
        '2:1/section',
        '3:pos-fb=2.0',
        '1:motion-command-handler/section',
        '2:time=291',
      ]);
    });

    test('sorts by name so subtrees are contiguous (no duplicate headers)', () {
      // Out-of-order input that would duplicate the `joint` header without
      // sorting (review finding #6).
      final items = MachineStateHierarchyBuilder.introspectionItems([
        node('joint.0.a', value: '1'),
        node('axis.x.b', value: '2'),
        node('joint.1.c', value: '3'),
      ]);
      final jointHeaders = items.where(
        (i) => i.isSection && i.title == 'joint',
      );
      expect(jointHeaders, hasLength(1));
    });

    test('a single-segment name is a leaf directly under the top section', () {
      final items = MachineStateHierarchyBuilder.introspectionItems([
        node('estop-out', value: 'False'),
      ]);
      expect(items.map((i) => '${i.level}:${i.title}'), [
        '0:Pins & Signals',
        '1:estop-out',
      ]);
    });

    test('carries the node kind onto the leaf for display-rate sampling', () {
      final items = MachineStateHierarchyBuilder.introspectionItems([
        // Default kind is pin; spindle-speed is a signal.
        node('joint.0.pos-fb', value: '1.0'),
        node('spindle-speed', value: '0.0', kind: IntrospectionKind.signal),
      ]);
      final leaves = items.where((i) => i.isLeaf).toList();
      expect(leaves.map((i) => i.kind), [
        IntrospectionKind.pin,
        IntrospectionKind.signal,
      ]);
      // Section headers carry no kind.
      expect(items.firstWhere((i) => i.isSection).kind, isNull);
    });

    test('an identity-only row (null value) renders a dash', () {
      final items = MachineStateHierarchyBuilder.introspectionItems([
        node('aux.din.0'),
      ]);
      expect(items.last.value, '—');
    });

    test('a leaf carries the decoded type/direction annotation', () {
      final items = MachineStateHierarchyBuilder.introspectionItems([
        node('joint.0.pos-fb', value: '1.0', type: IntrospectionType.float),
      ]);
      expect(items.last.annotation, (direction: 'in', type: 'float'));
    });

    test('section headers carry no annotation', () {
      final items = MachineStateHierarchyBuilder.introspectionItems([
        node('joint.0.pos-fb', value: '1.0'),
      ]);
      final sections = items.where((i) => i.isSection);
      expect(sections, isNotEmpty);
      expect(sections.every((i) => i.annotation == null), isTrue);
    });
  });
}
