import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, FeedRate;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_configuration_adapter.dart';
import 'package:test/test.dart';

/// @spec §spec:machine-definition-status-split — the LinuxCNC configuration adapter produces a
/// backend-neutral [MachineDefinition]: per-axis max rate from the INI
/// velocity payload, travel from the status channel's position limits,
/// acceleration null (absent on every LinuxCNC wire — honest, not
/// faked). Entries carry curated catalog labels and are read-only
/// (definition is static startup configuration).
void main() {
  /// @spec §spec:work-envelope-protection — on LinuxCNC the machine
  /// envelope is a projection of each axis's soft limits as the status
  /// channel reports them, scaled from machine units to millimetres.
  group('LinuxCncConfigurationAdapter.toDomain', () {
    lcnc.LinuxCncStat statWith(
      List<(double, double)> limits, {
      double linearUnits = 1.0,
    }) => lcnc.LinuxCncStat(
      linearUnits: linearUnits,
      axis: [
        for (final (min, max) in limits)
          lcnc.LinuxCncAxisStat(minPositionLimit: min, maxPositionLimit: max),
      ],
    );

    WorkEnvelope envelopeOf(lcnc.LinuxCncStat stat) =>
        WorkEnvelope.fromConfiguration(
          LinuxCncConfigurationAdapter.toDomain(stat)!,
        )!;

    test('an axis running 0..300 gives the envelope 0..300', () {
      final envelope = envelopeOf(
        statWith(const [(0.0, 300.0), (0.0, 200.0), (-100.0, 0.0)]),
      );

      expect(envelope.bounds.minBounds.x, 0.0);
      expect(envelope.bounds.maxBounds.x, 300.0);
    });

    test('an axis running -150..150 gives the envelope -150..150', () {
      final envelope = envelopeOf(
        statWith(const [(0.0, 300.0), (-150.0, 150.0), (-100.0, 0.0)]),
      );

      expect(envelope.bounds.minBounds.y, -150.0);
      expect(envelope.bounds.maxBounds.y, 150.0);
      expect(envelope.bounds.minBounds.z, -100.0);
      expect(envelope.bounds.maxBounds.z, 0.0);
    });

    test('scales an inch machine\'s limits to millimetres', () {
      final envelope = envelopeOf(
        statWith(const [
          (0.0, 10.0),
          (-5.0, 5.0),
          (-4.0, 0.0),
        ], linearUnits: 1 / 25.4),
      );

      expect(envelope.bounds.maxBounds.x, closeTo(254.0, 1e-9));
      expect(envelope.bounds.minBounds.y, closeTo(-127.0, 1e-9));
      expect(
        LinuxCncConfigurationAdapter.toDomain(
          statWith(const [
            (0.0, 10.0),
            (-5.0, 5.0),
            (-4.0, 0.0),
          ], linearUnits: 1 / 25.4),
        )!.xMaxTravel,
        closeTo(254.0, 1e-9),
      );
    });

    test('reports no configuration until the units are known', () {
      expect(
        LinuxCncConfigurationAdapter.toDomain(
          statWith(const [
            (0.0, 300.0),
            (0.0, 200.0),
            (-100.0, 0.0),
          ], linearUnits: 0.0),
        ),
        isNull,
      );
    });
  });

  group('LinuxCncConfigurationAdapter.toDomainDefinition', () {
    // The definition and the configuration travel arrive in one update,
    // so both are millimetres.
    test('scales an inch machine\'s travel to millimetres', () {
      final stat = lcnc.LinuxCncStat(
        linearUnits: 1 / 25.4,
        axis: [
          lcnc.LinuxCncAxisStat(minPositionLimit: 0, maxPositionLimit: 10),
          lcnc.LinuxCncAxisStat(minPositionLimit: -5, maxPositionLimit: 5),
          lcnc.LinuxCncAxisStat(minPositionLimit: -4, maxPositionLimit: 0),
        ],
      );
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(stat);

      expect(definition.axisMaxTravel(Axis.x), closeTo(254.0, 1e-9));
      expect(
        definition.entries
            .firstWhere((e) => e.path == 'AXIS_X.MAX_LIMIT')
            .value,
        '254.000',
      );
      expect(
        definition.axisMaxTravel(Axis.x),
        closeTo(LinuxCncConfigurationAdapter.toDomain(stat)!.xMaxTravel!, 1e-3),
      );
    });

    test('per-axis max rate from the velocity payload (mm/s × 60)', () {
      final stat = LinuxCncScenarios.withErrors().stat;
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(
        stat,
        LinuxCncScenarios.definition(),
      );

      // 100 mm/s × 60 = 6000 mm/min per axis.
      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(6000.0));
      expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(6000.0));
      expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(6000.0));
    });

    test('per-axis travel from the status position limits', () {
      final stat = LinuxCncScenarios.idle().stat;
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(stat);

      // span = max − min; idle() limits are min −1235/−1235/−150, max 0.
      expect(definition.axisMaxTravel(Axis.x), 1235.0);
      expect(definition.axisMaxTravel(Axis.y), 1235.0);
      expect(definition.axisMaxTravel(Axis.z), 150.0);
    });

    test('acceleration is null on every axis (absent on the wire)', () {
      final stat = LinuxCncScenarios.withErrors().stat;
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(
        stat,
        LinuxCncScenarios.definition(),
      );

      expect(definition.axisAcceleration(Axis.x), isNull);
      expect(definition.axisAcceleration(Axis.y), isNull);
      expect(definition.axisAcceleration(Axis.z), isNull);
    });

    test('falls back to trajectory max velocity for an absent axis', () {
      final stat = LinuxCncScenarios.idle().stat;
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(
        stat,
        lcnc.LinuxCncMachineDefinition(
          axisMaxVelocity: const [50.0],
          trajMaxVelocity: 80.0,
        ),
      );

      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(3000.0));
      expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(4800.0));
      expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(4800.0));
    });

    test('omits max rate when no definition is present', () {
      final stat = LinuxCncScenarios.idle().stat;
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(stat);

      expect(definition.axisMaxRate(Axis.x), isNull);
      // Travel is still populated from the status channel.
      expect(definition.axisMaxTravel(Axis.x), 1235.0);
    });

    test('entries are read-only with curated catalog labels', () {
      final stat = LinuxCncScenarios.withErrors().stat;
      final definition = LinuxCncConfigurationAdapter.toDomainDefinition(
        stat,
        LinuxCncScenarios.definition(),
      );

      expect(definition.entries, isNotEmpty);
      // LinuxCNC definition is static — no entry is editable.
      expect(definition.entries.every((e) => !e.editable), isTrue);
      // Catalog supplies human-readable labels (not raw paths).
      final rateEntry = definition.entries.firstWhere(
        (e) => e.label.contains('X') && e.unit == 'mm/min',
      );
      expect(rateEntry.label, isNot(equals(rateEntry.path)));
      expect(rateEntry.value, '6000.000');
    });
  });
}
