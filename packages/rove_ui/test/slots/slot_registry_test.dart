import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_ui/rove_ui.dart';

void main() {
  group('SlotRegistry', () {
    testWidgets('empty registry returns null for every slot', (tester) async {
      const registry = SlotRegistry.empty();
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            expect(registry.build(context, SlotId.jogControls), isNull);
            expect(registry.build(context, SlotId.proRouteSettings), isNull);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(registry.sidebarSlots, isEmpty);
    });

    testWidgets('build returns the registered widget for a slot', (
      tester,
    ) async {
      const sentinel = SizedBox(key: ValueKey('jog-override'));
      final registry = SlotRegistry(
        builders: {SlotId.jogControls: (_) => sentinel},
      );
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            expect(registry.build(context, SlotId.jogControls), same(sentinel));
            // An unregistered slot still returns null.
            expect(registry.build(context, SlotId.proRouteSettings), isNull);
            return const SizedBox.shrink();
          },
        ),
      );
    });

    test('carries sidebar registrations', () {
      final registry = SlotRegistry(
        sidebarSlots: [
          SidebarSlot(
            id: 'pro-tools',
            label: 'Pro',
            icon: const IconData(0xe000),
            contentBuilder: (_) => const SizedBox.shrink(),
            zone: SidebarZone.bottom,
            sortOrder: 400,
          ),
        ],
      );
      expect(registry.sidebarSlots.single.zone, SidebarZone.bottom);
    });
  });

  group('SidebarSlot', () {
    test('defaults to the main zone and sort order 250', () {
      final slot = SidebarSlot(
        id: 'x',
        label: 'X',
        icon: const IconData(0xe001),
        contentBuilder: (_) => const SizedBox.shrink(),
      );
      expect(slot.zone, SidebarZone.main);
      expect(slot.sortOrder, 250.0);
    });
  });
}
