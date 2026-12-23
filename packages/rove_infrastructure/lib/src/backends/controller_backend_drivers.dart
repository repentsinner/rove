import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

/// The drivers of every backend the app can connect to
/// (§spec:backend-seam).
///
/// The composition root builds this once, with one driver per
/// [ControllerBackend]. The holder of the open link's sessions asks it
/// for the driver that builds a backend's session, so shared code names
/// no backend.
class ControllerBackendDrivers {
  /// The drivers in the order the probe prompts them and asks their
  /// fingerprints (§spec:backend-detection).
  final List<ControllerBackendDriver> all;

  /// Throws [ArgumentError] unless [drivers] holds exactly one driver for
  /// each [ControllerBackend], so a backend without a driver stops the app
  /// at start-up and not at its first connection.
  ControllerBackendDrivers(Iterable<ControllerBackendDriver> drivers)
    : all = List.unmodifiable(drivers) {
    for (final backend in ControllerBackend.values) {
      final count = all.where((driver) => driver.backend == backend).length;
      if (count != 1) {
        throw ArgumentError.value(
          count,
          'drivers',
          'expected one driver for ${backend.name}',
        );
      }
    }
  }

  /// The driver of [backend].
  ControllerBackendDriver of(ControllerBackend backend) =>
      all.firstWhere((driver) => driver.backend == backend);
}
