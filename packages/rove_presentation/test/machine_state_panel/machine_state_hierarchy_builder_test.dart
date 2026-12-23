import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

/// @spec §road:execution-wait-reason — the Status panel NAMES why a job is
/// stalled: a controller WAIT (ActivityWaiting) versus a deliberate PAUSE
/// (ActivityHolding). grblHAL never produces a wait reason → not-applicable.
void main() {
  List<HierarchicalItem> buildFor(ActivityState activity) =>
      MachineStateHierarchyBuilder.buildHierarchy(
        coordinatesState: const MachineCoordinatesInitial(),
        lifecycleState: SystemLifecycleState(
          SystemLifecycle.operational(),
          lastKnownSafetyState: const SafetyOk(),
          lastKnownActivityState: activity,
        ),
        performanceState: const MachinePerformanceInitial(),
        safetyState: const MachineSafetyInitial(),
        systemInfoState: const MachineSystemInfoInitial(),
      );

  List<HierarchicalItem> buildForPerformance(
    MachinePerformanceState performanceState,
  ) => MachineStateHierarchyBuilder.buildHierarchy(
    coordinatesState: const MachineCoordinatesInitial(),
    lifecycleState: SystemLifecycleState(
      SystemLifecycle.operational(),
      lastKnownSafetyState: const SafetyOk(),
      lastKnownActivityState: const ActivityExecuting(
        context: ExecutionContext.program,
      ),
    ),
    performanceState: performanceState,
    safetyState: const MachineSafetyInitial(),
    systemInfoState: const MachineSystemInfoInitial(),
  );

  String? valueOf(List<HierarchicalItem> items, String title) {
    for (final item in items) {
      if (item.title == title) return item.value;
    }
    return null;
  }

  // §road:status-level-zero — top sections sit flush at level 0, sub-sections
  // at 1, leaves at 1/2. Renders without the wasted two-space left margin and
  // matches HierarchicalItem's documented "level (0-4)" range.
  test('hierarchy levels normalize to zero-based depth', () {
    final items = buildFor(const ActivityIdle());
    int levelOf(String title) =>
        items.firstWhere((i) => i.title == title).level;

    // Top sections sit flush at 0.
    expect(levelOf('Realtime Status'), 0);
    expect(levelOf('System Info'), 0);

    // Sub-sections of Realtime Status nest at 1.
    expect(levelOf('Core Machine Status'), 1);
    expect(levelOf('Position Information'), 1);
    expect(levelOf('Performance & Execution'), 1);
    expect(levelOf('Safety Systems'), 1);

    // Leaves nest below their section. The Core Machine Status leaf (a
    // sub-section child) sits at 2; the System Info leaf (a direct child of
    // a top section) sits one shallower at 1. Both render as 'Status' here
    // because no machine is connected, distinguished by their level.
    final statusLeaves = items
        .where((i) => i.isLeaf && i.title == 'Status')
        .map((i) => i.level)
        .toList();
    expect(statusLeaves, containsAll(<int>[2, 1]));
  });

  group('core status wait/pause reason', () {
    test('ActivityWaiting(motion) renders the named reason', () {
      final items = buildFor(
        const ActivityWaiting(waitReason: WaitReason.motion),
      );
      expect(valueOf(items, 'Wait Reason'), 'Waiting for motion');
    });

    test('ActivityWaiting(io) renders the named reason', () {
      final items = buildFor(const ActivityWaiting(waitReason: WaitReason.io));
      expect(valueOf(items, 'Wait Reason'), 'Waiting for I/O');
    });

    test('ActivityWaiting(spindle) renders the named reason', () {
      final items = buildFor(
        const ActivityWaiting(waitReason: WaitReason.spindle),
      );
      expect(valueOf(items, 'Wait Reason'), 'Waiting for spindle');
    });

    test('ActivityWaiting(dwell) renders Dwell', () {
      final items = buildFor(
        const ActivityWaiting(waitReason: WaitReason.dwell),
      );
      expect(valueOf(items, 'Wait Reason'), 'Dwell');
    });

    test('ActivityHolding renders Paused', () {
      final items = buildFor(const ActivityHolding(phase: HoldPhase.complete));
      expect(valueOf(items, 'Wait Reason'), 'Paused');
    });

    test('ActivityExecuting renders no Wait Reason row '
        '(grblHAL/normal run → not-applicable)', () {
      final items = buildFor(
        const ActivityExecuting(context: ExecutionContext.program),
      );
      expect(valueOf(items, 'Wait Reason'), isNull);
    });

    test('ActivityIdle renders no Wait Reason row', () {
      final items = buildFor(const ActivityIdle());
      expect(valueOf(items, 'Wait Reason'), isNull);
    });
  });

  // §spec:linuxcnc-program-execution: the Status panel surfaces two distinct
  // line pointers. "Executing line" is the cut position (motion_line, present
  // on both backends). "Interpreter line" is the read frontier (LinuxCNC
  // read_line, ahead of the cut); grblHAL has no frontier so the row is
  // omitted.
  group('executing/interpreter line rows', () {
    test('lineNumber renders as "Executing line", not "Line Number"', () {
      final items = buildForPerformance(
        const MachinePerformanceUpdated(
          executingLine: LineNumberUpdate(lineNumber: 1015),
        ),
      );
      expect(valueOf(items, 'Executing line'), '1015');
      expect(valueOf(items, 'Line Number'), isNull);
    });

    test('interpreterLine renders as a separate "Interpreter line" row', () {
      final items = buildForPerformance(
        const MachinePerformanceUpdated(
          executingLine: LineNumberUpdate(lineNumber: 1015),
          interpreterLine: 2019,
        ),
      );
      expect(valueOf(items, 'Executing line'), '1015');
      expect(valueOf(items, 'Interpreter line'), '2019');
    });

    test('no Interpreter line row when interpreterLine is null (grblHAL)', () {
      final items = buildForPerformance(
        const MachinePerformanceUpdated(
          executingLine: LineNumberUpdate(lineNumber: 1015),
        ),
      );
      expect(valueOf(items, 'Interpreter line'), isNull);
    });
  });
}
