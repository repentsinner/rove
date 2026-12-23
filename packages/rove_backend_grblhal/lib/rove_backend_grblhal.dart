/// grblHAL's implementations of the backend seam (§spec:backend-seam).
///
/// The composition root constructs the driver, which builds grblHAL's
/// session for a link. The session hands grblHAL's implementations to
/// shared code as the seam's interfaces. Everything else in the package
/// is internal to the backend.
library;

export 'src/grblhal_driver.dart';
