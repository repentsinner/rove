/// The backend-facing contracts of the backend seam (§spec:backend-seam).
///
/// A controller backend implements these and hands them out through the
/// [BackendSession] its [ControllerBackendDriver] builds for a link, and
/// the composition root wires them. The layers above the seam import
/// `cnc_machine_domain.dart`, which exports none of them: they send
/// domain commands and read domain state, and never see a wire form.
library;

export 'src/services/backend_command_translator.dart';
export 'src/services/backend_fingerprint.dart';
export 'src/services/backend_handshake.dart';
export 'src/services/backend_link_traits.dart';
export 'src/services/backend_session.dart';
export 'src/services/controller_backend_driver.dart';
export 'src/services/message_plane.dart';
export 'src/services/work_offset_gcode.dart';
