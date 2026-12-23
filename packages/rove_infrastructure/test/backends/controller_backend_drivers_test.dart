import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

StubControllerBackendDriver _driver(ControllerBackend backend) =>
    StubControllerBackendDriver(backend);

void main() {
  /// @spec §spec:backend-seam — the composition root holds one driver
  /// per backend, in one registry that refuses any other count.
  group('ControllerBackendDrivers', () {
    test('holds the drivers in the order they were registered', () {
      final linuxCnc = _driver(ControllerBackend.linuxCnc);
      final grblHal = _driver(ControllerBackend.grblHal);

      final drivers = ControllerBackendDrivers([linuxCnc, grblHal]);

      expect(drivers.all, [linuxCnc, grblHal]);
    });

    test('returns the driver of each backend', () {
      final drivers = ControllerBackendDrivers([
        for (final backend in ControllerBackend.values) _driver(backend),
      ]);

      for (final backend in ControllerBackend.values) {
        expect(drivers.of(backend).backend, backend);
      }
    });

    test('refuses a registration that leaves a backend without a driver', () {
      for (final missing in ControllerBackend.values) {
        expect(
          () => ControllerBackendDrivers([
            for (final backend in ControllerBackend.values)
              if (backend != missing) _driver(backend),
          ]),
          throwsArgumentError,
          reason: 'no driver for ${missing.name}',
        );
      }
    });

    test('refuses a registration that gives a backend two drivers', () {
      expect(
        () => ControllerBackendDrivers([
          for (final backend in ControllerBackend.values) _driver(backend),
          _driver(ControllerBackend.values.first),
        ]),
        throwsArgumentError,
      );
    });
  });

  /// @spec §spec:backend-seam, §spec:backend-detection — the drivers the
  /// app registers.
  group('the registered drivers', () {
    final drivers = TestBackends(link: FakeConnectionStateProvider.new).drivers;

    test('hold exactly one driver for every ControllerBackend', () {
      expect(
        drivers.all.map((driver) => driver.backend),
        unorderedEquals(ControllerBackend.values),
      );
    });
  });
}
