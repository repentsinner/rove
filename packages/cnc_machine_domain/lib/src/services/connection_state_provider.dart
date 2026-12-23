import '../entities/connection_state.dart';

/// Exposes the connection state, which the link owns, to services that
/// read it without depending on the application layer
/// (§spec:derived-state).
///
/// [ConnectionBloc] implements this interface in the application layer.
/// Infrastructure services (e.g. [CommunicationRepositoryImpl]) depend on
/// this abstraction rather than the concrete BLoC, breaking the circular
/// dependency that previously required manual wiring in the composition root.
abstract class ConnectionStateProvider {
  /// Stream of connection state changes.
  Stream<CncConnectionState> get connectionStateStream;

  /// The connection state at the time of the call.
  CncConnectionState get connectionState;

  /// Counts the links opened. It increases each time a socket opens, so
  /// two links never share a value.
  int get linkGeneration;
}

/// The key a holder of controller facts compares.
extension OpenLinkGeneration on ConnectionStateProvider {
  /// The generation of the open link, or null while the link is closed.
  ///
  /// A fact received under one value belongs to that link. A holder that
  /// reads another value here, or null, holds nothing for the link it
  /// reads (§spec:memoized-derivations, keys).
  int? get openLinkGeneration =>
      connectionState.linkOpen ? linkGeneration : null;
}
