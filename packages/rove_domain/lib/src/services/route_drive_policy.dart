/// Why a drive along a clearance route is refused.
enum RouteDriveRefusal {
  /// Another drive is being prepared or sent.
  driving,

  /// The jog rule refuses motion the operator starts (§spec:jogging): the
  /// machine cannot jog, or a run holds it.
  jogUnavailable,

  /// The controller has not reported the machine homed.
  notHomed,
}

/// The rule for driving a clearance route, as a pure decision
/// (§spec:route-management, §spec:derived-state).
///
/// The destination controls are enabled exactly when it returns null, and
/// a drive it refuses sends nothing.
abstract final class RouteDrivePolicy {
  /// Whether a drive is refused, and why. Null when it may go.
  ///
  /// [driving] is whether a drive is being prepared or sent, since one
  /// goes at a time. [jogAvailable] is the jog rule's verdict: a route is
  /// motion the operator starts by hand, so it waits for whatever a jog
  /// waits for. [homed] is what the controller reports, null until it has:
  /// a route is a run of `G53` rapids, and soft limits bound only homed
  /// axes.
  static RouteDriveRefusal? refuseDrive({
    required bool driving,
    required bool jogAvailable,
    required bool? homed,
  }) {
    if (driving) return RouteDriveRefusal.driving;
    if (!jogAvailable) return RouteDriveRefusal.jogUnavailable;
    if (homed != true) return RouteDriveRefusal.notHomed;
    return null;
  }
}
