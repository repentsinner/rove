import 'package:flutter/widgets.dart';

/// Counts every component build per widget type while [run] executes.
///
/// `debugOnRebuildDirtyWidget` fires from `Element.rebuild`, which covers
/// both an element marked dirty and one its parent updated with a new
/// widget. Elements inflated during the window count too: a remount is
/// build work the same as a rebuild.
Future<Map<Type, int>> countBuilds(Future<void> Function() run) async {
  final counts = <Type, int>{};
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, _) {
    final type = element.widget.runtimeType;
    counts[type] = (counts[type] ?? 0) + 1;
  };
  try {
    await run();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
  return counts;
}
