import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/src/measurement_frames.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const _convention = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

/// Sets each request as its text tagged [style], eight pixels a character.
TextResolver _text(String style) =>
    (request) => BillboardContent(
      value: (style, request.text),
      widthPixels: request.text.length * 8.0,
      heightPixels: request.heightPixels,
    );

const _content = BillboardContent(
  value: '40 mm',
  widthPixels: 40,
  heightPixels: 10,
);

/// Within [tolerance] of [expected], component by component.
Matcher _near(vm.Vector3 expected, [double tolerance = 1e-9]) =>
    predicate<vm.Vector3>(
      (v) => (v - expected).length < tolerance,
      'within $tolerance of $expected',
    );

void main() {
  final camera = CameraBasis.lookAt(
    position: vm.Vector3(0, -100, 0),
    target: vm.Vector3.zero(),
    convention: _convention,
  );

  /// @spec §spec:renderer-architecture — a billboard placed from its own alignment, orientation, and offset
  group('billboardPlacement', () {
    test('puts a viewer-facing quad\'s alignment point on its anchor', () {
      final billboard = BillboardPrimitive(
        content: _content,
        anchor: vm.Vector3(1, 2, 3),
        alignment: vm.Vector2(0.5, 0),
        key: 'dimension',
      );

      // 0.5 world units per pixel: the quad is 5 units tall, 20 wide.
      final transform = billboardPlacement(
        billboard,
        camera,
        0.5,
        convention: _convention,
      );
      final bottomLeft = transform.transformed3(vm.Vector3.zero());
      final topRight = transform.transformed3(vm.Vector3(4, 1, 0));

      expect(bottomLeft, _near(vm.Vector3(1, 2, 3) - camera.right * 10));
      expect(
        topRight,
        _near(vm.Vector3(1, 2, 3) + camera.right * 10 + camera.up * 5),
      );
    });

    test('lays a coplanar quad along its declared axes', () {
      final billboard = BillboardPrimitive(
        content: _content,
        anchor: vm.Vector3.zero(),
        orientation: CoplanarOrientation(
          normal: vm.Vector3(0, 0, 1),
          right: vm.Vector3(1, 0, 0),
        ),
        alignment: vm.Vector2.zero(),
        key: 'dimension',
      );

      final transform = billboardPlacement(
        billboard,
        camera,
        1,
        convention: _convention,
      );

      // Z up and X right: the text's own up is Y by the right-hand rule.
      expect(
        transform.transformed3(vm.Vector3(4, 1, 0)),
        _near(vm.Vector3(40, 10, 0)),
      );
    });

    test('moves the quad by its screen offset', () {
      final billboard = BillboardPrimitive(
        content: _content,
        anchor: vm.Vector3.zero(),
        alignment: vm.Vector2.zero(),
        offset: ScreenOffset(direction: camera.up, pixels: 3),
        key: 'dimension',
      );

      final transform = billboardPlacement(
        billboard,
        camera,
        0.5,
        convention: _convention,
      );

      expect(transform.transformed3(vm.Vector3.zero()), _near(camera.up * 1.5));
    });
  });

  /// @spec §spec:model-measurements — a dimension draws from a fixed pool of segments
  group('DimensionFrame', () {
    test('fills the pool from the dimension\'s lines and hides the rest', () {
      final dimension = DimensionElement(
        id: 'w',
        from: vm.Vector3(-20, 0, 0),
        to: vm.Vector3(20, 0, 0),
        offsetDirection: vm.Vector3(0, 0, -1),
        drafting: DraftingConvention.isoOriented,
        format: DisplayFormat.metric,
        worldUnits: UnitSystem.metric,
        key: 'dimension',
      );
      final primitives = dimension.build(
        camera: camera,
        verticalFovRadians: 0.8,
        viewportSize: vm.Vector2(800, 600),
        text: _text('dimension'),
      );
      final lines = primitives.whereType<LinePrimitive>().toList();

      final frame = DimensionFrame.of(primitives);

      expect(frame.segments, hasLength(DimensionElement.maxLines));
      for (var i = 0; i < lines.length; i++) {
        expect(frame.segments[i]!.start, lines[i].start);
        expect(frame.segments[i]!.end, lines[i].end);
      }
      expect(frame.segments.skip(lines.length), everyElement(isNull));
      expect(frame.label, primitives.whereType<BillboardPrimitive>().single);
    });

    test('hides everything when the dimension emits nothing', () {
      final frame = DimensionFrame.of(const []);

      expect(frame.segments, everyElement(isNull));
      expect(frame.label, isNull);
    });

    test('gives a hidden segment no transform, so the renderer hides it', () {
      final line = LinePrimitive(
        start: vm.Vector3(1, 2, 3),
        end: vm.Vector3(4, 2, 3),
        widthPixels: 1,
        key: 'dimension',
      );
      final frame = DimensionFrame.of([line]);
      vm.Vector3 place(vm.Matrix4 m, vm.Vector3 p) => m.transformed3(p);

      final shown = frame.segmentTransform(0)!;
      expect(place(shown, vm.Vector3.zero()), _near(line.start));
      expect(place(shown, vm.Vector3(1, 0, 0)), _near(line.end));

      for (var i = 1; i < DimensionElement.maxLines; i++) {
        expect(frame.segmentTransform(i), isNull);
      }
    });
  });

  /// @spec §spec:model-measurements — the ground grid redraws only when its step changes
  group('GroundGridTracker', () {
    final ground = GroundPlaneElement(
      id: 'g',
      origin: vm.Vector3.zero(),
      patch: const CircularGroundPatch(radius: 200),
      convention: _convention,
      format: DisplayFormat.metric,
      worldUnits: UnitSystem.metric,
      minorKey: 'minor',
      majorKey: 'major',
      labelKey: 'label',
      fillKey: 'fill',
    );
    final tracker = GroundGridTracker(ground);
    final resolver = _text('ground');

    GroundGrid? frameAt(double distance) => tracker.frame(
      camera: CameraBasis.lookAt(
        position: vm.Vector3(0, -distance, distance),
        target: vm.Vector3.zero(),
        convention: _convention,
      ),
      target: vm.Vector3.zero(),
      verticalFovRadians: 0.8,
      viewportHeight: 600,
      text: resolver,
      style: null,
    );

    test('asks for a redraw on the first frame and when the step changes', () {
      final first = frameAt(100);
      expect(first, isNotNull);
      tracker.drawing(first!, style: null);

      // The same view keeps the step, so nothing redraws.
      expect(frameAt(100), isNull);

      // Pulling far back coarsens the step.
      final far = frameAt(5000);
      expect(far, isNotNull);
      expect(far!.minorStep, greaterThan(first.minorStep));
    });

    test('does not ask again while the asked-for grid is drawing', () {
      final tracker = GroundGridTracker(ground);
      final first = tracker.frame(
        camera: camera,
        target: vm.Vector3.zero(),
        verticalFovRadians: 0.8,
        viewportHeight: 600,
        text: resolver,
        style: null,
      );
      tracker.drawing(first!, style: null);

      expect(
        tracker.frame(
          camera: camera,
          target: vm.Vector3.zero(),
          verticalFovRadians: 0.8,
          viewportHeight: 600,
          text: resolver,
          style: null,
        ),
        isNull,
      );
    });

    test('sets the grid labels with the resolver it is given', () {
      final labels = GroundGridTracker(ground)
          .frame(
            camera: camera,
            target: vm.Vector3.zero(),
            verticalFovRadians: 0.8,
            viewportHeight: 600,
            text: resolver,
            style: null,
          )!
          .primitives
          .whereType<BillboardPrimitive>();

      expect(labels, isNotEmpty);
      for (final label in labels) {
        expect((label.content.value! as (String, String)).$1, 'ground');
      }
    });

    /// @spec §spec:memoized-derivations — the grid drawn is keyed by its
    /// step and its style
    test('asks again at the same step in another style', () {
      final tracker = GroundGridTracker(ground);
      final drawn = Object();
      GroundGrid? frame(Object style) => tracker.frame(
        camera: camera,
        target: vm.Vector3.zero(),
        verticalFovRadians: 0.8,
        viewportHeight: 600,
        text: resolver,
        style: style,
      );
      tracker.drawing(frame(drawn)!, style: drawn);
      expect(frame(drawn), isNull);

      expect(frame(Object()), isNotNull);
    });
  });
}
