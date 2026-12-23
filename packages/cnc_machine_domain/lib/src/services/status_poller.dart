/// Starts and stops the periodic status requests that keep the app's
/// picture of the machine current.
///
/// A controller reports its state only when asked, so something has to
/// ask on a timer while a connection is live. The application starts
/// the timer when the link opens and stops it when the link closes
/// (§spec:system-lifecycle).
abstract interface class StatusPoller {
  /// Start polling. Returns false when no controller is connected.
  Future<bool> startStatusUpdates();

  /// Stop polling. Returns false when polling was not running.
  bool stopStatusUpdates();
}
