import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/src/services/execution_time_profile_builder.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

List<GCodeParserCommand> _moves(String content) =>
    GCodeParser().parseString(content).motionCommands;

void main() {
  // Two 100mm linear moves at 1000 mm/min = 0.1 min each = 12s total.
  const program = 'G1 X100 F1000\nG1 X0 F1000\nM2\n';

  MachineDefinition definitionWithRates(Map<Axis, double> rates) =>
      MachineDefinition(axisMaxRates: rates);

  group('buildExecutionTimeProfile', () {
    test('builds a profile from programmed feeds when rapid rate is known', () {
      final profile = buildExecutionTimeProfile(
        commands: _moves(program),
        definition: definitionWithRates({
          Axis.x: 5000,
          Axis.y: 5000,
          Axis.z: 3000,
        }),
      );

      expect(profile, isNotNull);
      expect(profile!.totalTime, const Duration(seconds: 12));
    });

    test('uses the slowest linear axis as the rapid rate', () {
      // A leading rapid (G0) is paced by the bottleneck axis (Z = 600 mm/min).
      // 60mm rapid at 600 mm/min = 6s, plus the two 12s feed moves = 18s.
      final profile = buildExecutionTimeProfile(
        commands: _moves('G0 X60\nG1 X160 F1000\nG1 X60 F1000\nM2\n'),
        definition: definitionWithRates({
          Axis.x: 5000,
          Axis.y: 5000,
          Axis.z: 600,
        }),
      );

      expect(profile!.totalTime, const Duration(seconds: 18));
    });

    test('returns null when the definition is absent', () {
      expect(
        buildExecutionTimeProfile(commands: _moves(program), definition: null),
        isNull,
      );
    });

    test('returns null when no linear axis has a positive rate', () {
      expect(
        buildExecutionTimeProfile(
          commands: _moves(program),
          definition: definitionWithRates({Axis.x: 0, Axis.a: 3600}),
        ),
        isNull,
      );
    });

    test('returns null for a program with no motion', () {
      expect(
        buildExecutionTimeProfile(
          commands: _moves('M3 S1000\nM5\n'),
          definition: definitionWithRates({Axis.x: 5000}),
        ),
        isNull,
      );
    });
  });
}
