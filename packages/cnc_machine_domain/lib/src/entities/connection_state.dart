import 'machine_status.dart';

/// Domain entity representing the connection state to a CNC controller.
///
/// Sealed hierarchy — each subclass represents exactly one phase of the
/// connection handshake. Invalid state combinations are structurally
/// impossible.
///
/// Prefixed `Cnc` to avoid collision with Flutter's `ConnectionState` enum.
sealed class CncConnectionState {
  const CncConnectionState();

  /// The address this state is for: the one being connected to, the one
  /// connected, or the one a failed attempt named. Null with no link.
  String? get url => null;

  /// Whether the socket is open: from the start of the handshake until
  /// the link closes. Controller messages arrive only in these states.
  bool get linkOpen => switch (this) {
    CncProbing() || CncVerifyingAccess() || CncConnected() => true,
    CncDisconnected() || CncTcpConnecting() || CncConnectionError() => false,
  };
}

/// No active connection. Initial state and post-disconnect state.
class CncDisconnected extends CncConnectionState {
  const CncDisconnected({this.reason});

  /// Why the previous connection ended, if applicable.
  final String? reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CncDisconnected && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;

  @override
  String toString() => 'CncDisconnected(reason: $reason)';
}

/// TCP/WebSocket transport layer is connecting.
class CncTcpConnecting extends CncConnectionState {
  const CncTcpConnecting({required this.url});

  @override
  final String url;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is CncTcpConnecting && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'CncTcpConnecting(url: $url)';
}

/// Transport connected; probing controller presence with a complete report request.
class CncProbing extends CncConnectionState {
  const CncProbing({required this.url});

  @override
  final String url;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is CncProbing && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'CncProbing(url: $url)';
}

/// grblHAL detected; verifying exclusive command access via build info request.
class CncVerifyingAccess extends CncConnectionState {
  const CncVerifyingAccess({required this.url});

  @override
  final String url;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is CncVerifyingAccess && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'CncVerifyingAccess(url: $url)';
}

/// Controller backend detected during connection routing (§spec:backend-detection).
///
/// Informational display data and a translation selector for the
/// active connection — never a user-facing connection selector.
/// Feature availability is gated by capability sets (§spec:machine-state-abstraction), not by
/// this value.
enum ControllerBackend {
  grblHal('grblHAL', ProgramPacing.sender),
  linuxCnc('LinuxCNC', ProgramPacing.controller);

  const ControllerBackend(this.displayName, this.programPacing);

  /// Human-readable backend name.
  final String displayName;

  /// Who paces a running program on this backend.
  final ProgramPacing programPacing;
}

/// Who holds a running program and decides when its next line executes.
enum ProgramPacing {
  /// The app holds the program and feeds it to the controller line by
  /// line, throttled to the controller's buffer. The controller has no
  /// file and no program counter of its own.
  sender,

  /// The controller holds the program and runs it. The app opens and
  /// starts it, then observes the controller's own run state.
  controller,
}

/// Fully connected with verified command access.
class CncConnected extends CncConnectionState {
  const CncConnected({
    required this.url,
    required this.machineStatus,
    required this.backend,
    this.deviceInfo,
  });

  @override
  final String url;
  final MachineStatus machineStatus;

  /// Backend detected from the first identifying message
  /// (§spec:backend-detection). A connected state always names it: no
  /// backend is assumed.
  final ControllerBackend backend;

  final String? deviceInfo;

  /// Create a copy with updated fields.
  CncConnected copyWith({
    String? url,
    MachineStatus? machineStatus,
    ControllerBackend? backend,
    String? deviceInfo,
  }) => CncConnected(
    url: url ?? this.url,
    machineStatus: machineStatus ?? this.machineStatus,
    backend: backend ?? this.backend,
    deviceInfo: deviceInfo ?? this.deviceInfo,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CncConnected &&
          other.url == url &&
          other.machineStatus == machineStatus &&
          other.backend == backend &&
          other.deviceInfo == deviceInfo;

  @override
  int get hashCode => Object.hash(url, machineStatus, backend, deviceInfo);

  @override
  String toString() =>
      'CncConnected(url: $url, '
      'machineStatus: $machineStatus, backend: $backend, '
      'deviceInfo: $deviceInfo)';
}

/// Connection failed or was rejected.
class CncConnectionError extends CncConnectionState {
  const CncConnectionError({required this.reason, this.url});

  final ConnectionErrorReason reason;
  @override
  final String? url;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CncConnectionError && other.reason == reason && other.url == url;

  @override
  int get hashCode => Object.hash(reason, url);

  @override
  String toString() => 'CncConnectionError(reason: $reason, url: $url)';
}

/// Why the connection failed.
enum ConnectionErrorReason {
  /// TCP/WebSocket transport could not connect.
  transportFailed,

  /// Transport connected but no controller identified itself within
  /// the timeout.
  noResponse,

  /// Controller detected but another sender has exclusive command
  /// access.
  anotherSender,

  /// Backend identified but no common protocol version — app and
  /// bridge deploy independently, so skew fails loudly at connect
  /// time (§spec:wire-protocol).
  protocolMismatch,

  /// More than one backend identified the same message of the peer, so
  /// no backend could be given the link (§spec:backend-detection).
  ambiguousController,
}
