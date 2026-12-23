/// Sealed hierarchy of communication failures.
///
/// Replaces the untyped `Stream<dynamic>` error stream in
/// `CommunicationCoordinationService` with exhaustive-switch-compatible
/// failure types. Each subtype carries context specific to its failure
/// mode, enabling targeted recovery logic in BLoC error handlers.
sealed class CommunicationFailure {
  /// Human-readable description of the failure.
  String get message;

  /// Underlying cause, if available.
  Object? get cause;

  const CommunicationFailure();
}

/// TCP/WebSocket transport-level failure: connection lost, send failed,
/// socket error, DNS resolution failure.
final class TransportFailure extends CommunicationFailure {
  @override
  final String message;

  @override
  final Object? cause;

  const TransportFailure(this.message, [this.cause]);

  @override
  String toString() =>
      'TransportFailure: $message'
      '${cause != null ? ' (caused by: $cause)' : ''}';
}

/// Protocol-level failure: malformed message, unexpected response format,
/// message stream error from the protocol parser.
final class ProtocolFailure extends CommunicationFailure {
  @override
  final String message;

  @override
  final Object? cause;

  const ProtocolFailure(this.message, [this.cause]);

  @override
  String toString() =>
      'ProtocolFailure: $message'
      '${cause != null ? ' (caused by: $cause)' : ''}';
}

/// The controller rejected a command: grblHAL `error:N` response,
/// command sent in wrong state, or command not supported.
final class CommandRejection extends CommunicationFailure {
  @override
  final String message;

  /// grblHAL error code, if applicable (e.g. from `error:N`).
  final int? errorCode;

  @override
  Object? get cause => null;

  const CommandRejection(this.message, {this.errorCode});

  @override
  String toString() =>
      'CommandRejection: $message'
      '${errorCode != null ? ' (error:$errorCode)' : ''}';
}
