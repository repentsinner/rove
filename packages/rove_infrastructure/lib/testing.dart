/// Test support for suites that cross the infrastructure seam: transport
/// faults injected on the messages a controller sends
/// (§spec:seam-correctness-testing).
///
/// The package's own tests and the root integration tests share it, so a
/// fault means the same thing at the message plane and above it.
library;

export 'src/testing/faulty_inbound.dart';
export 'src/testing/link_following_session_holder.dart';
export 'src/testing/test_backends.dart';
