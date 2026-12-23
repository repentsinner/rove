/// Uploads a program file to the controller's data-plane (§spec:linuxcnc-program-execution).
///
/// Backend-neutral by intent: grblHAL owns and paces its program by
/// streaming, so it never uploads; LinuxCNC's interpreter reads from the
/// controller's own filesystem, which Rove cannot reach across the bridge,
/// so a Rove-initiated job uploads the bytes first, then opens that path.
///
/// The implementation lives in infrastructure (the bridge's HTTP `PUT`
/// data-plane, off the WebSocket control channel); this interface keeps
/// the executor that consumes it free of transport detail.
abstract class ProgramUploadClient {
  /// Upload [bytes] under [name], returning the controller-side result.
  ///
  /// Throws [ProgramUploadException] when the controller rejects the
  /// upload, the transport fails, or the returned checksum does not match
  /// the bytes sent (the upload-to-render sync proof, §spec:linuxcnc-program-execution).
  Future<UploadedProgram> upload(String name, List<int> bytes);
}

/// A program stored on the controller (§spec:linuxcnc-program-execution).
class UploadedProgram {
  /// Controller-absolute path of the stored file — the value passed to a
  /// subsequent program-open command.
  final String controllerPath;

  /// Lowercase-hex SHA-256 of the stored bytes, verified against the
  /// local copy.
  final String sha256;

  /// Stored byte count.
  final int size;

  const UploadedProgram({
    required this.controllerPath,
    required this.sha256,
    required this.size,
  });
}

/// A program upload failed (§spec:linuxcnc-program-execution).
class ProgramUploadException implements Exception {
  final String message;

  const ProgramUploadException(this.message);

  @override
  String toString() => 'ProgramUploadException: $message';
}
