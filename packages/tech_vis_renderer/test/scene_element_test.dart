import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const _convention = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

/// Sets text at a fixed advance per character, with the text as the
/// content's value.
BillboardContent _text(TextRequest request) => BillboardContent(
  value: request.text,
  widthPixels: request.text.length * request.heightPixels * 0.6,
  heightPixels: request.heightPixels,
);

void main() {
  final camera = CameraBasis.lookAt(
    position: vm.Vector3(250, -300, 250),
    target: vm.Vector3.zero(),
    convention: _convention,
  );
  const fov = 0.8;
  final viewport = vm.Vector2(1200, 800);

  group('ProgramLinesElement', () {
    test('builds its lines from the prepared program and its inputs', () {
      const element = _CountedLines(_CountProgram('a'), 3);

      final prepared = element.program.prepare();
      final lines = element.program.build(prepared, element.inputs);

      expect(lines, hasLength(3));
      expect(lines.map((line) => line.key), everyElement('a'));
    });
  });

  group('MovableSegmentsElement', () {
    test('is built at full opacity by default', () {
      final element = MovableSegmentsElement(
        segments: [
          MovableSegment(
            id: 'segment',
            start: vm.Vector3.zero(),
            end: vm.Vector3(1, 0, 0),
          ),
        ],
        key: 'key',
      );

      expect(element.opacity, 1.0);
    });
  });

  group('CalloutElement', () {
    const label = BillboardContent(
      value: 'label',
      widthPixels: 40,
      heightPixels: 16,
    );

    test('resolves its chrome from its key by default', () {
      final callout = CalloutElement(
        id: 'callout',
        anchor: vm.Vector3.zero(),
        label: label,
        key: 'key',
        leaderStyle: const LeaderLineStyle(),
      );

      expect(callout.chromeKey, 'key');
    });

    test('resolves its chrome from the chrome key it is given', () {
      final callout = CalloutElement(
        id: 'callout',
        anchor: vm.Vector3.zero(),
        label: label,
        key: 'key',
        chromeKey: 'chrome',
        leaderStyle: const LeaderLineStyle(),
      );

      expect(callout.chromeKey, 'chrome');
    });
  });

  group('GroundPlaneElement.build', () {
    final ground = GroundPlaneElement(
      id: 'ground',
      origin: vm.Vector3(0, 0, 5),
      patch: const CircularGroundPatch(radius: 100),
      convention: _convention,
      format: DisplayFormat.metric,
      worldUnits: UnitSystem.metric,
      minorKey: 'minor',
      majorKey: 'major',
      labelKey: 'label',
      fillKey: 'fill',
    );

    test("draws the grid in the element's plane with the element's keys", () {
      final grid = ground.build(
        camera: camera,
        target: vm.Vector3.zero(),
        verticalFovRadians: fov,
        viewportHeight: viewport.y,
        text: _text,
      );
      final lines = grid.primitives.whereType<LinePrimitive>().toList();
      final labels = grid.primitives.whereType<BillboardPrimitive>().toList();

      expect(lines.map((l) => l.key).toSet(), {'minor', 'major'});
      for (final line in lines) {
        expect(line.start.z, 5);
        expect(line.end.z, 5);
      }
      expect(labels, isNotEmpty);
      expect(labels.map((l) => l.key).toSet(), {'label'});
    });
  });

  group('DimensionElement.build', () {
    final width = DimensionElement(
      id: 'width',
      from: vm.Vector3(-20, 0, 0),
      to: vm.Vector3(20, 0, 0),
      drafting: DraftingConvention.isoOriented,
      format: DisplayFormat.metric,
      worldUnits: UnitSystem.metric,
      key: 'dimension',
    );

    test(
      "emits lines and a label of the measured length, keyed with the element's key",
      () {
        final primitives = width.build(
          camera: camera,
          verticalFovRadians: fov,
          viewportSize: viewport,
          text: _text,
        );
        final lines = primitives.whereType<LinePrimitive>();
        final label = primitives.whereType<BillboardPrimitive>().single;

        expect(lines, isNotEmpty);
        expect(lines.length, lessThanOrEqualTo(DimensionElement.maxLines));
        expect(lines.map((l) => l.key).toSet(), {'dimension'});
        expect(label.key, 'dimension');
        expect(label.content.value, '40 mm');
      },
    );
  });

  group('SceneColor', () {
    test('equals a color with the same components', () {
      const color = SceneColor(0.1, 0.2, 0.3, 1);

      expect(color, const SceneColor(0.1, 0.2, 0.3, 1));
      expect(color.hashCode, const SceneColor(0.1, 0.2, 0.3, 1).hashCode);
      expect(color, isNot(const SceneColor(0, 0, 0, 1)));
    });
  });

  group('SceneLineStyle', () {
    test('equals a style of the same width', () {
      const style = SceneLineStyle(widthPixels: 2);

      expect(style, const SceneLineStyle(widthPixels: 2));
      expect(style.hashCode, const SceneLineStyle(widthPixels: 2).hashCode);
      expect(style, isNot(const SceneLineStyle(widthPixels: 3)));
    });
  });
}

/// A program of unit lines keyed by its name, as prepared.
final class _CountProgram implements LineProgram<String, int> {
  const _CountProgram(this.name);

  final String name;

  @override
  String prepare() => name;

  @override
  List<LinePrimitive> build(String prepared, int count) => [
    for (var i = 0; i < count; i++)
      LinePrimitive(
        start: vm.Vector3(i.toDouble(), 0, 0),
        end: vm.Vector3(i + 1.0, 0, 0),
        widthPixels: 1,
        key: prepared,
      ),
  ];
}

/// The lines of a [_CountProgram], [inputs] of them.
final class _CountedLines extends ProgramLinesElement<String, int> {
  const _CountedLines(this.program, this.inputs);

  @override
  final _CountProgram program;

  @override
  final int inputs;
}
