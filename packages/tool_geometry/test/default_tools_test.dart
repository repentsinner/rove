import 'dart:convert';

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

void main() {
  group('DefaultTools', () {
    test('fusionJson is valid Fusion v2 JSON', () {
      final map = jsonDecode(DefaultTools.fusionJson) as Map<String, dynamic>;
      expect(map['version'], 2);
      expect(map['data'], isA<List<dynamic>>());
      expect((map['data'] as List).length, 6);
    });

    test('definitions returns 6 tools', () {
      expect(DefaultTools.definitions, hasLength(6));
    });

    test('the first tool, the default, is the 1/8in flat end mill', () {
      expect(DefaultTools.definitions.first.diameter, closeTo(3.175, 0.001));
    });

    test('contains a 1/16in flat end mill on a 1/8in shank', () {
      final tool = DefaultTools.definitions[5];
      expect(tool.type, ToolType.flatEndMill);
      expect(tool.diameter, closeTo(1.5875, 0.001)); // 0.0625 * 25.4
      expect(tool.fluteLength, closeTo(4.7625, 0.001)); // 0.1875 * 25.4
      expect(tool.shankDiameter, closeTo(3.175, 0.001));
    });

    test('every entry carries a distinct guid, found by byGuid', () {
      final guids = [for (final e in DefaultTools.entries) e.guid];

      expect(guids, everyElement(isNotNull));
      expect(guids.toSet(), hasLength(guids.length));
      for (final entry in DefaultTools.entries) {
        expect(DefaultTools.byGuid(entry.guid!), same(entry));
      }
    });

    test('definitions list is unmodifiable', () {
      expect(
        () => DefaultTools.definitions.removeAt(0),
        throwsUnsupportedError,
      );
    });

    test('contains 1/8in flat end mill', () {
      final tool = DefaultTools.definitions[0];
      expect(tool.type, ToolType.flatEndMill);
      expect(tool.diameter, closeTo(3.175, 0.001)); // 0.125 * 25.4
    });

    test('contains 1/4in flat end mill', () {
      final tool = DefaultTools.definitions[1];
      expect(tool.type, ToolType.flatEndMill);
      expect(tool.diameter, closeTo(6.35, 0.001)); // 0.25 * 25.4
    });

    test('contains 1/4in ball end mill', () {
      final tool = DefaultTools.definitions[2];
      expect(tool.type, ToolType.ballEndMill);
      expect(tool.diameter, closeTo(6.35, 0.001));
      expect(tool.cornerRadius, closeTo(3.175, 0.001)); // RE = DC/2
    });

    test('contains 60-degree V-carve bit', () {
      final tool = DefaultTools.definitions[3];
      expect(tool.type, ToolType.chamferMill);
      expect(tool.signatureAngle, 60); // included angle
    });

    test('contains 90-degree V-carve bit', () {
      final tool = DefaultTools.definitions[4];
      expect(tool.type, ToolType.chamferMill);
      expect(tool.signatureAngle, 90); // included angle
    });

    test('all tools generate valid meshes', () {
      final generator = ToolMeshGenerator();
      for (final tool in DefaultTools.definitions) {
        final mesh = generator.generateTool(tool);
        expect(
          mesh.vertexCount,
          greaterThan(0),
          reason: '${tool.type} should produce vertices',
        );
        expect(
          mesh.triangleCount,
          greaterThan(0),
          reason: '${tool.type} should produce triangles',
        );
      }
    });
  });
}
