import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show ActivityHolding, ActivityWaiting, IntrospectionNode, SafetyState;
import 'package:rove_application/rove_application.dart';

import 'hierarchical_item.dart';

/// Builder class that converts various machine states into hierarchical tree structure
class MachineStateHierarchyBuilder {
  /// Title of the top-level Pins & Signals section (SPEC
  /// §spec:live-introspection). The Status view keys a row under it by its
  /// HAL name (§spec:pinned-status-items).
  static const String pinsSignalsSectionTitle = 'Pins & Signals';

  /// Build the live read-only Status hierarchy from machine state.
  ///
  /// The Status panel carries realtime state only (position, modes,
  /// feed/spindle, overrides, safety) plus system info; the machine
  /// definition renders in the Configuration panel
  /// (§spec:machine-definition-status-split). The raw live signal layer
  /// ([introspectionItems], §spec:live-introspection) follows these
  /// sections as ordinary rows, so the whole Status column scrolls as one
  /// sticky-hierarchical list.
  static List<HierarchicalItem> buildHierarchy({
    required MachineCoordinatesState coordinatesState,
    required SystemLifecycleState lifecycleState,
    required MachinePerformanceState performanceState,
    required MachineSafetyState safetyState,
    required MachineSystemInfoState systemInfoState,
  }) {
    final List<HierarchicalItem> flatList = [];

    _addRealtimeStatusItems(
      flatList,
      coordinatesState,
      lifecycleState,
      performanceState,
      safetyState,
    );

    _addSystemInfoItems(flatList, systemInfoState);

    return flatList;
  }

  /// Flatten introspection nodes into a dynamic-depth tree of hierarchical
  /// items: a top-level "Pins & Signals" section, then one section per
  /// dotted-name segment, then the leaf (the final segment). Tree depth is
  /// derived from the name with no schema known a priori — `joint.0.pos-fb`
  /// nests `joint` › `0` › `pos-fb`, while `motion-controller.time` stays
  /// shallow (`motion-controller` › `time`). An identity-only row (null
  /// value) renders a dash. When there are no nodes, [placeholder] (if
  /// given) yields the header plus a single hint label so the section stays
  /// a visible affordance.
  ///
  /// Static and pure: the whole list rebuilds each poll (the model carries
  /// no per-row identity) and equality on [HierarchicalItem] dedupes no-op
  /// refreshes upstream.
  static List<HierarchicalItem> introspectionItems(
    List<IntrospectionNode> nodes, {
    String? placeholder,
  }) {
    // Level 0 makes "Pins & Signals" a peer of the curated "Realtime
    // Status"/"System Info" top sections, flush at the left margin, which
    // number their top level from 0. Path segments and the leaf nest below
    // from there.
    const root = HierarchicalItem.section(
      level: 0,
      title: pinsSignalsSectionTitle,
    );

    if (nodes.isEmpty) {
      if (placeholder == null) return const [];
      return [root, HierarchicalItem(level: 1, title: placeholder)];
    }

    // Sort by dotted name so every subtree is contiguous: the flatten below
    // opens a section the first time a path segment appears and never
    // reopens it, so out-of-order siblings would otherwise duplicate
    // headers.
    final sorted = [...nodes]..sort((a, b) => a.name.compareTo(b.name));

    final items = <HierarchicalItem>[root];
    var prevPath = const <String>[];
    for (final node in sorted) {
      final segments = node.name.split('.');
      final path = segments.sublist(0, segments.length - 1);
      final leaf = segments.last;

      // Open a section for each path segment that diverges from the
      // previous node's path; the shared prefix stays open.
      var common = 0;
      while (common < path.length &&
          common < prevPath.length &&
          path[common] == prevPath[common]) {
        common++;
      }
      for (var i = common; i < path.length; i++) {
        items.add(HierarchicalItem.section(level: 1 + i, title: path[i]));
      }
      items.add(
        HierarchicalItem.leaf(
          level: 1 + path.length,
          title: leaf,
          value: node.value ?? '—',
          annotation: node.typeDirection,
          kind: node.kind,
        ),
      );
      prevPath = path;
    }
    return items;
  }

  /// Add Realtime Status items to flat list
  static void _addRealtimeStatusItems(
    List<HierarchicalItem> flatList,
    MachineCoordinatesState coordinatesState,
    SystemLifecycleState lifecycleState,
    MachinePerformanceState performanceState,
    MachineSafetyState safetyState,
  ) {
    // Level 0: Realtime Status (top section header, flush left)
    flatList.add(
      const HierarchicalItem.section(level: 0, title: 'Realtime Status'),
    );

    // Level 1: Core Machine Status (section header)
    flatList.add(
      const HierarchicalItem.section(level: 1, title: 'Core Machine Status'),
    );
    flatList.addAll(_buildCoreStatusItems(lifecycleState));

    // Level 1: Position Information (section header)
    flatList.add(
      const HierarchicalItem.section(level: 1, title: 'Position Information'),
    );
    flatList.addAll(_buildPositionItems(coordinatesState));

    // Level 1: Performance & Execution (section header)
    flatList.add(
      const HierarchicalItem.section(
        level: 1,
        title: 'Performance & Execution',
      ),
    );
    flatList.addAll(_buildPerformanceItems(performanceState));

    // Level 1: Safety Systems (section header)
    flatList.add(
      const HierarchicalItem.section(level: 1, title: 'Safety Systems'),
    );
    flatList.addAll(_buildSafetyItems(safetyState));
  }

  /// Add System Info items to flat list
  static void _addSystemInfoItems(
    List<HierarchicalItem> flatList,
    MachineSystemInfoState systemInfoState,
  ) {
    // Level 0: System Info (top section header, flush left)
    flatList.add(
      const HierarchicalItem.section(level: 0, title: 'System Info'),
    );

    switch (systemInfoState) {
      case final MachineSystemInfoUpdated sysInfo:
        // Use the systemInfo map directly
        final info = sysInfo.systemInfo;

        if (info.isNotEmpty) {
          // Add system info fields as hierarchical items
          for (final entry in info.entries) {
            if (entry.value.isNotEmpty) {
              flatList.add(
                HierarchicalItem.leaf(
                  level: 1,
                  title: entry.key,
                  value: entry.value,
                ),
              );
            }
          }
        }

        // Add firmware info if available
        if (sysInfo.firmwareVersion case final fwVersion?
            when fwVersion.isNotEmpty) {
          flatList.add(
            HierarchicalItem.leaf(
              level: 1,
              title: 'Firmware Version',
              value: fwVersion,
            ),
          );
        }

        if (sysInfo.hardwareVersion case final hwVersion?
            when hwVersion.isNotEmpty) {
          flatList.add(
            HierarchicalItem.leaf(
              level: 1,
              title: 'Hardware Version',
              value: hwVersion,
            ),
          );
        }

        // If no data was added, show empty status
        if (info.isEmpty &&
            sysInfo.firmwareVersion?.isEmpty != false &&
            sysInfo.hardwareVersion?.isEmpty != false) {
          flatList.add(
            const HierarchicalItem.leaf(
              level: 1,
              title: 'Status',
              value: 'System info received but empty',
            ),
          );
        }
      case MachineSystemInfoInitial():
        flatList.add(
          const HierarchicalItem.leaf(
            level: 1,
            title: 'Status',
            value: 'Connect to machine for system information',
          ),
        );
    }
  }

  /// Build core machine status items from [SystemLifecycleState].
  static List<HierarchicalItem> _buildCoreStatusItems(
    SystemLifecycleState lifecycleState,
  ) {
    final SafetyState? safety = lifecycleState.lastKnownSafetyState;
    final activity = lifecycleState.lastKnownActivityState;
    if (safety == null && activity == null) {
      return [
        const HierarchicalItem.leaf(
          level: 2,
          title: 'Status',
          value: 'Connect to machine for state information',
        ),
      ];
    }

    final mpgMode = lifecycleState.mpgMode;

    final statusLabel = '${safety.runtimeType} / ${activity.runtimeType}';

    // Name WHY a job is stalled (§road:execution-wait-reason): a controller
    // WAIT (ActivityWaiting, resume does nothing) versus a deliberate PAUSE
    // (ActivityHolding, resume continues). Absent for every other activity —
    // grblHAL never produces a wait, so this is not-applicable there.
    final waitReason = switch (activity) {
      ActivityWaiting(:final waitReason?) => waitReason.label,
      ActivityWaiting() => 'Waiting',
      ActivityHolding() => 'Paused',
      _ => null,
    };

    return [
      HierarchicalItem.leaf(level: 2, title: 'Status', value: statusLabel),
      if (waitReason != null)
        HierarchicalItem.leaf(
          level: 2,
          title: 'Wait Reason',
          value: waitReason,
        ),
      if (mpgMode != null)
        HierarchicalItem.leaf(
          level: 2,
          title: 'MPG Mode',
          value: mpgMode ? 'Active' : 'Inactive',
        ),
    ];
  }

  /// Build position information items
  static List<HierarchicalItem> _buildPositionItems(
    MachineCoordinatesState coordinatesState,
  ) {
    switch (coordinatesState) {
      case final MachineCoordinatesUpdated coords:
        final List<HierarchicalItem> items = [];

        if (coords.workPosition case final work?) {
          items.addAll([
            HierarchicalItem.leaf(
              level: 2,
              title: 'Work X',
              value: work.x.toStringAsFixed(3),
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'Work Y',
              value: work.y.toStringAsFixed(3),
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'Work Z',
              value: work.z.toStringAsFixed(3),
            ),
          ]);
        }

        if (coords.machinePosition case final machine?) {
          items.addAll([
            HierarchicalItem.leaf(
              level: 2,
              title: 'Machine X',
              value: machine.x.toStringAsFixed(3),
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'Machine Y',
              value: machine.y.toStringAsFixed(3),
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'Machine Z',
              value: machine.z.toStringAsFixed(3),
            ),
          ]);
        }

        return items.isNotEmpty
            ? items
            : [
                const HierarchicalItem.leaf(
                  level: 2,
                  title: 'Status',
                  value: 'Position data loading...',
                ),
              ];
      case MachineCoordinatesInitial():
        return [
          const HierarchicalItem.leaf(
            level: 2,
            title: 'Status',
            value: 'Connect to machine for position information',
          ),
        ];
    }
  }

  /// Build performance items
  static List<HierarchicalItem> _buildPerformanceItems(
    MachinePerformanceState performanceState,
  ) {
    switch (performanceState) {
      case final MachinePerformanceUpdated perf:
        final List<HierarchicalItem> items = [];

        if (perf.feedSpindleStatus case final feedSpindle?) {
          items.addAll([
            HierarchicalItem.leaf(
              level: 2,
              title: 'Feed Rate',
              value: '${feedSpindle.feedRate.toStringAsFixed(1)} mm/min',
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'Spindle RPM (Programmed)',
              value:
                  '${feedSpindle.programmedSpindleRpm.toStringAsFixed(0)} RPM',
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'Spindle RPM (Actual)',
              value:
                  '${(feedSpindle.actualSpindleRpm ?? 0.0).toStringAsFixed(0)} RPM',
            ),
          ]);
        }

        if (perf.bufferStatus case final bufferStatus?) {
          items.addAll([
            HierarchicalItem.leaf(
              level: 2,
              title: 'Planner Blocks Available',
              value: '${bufferStatus.plannerBlocksAvailable}',
            ),
            HierarchicalItem.leaf(
              level: 2,
              title: 'RX Bytes Available',
              value: '${bufferStatus.rxBytesAvailable}',
            ),
          ]);
        }

        // Two distinct pointers (§spec:linuxcnc-program-execution): the
        // executing/cut line (both backends) and the interpreter read frontier
        // (LinuxCNC only — ahead of the cut). grblHAL has no frontier, so the
        // interpreter row is omitted when null.
        if (perf.lineNumber != null) {
          items.add(
            HierarchicalItem.leaf(
              level: 2,
              title: 'Executing line',
              value: perf.lineNumber.toString(),
            ),
          );
        }

        if (perf.interpreterLine != null) {
          items.add(
            HierarchicalItem.leaf(
              level: 2,
              title: 'Interpreter line',
              value: perf.interpreterLine.toString(),
            ),
          );
        }

        return items.isNotEmpty
            ? items
            : [
                const HierarchicalItem.leaf(
                  level: 2,
                  title: 'Status',
                  value: 'Performance data loading...',
                ),
              ];
      case MachinePerformanceInitial():
        return [
          const HierarchicalItem.leaf(
            level: 2,
            title: 'Status',
            value: 'Connect to machine for performance information',
          ),
        ];
    }
  }

  /// Build safety items
  static List<HierarchicalItem> _buildSafetyItems(
    MachineSafetyState safetyState,
  ) {
    switch (safetyState) {
      case final MachineSafetyUpdated safety:
        // Tri-state: null means the backend does not report the category, so
        // it renders "Unknown" rather than a false OK
        // (§spec:safety-systems-projection).
        return [
          HierarchicalItem.leaf(
            level: 2,
            title: 'Limit Switches',
            value: _safetyLabel(
              safety.limitTriggered,
              on: 'TRIGGERED',
              off: 'OK',
            ),
          ),
          HierarchicalItem.leaf(
            level: 2,
            title: 'Probe State',
            value: _safetyLabel(
              safety.probeTriggered,
              on: 'TRIGGERED',
              off: 'OK',
            ),
          ),
          HierarchicalItem.leaf(
            level: 2,
            title: 'Door State',
            value: _safetyLabel(safety.doorOpen, on: 'OPEN', off: 'CLOSED'),
          ),
          HierarchicalItem.leaf(
            level: 2,
            title: 'Spindle Running',
            value: _safetyLabel(
              safety.spindleRunning,
              on: 'RUNNING',
              off: 'STOPPED',
            ),
          ),
          HierarchicalItem.leaf(
            level: 2,
            title: 'Coolant',
            value: _safetyLabel(safety.coolantActive, on: 'ACTIVE', off: 'OFF'),
          ),
        ];
      case MachineSafetyInitial():
        return [
          const HierarchicalItem.leaf(
            level: 2,
            title: 'Status',
            value: 'Connect to machine for safety information',
          ),
        ];
    }
  }

  /// Tri-state safety label: `on`/`off` for true/false, "Unknown" when the
  /// backend does not report the category (§spec:safety-systems-projection).
  static String _safetyLabel(
    bool? triggered, {
    required String on,
    required String off,
  }) => switch (triggered) {
    true => on,
    false => off,
    null => 'Unknown',
  };
}
