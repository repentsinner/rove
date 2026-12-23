import 'package:flutter_test/flutter_test.dart';
import 'package:rove_ui/src/widgets/sidebars/workpiece_setup.dart';

/// The secondary side bar renders one title-row tab per member and takes each
/// label from the member's container-spec `title`. Nothing falls back to it:
/// the secondary bar has no activity bar, so an untitled member renders a
/// blank tab (workbench_shell §spec:secondary-sidebar,
/// §spec:view-container-title).
///
/// A primary container may leave `title` null and inherit its activity-item
/// label. The secondary container cannot, which is why this is asserted here
/// and not for the primary specs.
void main() {
  group('secondary side bar member title', () {
    test('manual control container carries a title for its title-row tab', () {
      expect(manualControlSpec().title, isNotNull);
      expect(manualControlSpec().title, isNotEmpty);
    });

    test('title names the container, matching its sole view', () {
      expect(manualControlSpec().title, 'Manual Control');
    });
  });
}
