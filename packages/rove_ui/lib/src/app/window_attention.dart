/// Draws the operator's attention to the app while its window is not in
/// front (§spec:event-journal, delivery outside the window).
///
/// The app shell provides the desktop adapter; [NoWindowAttention] stands
/// in where there is no window to bring forward, as in tests.
abstract interface class WindowAttention {
  /// Whether the app's window is in front, so the operator sees what the
  /// app shows.
  Future<bool> isInFront();

  /// Plays the system alert.
  Future<void> attract();
}

/// A window that is always in front, so nothing needs attracting.
class NoWindowAttention implements WindowAttention {
  const NoWindowAttention();

  @override
  Future<bool> isInFront() async => true;

  @override
  Future<void> attract() async {}
}
