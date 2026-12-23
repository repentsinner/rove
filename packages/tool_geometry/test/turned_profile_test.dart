import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

void main() {
  group('TurnedProfile', () {
    final gen = ToolMeshGenerator();

    TurnedPart part(ToolMesh mesh) =>
        (positions: mesh.positions, indices: mesh.indices);

    /// A cylinder of [diameter] standing [height] tall from [base].
    TurnedPart cylinder(double diameter, double height, double base) => part(
      gen.generateHolder(
        HolderDefinition(
          segments: [
            HolderSegment(
              height: height,
              lowerDiameter: diameter,
              upperDiameter: diameter,
            ),
          ],
        ),
        baseHeight: base,
      )!,
    );

    test('spans every part, from the lowest to the highest', () {
      final profile = TurnedProfile.of([
        cylinder(10, 5, 0),
        cylinder(4, 20, 3),
      ]);
      expect(profile.low, closeTo(0, 1e-4));
      expect(profile.high, closeTo(23, 1e-4));
    });

    test('takes the widest part at each height', () {
      final profile = TurnedProfile.of([
        cylinder(10, 5, 0),
        cylinder(4, 20, 3),
      ]);
      expect(profile.radiusAt(4), closeTo(5, 0.05));
      expect(profile.radiusAt(12), closeTo(2, 0.05));
    });

    test('interpolates along a cone between its rings', () {
      final cone = part(
        gen.generateHolder(
          const HolderDefinition(
            segments: [
              HolderSegment(height: 10, lowerDiameter: 10, upperDiameter: 20),
            ],
          ),
          baseHeight: 0,
        )!,
      );
      final profile = TurnedProfile.of([cone]);
      expect(profile.radiusAt(5), closeTo(7.5, 0.1));
    });

    test('a bore never pulls the outline in', () {
      final nut = DefaultHolders.defaultEntry.holder;
      final profile = TurnedProfile.of([
        part(gen.generateHolder(nut, baseHeight: 0)!),
      ]);
      var z = 0.0;
      for (final segment in nut.segments) {
        final mid = z + segment.height / 2;
        expect(
          profile.radiusAt(mid),
          closeTo((segment.lowerDiameter + segment.upperDiameter) / 4, 0.1),
        );
        z += segment.height;
      }
    });

    test('a height no part covers has no radius', () {
      final profile = TurnedProfile.of([
        cylinder(10, 5, 0),
        cylinder(4, 5, 10),
      ]);
      expect(profile.radiusAt(7.5), 0);
      expect(profile.radiusAt(-1), 0);
    });

    test('follows a fluted tool to its cutting diameter', () {
      final tool = DefaultTools.definitions.first;
      final profile = TurnedProfile.of([part(gen.generateTool(tool))]);
      expect(
        profile.radiusAt(tool.fluteLength / 2),
        closeTo(tool.diameter / 2, 0.05),
      );
      expect(profile.high, closeTo(tool.overallLength, 1e-3));
    });
  });
}
