import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:scene-composition — SceneConfiguration tracks dirty state per category
  group('SceneConfiguration', () {
    test('empty constructor creates default empty state', () {
      const config = SceneConfiguration.empty();

      expect(config.hasGCode, false);
      expect(config.hasWorkEnvelope, false);
      expect(config.hasJobEnvelope, false);
      expect(config.hasMachinePosition, false);
      expect(config.isInitialized, false);
    });

    test('constructor with all parameters works correctly', () {
      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        minBounds: vm.Vector3(0, 0, 0),
        maxBounds: vm.Vector3(100, 100, 50),
        totalOperations: 100,
      );
      final workEnvelope = WorkEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(100, 100, 50),
        ),
      );
      final jobEnvelope = JobEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(10, 10, 0),
          maxBounds: vm.Vector3(90, 90, 25),
        ),
        jobName: 'test.gcode',
        totalOperations: 100,
      );
      final machinePosition = vm.Vector3(50, 50, 10);

      final config = SceneConfiguration(
        gcodePath: gcodePath,
        workEnvelope: workEnvelope,
        jobEnvelope: jobEnvelope,
        machinePosition: machinePosition,
        isInitialized: true,
      );

      expect(config.hasGCode, true);
      expect(config.hasWorkEnvelope, true);
      expect(config.hasJobEnvelope, true);
      expect(config.hasMachinePosition, true);
      expect(config.isInitialized, true);
      expect(config.gcodePath, gcodePath);
      expect(config.workEnvelope, workEnvelope);
      expect(config.jobEnvelope, jobEnvelope);
      expect(config.machinePosition, machinePosition);
    });

    test('withGCode creates new instance with updated G-code data', () {
      const originalConfig = SceneConfiguration.empty();
      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        minBounds: vm.Vector3(0, 0, 0),
        maxBounds: vm.Vector3(50, 50, 10),
        totalOperations: 50,
      );
      final jobEnvelope = JobEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
        ),
        jobName: 'test.gcode',
        totalOperations: 50,
      );

      const program = ToolpathProgram(
        text: 'G1 X10\n',
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );
      final newConfig = originalConfig.withGCode(
        gcodePath,
        jobEnvelope,
        newProgram: program,
      );

      expect(newConfig.gcodePath, gcodePath);
      expect(newConfig.toolpathProgram, program);
      expect(newConfig.jobEnvelope, jobEnvelope);
      expect(newConfig.hasGCode, true);
      expect(newConfig.hasJobEnvelope, true);
      // Other properties should remain unchanged
      expect(newConfig.workEnvelope, originalConfig.workEnvelope);
      expect(newConfig.machinePosition, originalConfig.machinePosition);
      expect(newConfig.isInitialized, originalConfig.isInitialized);
    });

    test(
      'withWorkEnvelope creates new instance with updated work envelope',
      () {
        const originalConfig = SceneConfiguration.empty();
        final workEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-50, -50, 0),
            maxBounds: vm.Vector3(50, 50, 25),
          ),
        );

        final newConfig = originalConfig.withWorkEnvelope(workEnvelope);

        expect(newConfig.workEnvelope, workEnvelope);
        expect(newConfig.hasWorkEnvelope, true);
        // Other properties should remain unchanged
        expect(newConfig.gcodePath, originalConfig.gcodePath);
        expect(newConfig.jobEnvelope, originalConfig.jobEnvelope);
        expect(newConfig.machinePosition, originalConfig.machinePosition);
        expect(newConfig.isInitialized, originalConfig.isInitialized);
      },
    );

    test(
      'withMachinePosition creates new instance with updated machine position',
      () {
        const originalConfig = SceneConfiguration.empty();
        final machinePosition = vm.Vector3(25, 30, 5);

        final newConfig = originalConfig.withMachinePosition(machinePosition);

        expect(newConfig.machinePosition, machinePosition);
        expect(newConfig.hasMachinePosition, true);
        // Other properties should remain unchanged
        expect(newConfig.gcodePath, originalConfig.gcodePath);
        expect(newConfig.workEnvelope, originalConfig.workEnvelope);
        expect(newConfig.jobEnvelope, originalConfig.jobEnvelope);
        expect(newConfig.isInitialized, originalConfig.isInitialized);
      },
    );

    test(
      'withInitialized creates new instance with updated initialization state',
      () {
        const originalConfig = SceneConfiguration.empty();

        final newConfig = originalConfig.withInitialized(true);

        expect(newConfig.isInitialized, true);
        // Other properties should remain unchanged
        expect(newConfig.gcodePath, originalConfig.gcodePath);
        expect(newConfig.workEnvelope, originalConfig.workEnvelope);
        expect(newConfig.jobEnvelope, originalConfig.jobEnvelope);
        expect(newConfig.machinePosition, originalConfig.machinePosition);
      },
    );

    test('equality comparison works correctly', () {
      const config1 = SceneConfiguration.empty();
      const config2 = SceneConfiguration.empty();
      final config3 = config1.withInitialized(true);

      expect(config1 == config2, true);
      expect(config1 == config3, false);
      expect(config1.hashCode == config2.hashCode, true);
      expect(config1.hashCode == config3.hashCode, false);
    });

    test(
      'withEffectiveEnvelope creates new instance with effective envelope',
      () {
        const originalConfig = SceneConfiguration.empty();
        final ee = EffectiveEnvelope.fromWcoAndMachineZ(
          wcoZ: -50.0,
          machineZMin: -200.0,
          machineZMax: 0.0,
        );

        final newConfig = originalConfig.withEffectiveEnvelope(ee);

        expect(newConfig.effectiveEnvelope, ee);
        expect(newConfig.hasEffectiveEnvelope, true);
        // Other properties should remain unchanged
        expect(newConfig.gcodePath, originalConfig.gcodePath);
        expect(newConfig.isInitialized, originalConfig.isInitialized);
      },
    );

    test('withEffectiveEnvelope(null) clears effective envelope', () {
      final ee = EffectiveEnvelope.fromWcoAndMachineZ(
        wcoZ: -50.0,
        machineZMin: -200.0,
        machineZMax: 0.0,
      );
      final config = SceneConfiguration(
        isInitialized: true,
        effectiveEnvelope: ee,
      );

      final cleared = config.withEffectiveEnvelope(null);

      expect(cleared.hasEffectiveEnvelope, false);
      expect(cleared.effectiveEnvelope, isNull);
    });

    test('toString provides useful debug information', () {
      const config = SceneConfiguration.empty();
      final toString = config.toString();

      expect(toString, contains('SceneConfiguration'));
      expect(toString, contains('hasGCode: false'));
      expect(toString, contains('hasWorkEnvelope: false'));
      expect(toString, contains('hasJobEnvelope: false'));
      expect(toString, contains('hasMachinePosition: false'));
      expect(toString, contains('isInitialized: false'));
    });

    /// @spec §spec:work-envelope-protection — per-segment violation tinting
    group('violatingMotionIndices', () {
      test('empty by default', () {
        const config = SceneConfiguration.empty();
        expect(config.violatingMotionIndices, isEmpty);
        expect(config.hasViolatingMotionIndices, isFalse);
      });

      test('withViolatingMotionIndices creates new config', () {
        const config = SceneConfiguration.empty();
        final updated = config.withViolatingMotionIndices({1, 5, 10});
        expect(updated.violatingMotionIndices, {1, 5, 10});
        expect(updated.hasViolatingMotionIndices, isTrue);
        // Original unchanged
        expect(config.violatingMotionIndices, isEmpty);
      });

      test('equality includes violatingMotionIndices', () {
        const a = SceneConfiguration(isInitialized: false);
        final b = a.withViolatingMotionIndices({3});
        expect(a, isNot(equals(b)));
      });

      test('withViolatingMotionIndices preserves other fields', () {
        const config = SceneConfiguration(
          isInitialized: true,
          showAxes: false,
          clearanceHeightOffset: 5.0,
          envelopeStatus: EnvelopeStatus.violation,
        );
        final updated = config.withViolatingMotionIndices({7});
        expect(updated.isInitialized, isTrue);
        expect(updated.showAxes, isFalse);
        expect(updated.clearanceHeightOffset, 5.0);
        expect(updated.envelopeStatus, EnvelopeStatus.violation);
        expect(updated.violatingMotionIndices, {7});
      });
    });
  });
}
