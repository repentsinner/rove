/// The key that ties the bridge's answer to a home command to the attempt
/// that sent it (§spec:homing, §spec:memoized-derivations).
///
/// The translator puts it on the attempt's `home` frame, and the bridge
/// echoes it on the answer it sends when the command completes. The prefix
/// keeps it apart from the keys other requests carry, such as a
/// validation's.
abstract final class LinuxCncHomeRequest {
  static const String _prefix = 'home-';

  /// The key of the home command [attempt] sends.
  static String idFor(int attempt) => '$_prefix$attempt';

  /// The attempt whose home [requestId] keys, or null when it keys no
  /// home.
  static int? attemptOf(String requestId) => requestId.startsWith(_prefix)
      ? int.tryParse(requestId.substring(_prefix.length))
      : null;
}
