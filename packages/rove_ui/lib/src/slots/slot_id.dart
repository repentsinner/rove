/// Identifiers for Rove's content-replacement extension slots.
///
/// The open edition registers no builder for them, so it renders its
/// default content. A pro edition can extend this through a
/// [SlotRegistry]. (§spec:extension-model)
///
/// Sidebar/bottom-panel/status-bar *additions* are carried as structured
/// [SidebarSlot] registrations, not [SlotId] values — see
/// [SlotRegistry.sidebarSlots].
enum SlotId {
  /// Replaces the default jog controls in the session-initialization
  /// sidebar. Empty in the open edition.
  jogControls,

  /// Extra route settings inserted after the clearance-height fields in
  /// Machine Profile settings. Empty in the open edition.
  proRouteSettings,
}
