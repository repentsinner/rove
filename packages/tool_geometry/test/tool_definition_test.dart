import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

void main() {
  group('ToolDefinition', () {
    group('constructor', () {
      test('accepts valid parameters', () {
        final tool = ToolDefinition(
          type: .flatEndMill,
          diameter: 6.35,
          overallLength: 50.0,
        );

        expect(tool.diameter, 6.35);
        expect(tool.overallLength, 50.0);
        expect(tool.type, ToolType.flatEndMill);
      });

      test('defaults fluteLength to overallLength when omitted', () {
        final tool = ToolDefinition(
          type: .flatEndMill,
          diameter: 6.0,
          overallLength: 50.0,
        );

        expect(tool.fluteLength, 50.0);
      });

      test('defaults shankDiameter to diameter when omitted', () {
        final tool = ToolDefinition(
          type: .flatEndMill,
          diameter: 6.0,
          overallLength: 50.0,
        );

        expect(tool.shankDiameter, 6.0);
      });

      test('defaults cornerRadius to 0', () {
        final tool = ToolDefinition(
          type: .flatEndMill,
          diameter: 6.0,
          overallLength: 50.0,
        );

        expect(tool.cornerRadius, 0);
      });

      test('throws on zero diameter', () {
        expect(
          () => ToolDefinition(
            type: .flatEndMill,
            diameter: 0,
            overallLength: 50.0,
          ),
          throwsArgumentError,
        );
      });

      test('throws on negative diameter', () {
        expect(
          () => ToolDefinition(
            type: .flatEndMill,
            diameter: -1,
            overallLength: 50.0,
          ),
          throwsArgumentError,
        );
      });

      test('throws on zero overallLength', () {
        expect(
          () => ToolDefinition(
            type: .flatEndMill,
            diameter: 6.0,
            overallLength: 0,
          ),
          throwsArgumentError,
        );
      });
    });

    group('fromFusionJson', () {
      test('parses flat end mill in millimeters', () {
        final json = {
          'type': 'flat end mill',
          'unit': 'millimeters',
          'geometry': {
            'DC': 6.0,
            'OAL': 50.0,
            'LCF': 20.0,
            'SFDM': 6.0,
            'RE': 0,
            'TA': 0,
            'NOF': 4,
          },
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.flatEndMill);
        expect(tool.diameter, 6.0);
        expect(tool.overallLength, 50.0);
        expect(tool.fluteLength, 20.0);
        expect(tool.shankDiameter, 6.0);
        expect(tool.cornerRadius, 0);
      });

      test('converts inches to mm', () {
        final json = {
          'type': 'flat end mill',
          'unit': 'inches',
          'geometry': {'DC': 0.25, 'OAL': 2.0, 'LCF': 0.75, 'SFDM': 0.25},
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.diameter, closeTo(6.35, 0.001));
        expect(tool.overallLength, closeTo(50.8, 0.001));
        expect(tool.fluteLength, closeTo(19.05, 0.001));
        expect(tool.shankDiameter, closeTo(6.35, 0.001));
      });

      test('does not scale angles during inch conversion', () {
        final json = {
          'type': 'chamfer mill',
          'unit': 'inches',
          'geometry': {'DC': 0.5, 'OAL': 2.0, 'SIG': 45.0, 'TA': 10.0},
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.signatureAngle, 45.0);
        expect(tool.taperAngle, 10.0);
      });

      test('parses ball end mill', () {
        final json = {
          'type': 'ball end mill',
          'unit': 'millimeters',
          'geometry': {
            'DC': 10.0,
            'OAL': 75.0,
            'LCF': 25.0,
            'RE': 5.0,
            'SFDM': 10.0,
          },
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.ballEndMill);
        expect(tool.cornerRadius, 5.0);
      });

      test('parses bull nose end mill', () {
        final json = {
          'type': 'bull nose end mill',
          'unit': 'millimeters',
          'geometry': {
            'DC': 10.0,
            'OAL': 75.0,
            'LCF': 25.0,
            'RE': 2.0,
            'SFDM': 10.0,
          },
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.bullNoseEndMill);
        expect(tool.cornerRadius, 2.0);
      });

      test('parses chamfer mill', () {
        final json = {
          'type': 'chamfer mill',
          'unit': 'millimeters',
          'geometry': {'DC': 12.0, 'OAL': 50.0, 'SIG': 45.0},
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.chamferMill);
        expect(tool.signatureAngle, 45.0);
      });

      test('parses drill', () {
        final json = {
          'type': 'drill',
          'unit': 'millimeters',
          'geometry': {
            'DC': 8.0,
            'OAL': 100.0,
            'LCF': 60.0,
            'tip-diameter': 0.5,
            'tip-length': 4.0,
          },
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.drill);
        expect(tool.tipDiameter, 0.5);
        expect(tool.tipLength, 4.0);
      });

      test('defaults unit to millimeters when missing', () {
        final json = {
          'type': 'flat end mill',
          'geometry': {'DC': 6.0, 'OAL': 50.0},
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.diameter, 6.0);
      });

      test('defaults unknown tool type to flat end mill', () {
        final json = {
          'type': 'thread mill',
          'geometry': {'DC': 6.0, 'OAL': 50.0},
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.flatEndMill);
      });

      test('throws when DC is missing or zero', () {
        final json = {
          'type': 'flat end mill',
          'geometry': {'OAL': 50.0},
        };

        expect(() => ToolDefinition.fromFusionJson(json), throwsArgumentError);
      });

      test('throws when OAL is missing or zero', () {
        final json = {
          'type': 'flat end mill',
          'geometry': {'DC': 6.0},
        };

        expect(() => ToolDefinition.fromFusionJson(json), throwsArgumentError);
      });

      test('parses real-world Carbide3D tool entry', () {
        // From carbide3d-tool-library.json — #102 1/8" square end mill
        final json = {
          'BMC': 'carbide',
          'GRADE': 'Mill Generic',
          'description': '#102 - 1/8" Square',
          'type': 'flat end mill',
          'unit': 'inches',
          'vendor': 'Carbide 3D',
          'geometry': {
            'CSP': false,
            'DC': 0.125,
            'HAND': true,
            'LB': 1.5,
            'LCF': 0.5,
            'NOF': 2,
            'NT': 0,
            'OAL': 1.5,
            'RE': 0,
            'SFDM': 0.125,
            'SIG': 0,
            'TA': 0,
            'TP': 0,
            'shoulder-length': 0.5,
            'thread-profile-angle': 0,
            'tip-diameter': 0.125,
            'tip-length': 0,
            'tip-offset': 0,
          },
          'post-process': {'break-control': false, 'comment': '', 'number': 1},
        };

        final tool = ToolDefinition.fromFusionJson(json);

        expect(tool.type, ToolType.flatEndMill);
        expect(tool.diameter, closeTo(3.175, 0.001)); // 0.125 * 25.4
        expect(tool.overallLength, closeTo(38.1, 0.001)); // 1.5 * 25.4
        expect(tool.fluteLength, closeTo(12.7, 0.001)); // 0.5 * 25.4
        expect(tool.shankDiameter, closeTo(3.175, 0.001));
        expect(tool.cornerRadius, 0);
      });
    });
  });
}
