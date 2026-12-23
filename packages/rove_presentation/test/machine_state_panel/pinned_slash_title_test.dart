import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show SystemLifecycle;
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

/// The Status tree for a controller whose system info names rows with a
/// slash: grblHAL's `Auxiliary I/O`, and a free-form plugin name.
List<HierarchicalItem> _tree() => MachineStateHierarchyBuilder.buildHierarchy(
  coordinatesState: const MachineCoordinatesInitial(),
  lifecycleState: SystemLifecycleState(SystemLifecycle.disconnected()),
  performanceState: const MachinePerformanceInitial(),
  safetyState: const MachineSafetyInitial(),
  systemInfoState: const MachineSystemInfoUpdated(
    systemInfo: {'Auxiliary I/O': '4', 'Plugin: SD card/FS': 'v1'},
  ),
);

void main() {
  for (final title in ['Auxiliary I/O', 'Plugin: SD card/FS']) {
    test('a pinned "$title" row resolves after its key is reloaded', () {
      final items = _tree();
      final index = items.indexWhere((i) => i.title == title);
      final live = pinKeyFor(items, index)!;
      expect(live.stored, 'System Info/$title');

      final reloaded = PinnedItemKey.parse(live.stored);
      expect(reloaded, live);
      final row = resolvePinnedRows([reloaded], items).single;
      expect(row.isPresent, isTrue);
      expect(row.value, items[index].value);
    });
  }
}
