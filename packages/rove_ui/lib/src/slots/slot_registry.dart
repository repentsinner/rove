import 'package:flutter/widgets.dart';

import 'sidebar_slot.dart';
import 'slot_id.dart';

/// Rove's open-core override mechanism: maps [SlotId]s to widget builders
/// and holds [SidebarSlot] registrations for the activity bar.
///
/// The open edition binds an empty registry at its composition root, and
/// a pro edition can extend this by binding its own. An empty registry leaves every slot
/// unregistered, so each lookup returns null and the open UI renders its
/// defaults. (§spec:extension-model)
class SlotRegistry {
  final Map<SlotId, Widget Function(BuildContext)> _builders;
  final List<SidebarSlot> sidebarSlots;

  const SlotRegistry({
    Map<SlotId, Widget Function(BuildContext)> builders = const {},
    this.sidebarSlots = const [],
  }) : _builders = builders;

  /// Registry with no slots registered; every lookup returns null.
  const SlotRegistry.empty() : _builders = const {}, sidebarSlots = const [];

  /// Returns the widget for [id], or null if no builder is registered.
  Widget? build(BuildContext context, SlotId id) {
    final builder = _builders[id];
    return builder?.call(context);
  }
}
