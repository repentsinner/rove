import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:rove_application/src/blocs/connection/connection_bloc.dart';
import 'package:rove_application/src/blocs/event_journal/event_journal.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/testing.dart';

/// A holder that follows [link], over the sessions the app's drivers
/// build, with the parts a test holds in place of each session's own.
///
/// [router] is the record of outbound lines grblHAL's plane reads, for a
/// test that shares it with a sender. [grblHalParser] replaces grblHAL's
/// parser, for a test that gives it alarm and error text of its own.
LinkSessionHolder backendSessions({
  required ConnectionStateProvider Function() link,
  GrblOriginRouter? router,
  BackendMessageParser? grblHalParser,
}) => TestBackends(link: link).sessionsWith(
  grblHal: BackendParts(
    messagePlane: router == null ? null : GrblMessagePlane(router),
    messageParser: grblHalParser,
  ),
);

/// The translator the app's session for [backend] translates with.
BackendCommandTranslator commandTranslatorOf(ControllerBackend backend) =>
    TestBackends(
      link: () => throw StateError('a translator reads no link'),
    ).drivers.of(backend).openSession().commandTranslator;

/// A connection bloc that opens its link as the app does: over the app's
/// own drivers and the holder of their sessions, on [transport].
///
/// The probe prompts and reads [transport], and the session of the
/// backend that identifies the peer completes the handshake on it.
ConnectionBloc connectionBlocOver(
  TransportService transport, {
  required EventJournal journal,
  required Duration handshakeTimeout,
}) {
  late final ConnectionBloc bloc;
  bloc = ConnectionBloc(
    transportService: transport,
    linkSessions: TestBackends(
      link: () => bloc,
      transport: transport,
    ).linkSessions,
    eventJournal: journal,
    handshakeTimeout: handshakeTimeout,
  );

  return bloc;
}

/// The frame the transport carries [message] in: a bridge frame as it is,
/// and a grblHAL line with the terminator that ends it.
String asTransportFrame(String message) =>
    message.startsWith('{') ? message : '$message\r\n';
