/// LinuxCNC's implementations of the backend seam (§spec:backend-seam).
///
/// The composition root constructs the driver, which builds LinuxCNC's
/// session for a link. The session hands LinuxCNC's implementations to
/// shared code as the seam's interfaces. Everything else in the package
/// is internal to the backend.
library;

export 'src/http_program_directory_source.dart'
    show HttpGet, HttpGetResponse, ioHttpGet;
export 'src/http_program_upload_client.dart'
    show HttpPut, HttpPutResponse, ioHttpPut;
export 'src/linuxcnc_driver.dart';
