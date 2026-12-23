import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// @spec §spec:work-envelope-protection — Toolpath envelope classification per boundary table
void main() {
  // Standard machine: 300x300x100 travel, home at origin.
  WorkEnvelope makeEnvelope({double x = 300, double y = 300, double z = 100}) {
    return WorkEnvelope(
      bounds: BoundingBox(
        minBounds: vm.Vector3(-x, -y, -z),
        maxBounds: vm.Vector3(0, 0, 0),
      ),
    );
  }

  BoundingBox makeAABB({
    required double xMin,
    required double xMax,
    required double yMin,
    required double yMax,
    required double zMin,
    required double zMax,
  }) {
    return BoundingBox(
      minBounds: vm.Vector3(xMin, yMin, zMin),
      maxBounds: vm.Vector3(xMax, yMax, zMax),
    );
  }

  group('ToolpathEnvelopeClassification', () {
    group('overall status', () {
      test('valid when toolpath fits within machine envelope', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.status, EnvelopeStatus.valid);
        expect(classification.machineEnvelopeViolation, isFalse);
        expect(classification.spoilboardViolation, isFalse);
      });

      test('violation when toolpath exceeds machine envelope X', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -350,
            xMax: -10, // exceeds -300 min
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.status, EnvelopeStatus.violation);
        expect(classification.machineEnvelopeViolation, isTrue);
      });

      test('violation when toolpath exceeds machine envelope Y', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -350,
            yMax: -10, // exceeds -300 min
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.status, EnvelopeStatus.violation);
        expect(classification.machineEnvelopeViolation, isTrue);
      });

      test('violation when toolpath exceeds machine envelope Z', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -120,
            zMax: 0, // exceeds -100 min
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.status, EnvelopeStatus.violation);
        expect(classification.machineEnvelopeViolation, isTrue);
      });

      test('violation when toolpath exceeds positive bounds', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: 10, // exceeds 0 max
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.status, EnvelopeStatus.violation);
        expect(classification.machineEnvelopeViolation, isTrue);
      });
    });

    group('spoilboard boundary', () {
      test('violation when toolpath crosses spoilboard surface Z', () {
        final workpiece = WorkpieceGeometry(
          materialTopZ: 0,
          materialThickness: 20,
        );

        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -25,
            zMax: 0, // below spoilboard at -20
          ),
          machineEnvelope: makeEnvelope(),
          workpiece: workpiece,
        );

        expect(classification.spoilboardViolation, isTrue);
        expect(classification.status, EnvelopeStatus.violation);
      });

      test('valid when toolpath stays above spoilboard surface Z', () {
        final workpiece = WorkpieceGeometry(
          materialTopZ: 0,
          materialThickness: 20,
        );

        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -15,
            zMax: 0, // above spoilboard at -20
          ),
          machineEnvelope: makeEnvelope(),
          workpiece: workpiece,
        );

        expect(classification.spoilboardViolation, isFalse);
        expect(classification.status, EnvelopeStatus.valid);
      });

      test('no spoilboard check without workpiece geometry', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -99,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.spoilboardViolation, isFalse);
      });

      test('spoilboard violation reported alongside machine violation', () {
        final workpiece = WorkpieceGeometry(
          materialTopZ: 0,
          materialThickness: 20,
        );

        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -350,
            xMax: -10, // exceeds machine X
            yMin: -200,
            yMax: -10,
            zMin: -25,
            zMax: 0, // below spoilboard at -20
          ),
          machineEnvelope: makeEnvelope(),
          workpiece: workpiece,
        );

        expect(classification.machineEnvelopeViolation, isTrue);
        expect(classification.spoilboardViolation, isTrue);
        expect(classification.status, EnvelopeStatus.violation);
      });
    });

    group('warning margin', () {
      test('warning when toolpath approaches envelope boundary', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -298,
            xMax: -10, // within 5mm of -300 boundary
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
          warningMargin: 5.0,
        );

        expect(classification.status, EnvelopeStatus.warning);
        expect(classification.machineEnvelopeViolation, isFalse);
      });

      test('valid when outside warning margin', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -290,
            xMax: -10, // 10mm from boundary, outside 5mm margin
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: -10, // 10mm from max Z, outside 5mm margin
          ),
          machineEnvelope: makeEnvelope(),
          warningMargin: 5.0,
        );

        expect(classification.status, EnvelopeStatus.valid);
      });

      test('violation takes precedence over warning', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -310,
            xMax: -10, // exceeds X
            yMin: -298,
            yMax: -10, // within warning margin on Y
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
          warningMargin: 5.0,
        );

        expect(classification.status, EnvelopeStatus.violation);
      });

      test('warning on Z axis near boundary', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -97,
            zMax: 0, // within 5mm of -100 Z boundary
          ),
          machineEnvelope: makeEnvelope(),
          warningMargin: 5.0,
        );

        expect(classification.status, EnvelopeStatus.warning);
      });

      test('warning near positive boundary', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -2, // within 5mm of 0 max boundary
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
          warningMargin: 5.0,
        );

        expect(classification.status, EnvelopeStatus.warning);
      });
    });

    group('equatable', () {
      test('equal with same inputs', () {
        final bounds = makeAABB(
          xMin: -200,
          xMax: -10,
          yMin: -200,
          yMax: -10,
          zMin: -50,
          zMax: 0,
        );
        final envelope = makeEnvelope();

        final a = ToolpathEnvelopeClassification(
          toolpathBounds: bounds,
          machineEnvelope: envelope,
        );
        final b = ToolpathEnvelopeClassification(
          toolpathBounds: bounds,
          machineEnvelope: envelope,
        );

        expect(a, equals(b));
      });

      test('not equal with different bounds', () {
        final envelope = makeEnvelope();

        final a = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: envelope,
        );
        final b = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -100,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: envelope,
        );

        expect(a, isNot(equals(b)));
      });
    });

    group('overage amounts', () {
      test('reports per-axis overage for machine envelope', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -310,
            xMax: 5, // 10mm below min, 5mm above max
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.xOverage, closeTo(10.0, 0.01));
      });

      test('reports Z overage for machine envelope', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -115,
            zMax: 0, // 15mm beyond -100 Z limit
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.zOverage, closeTo(15.0, 0.01));
      });

      test('zero overage when within bounds', () {
        final classification = ToolpathEnvelopeClassification(
          toolpathBounds: makeAABB(
            xMin: -200,
            xMax: -10,
            yMin: -200,
            yMax: -10,
            zMin: -50,
            zMax: 0,
          ),
          machineEnvelope: makeEnvelope(),
        );

        expect(classification.xOverage, 0.0);
        expect(classification.yOverage, 0.0);
        expect(classification.zOverage, 0.0);
      });
    });

    /// @spec §spec:pre-run-validation — each frame's bounds are offset by
    /// its transform, and their union is compared with the envelope.
    group('placed by frame', () {
      final envelope = makeEnvelope();
      final wco = Point.xyz(-100, -100, -20);

      test(
        'a G91 square from a start near the max edge leaves by its reach',
        () {
          final path = GCodeParser().parseString('G91\nG1 X5 F600\nG1 X-5\n');
          final classification = ToolpathEnvelopeClassification.placed(
            path: path,
            machineEnvelope: envelope,
            wco: wco,
            start: Point.xyz(-2, -150, -10),
          );
          expect(classification.machineEnvelopeViolation, isTrue);
          expect(classification.xOverage, closeTo(3, 1e-9));
          expect(classification.yOverage, 0);
        },
      );

      test('the same square from mid-travel fits', () {
        final path = GCodeParser().parseString('G91\nG1 X5 F600\nG1 X-5\n');
        final classification = ToolpathEnvelopeClassification.placed(
          path: path,
          machineEnvelope: envelope,
          wco: wco,
          start: Point.xyz(-150, -150, -10),
        );
        expect(classification.status, EnvelopeStatus.valid);
      });

      test('work and machine positions are placed by their own frames', () {
        final path = GCodeParser().parseString(
          'G91 G1 X-10 F600\nG90 G1 Y150\nG53 G0 Z5\n',
        );
        final classification = ToolpathEnvelopeClassification.placed(
          path: path,
          machineEnvelope: envelope,
          wco: wco,
          start: Point.xyz(-150, -150, -10),
        );
        // Y150 from the work origin at -100 ends at 50; G53 Z5 at 5.
        expect(classification.yOverage, closeTo(50, 1e-9));
        expect(classification.zOverage, closeTo(5, 1e-9));
        expect(classification.xOverage, 0);
      });

      test('without a start a start-relative range is placed by the work '
          'offset, as the scene draws it', () {
        final path = GCodeParser().parseString('G0 X-10 Y-10\n');
        final classification = ToolpathEnvelopeClassification.placed(
          path: path,
          machineEnvelope: envelope,
          wco: wco,
        );
        expect(classification.toolpathBounds.minBounds.z, -20);
      });
    });
  });
}
