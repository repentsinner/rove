import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/src/thermion/scene_line_data.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart' show srgbToLinear;
import 'package:vector_math/vector_math_64.dart' as vm;

LinePrimitive _segment(
  int i, {
  LineCategory category = .linearMove,
  SceneColor? color,
}) => LinePrimitive(
  start: vm.Vector3(i.toDouble(), 0, 0),
  end: vm.Vector3(i + 1.0, 2, 3),
  widthPixels: 1.5,
  key: ToolpathSegmentKey(category: category, progressEnd: 0, color: color),
);

void main() {
  /// @spec §spec:renderer-architecture — line segments pack into typed screen-space batches
  group('packSceneLines', () {
    test('packs four vertices per segment in Filament coordinates', () {
      final batches = packSceneLines([_segment(0)]);

      expect(batches, hasLength(1));
      final batch = batches.single;
      expect(batch.vertexCount, 4);
      // CNC (1, 2, 3) is Filament (1, 3, -2): the end corners sit there,
      // and the start corners carry it as the other endpoint.
      expect(batch.lines.positions.sublist(6, 9), [1, 3, -2]);
      expect(batch.lines.attribute0.sublist(0, 3), [1, 3, -2]);
      expect(batch.lines.attribute0[3], 1.5);
    });

    test('batches by category and skips degenerate segments', () {
      final degenerate = LinePrimitive(
        start: vm.Vector3.zero(),
        end: vm.Vector3.zero(),
        widthPixels: 1.5,
        key: LineCategory.linearMove,
      );
      final batches = packSceneLines([
        _segment(0),
        _segment(1, category: .rapidMove),
        degenerate,
        _segment(2),
      ]);

      expect(batches.map((b) => b.key), [
        LineCategory.linearMove,
        LineCategory.rapidMove,
      ]);
      expect(batches.map((b) => b.vertexCount), [8, 4]);
    });

    test('batches lines of one category apart by opacity', () {
      LinePrimitive line(double opacity) => LinePrimitive(
        start: vm.Vector3.zero(),
        end: vm.Vector3(1, 0, 0),
        widthPixels: 1.5,
        key: LineCategory.workEnvelope,
        opacity: opacity,
      );
      final batches = packSceneLines([line(1), line(0.3), line(1)]);

      expect(batches.map((b) => b.opacity), [1, 0.3]);
      expect(batches.map((b) => b.vertexCount), [8, 4]);
    });

    test("carries a toolpath line's progress into UV1", () {
      final batches = packSceneLines([
        LinePrimitive(
          start: vm.Vector3.zero(),
          end: vm.Vector3(1, 0, 0),
          widthPixels: 1.5,
          key: const ToolpathSegmentKey(
            category: .linearMove,
            progressStart: 0.25,
            progressEnd: 0.5,
          ),
        ),
      ]);

      // Start vertices, then end vertices, as (progress, 0) pairs.
      expect(batches.single.lines.uvs1, [0.25, 0, 0.25, 0, 0.5, 0, 0.5, 0]);
    });

    test('keeps a category in one batch past the 16-bit index limit', () {
      final batches = packSceneLines([
        for (var i = 0; i < 20000; i++) _segment(i),
      ]);

      expect(batches.map((b) => b.vertexCount), [80000]);
    });

    test('colors vertices from the resolved color, white without one', () {
      final batches = packSceneLines([
        _segment(0, color: const SceneColor(1, 0, 0, 0.5)),
        _segment(1),
      ]);

      final colors = batches.single.lines.colors;
      expect(colors.sublist(0, 4), [1, 0, 0, 0.5]);
      expect(colors.sublist(16, 20), [1, 1, 1, 1]);
      expect(batches.single.hasVertexColors, isTrue);
    });

    test('draws a batch without resolved colors in its batch color', () {
      final batches = packSceneLines([_segment(0)]);

      expect(batches.single.hasVertexColors, isFalse);
    });

    test('writes resolved colors as linear RGB, as the batch color is', () {
      const srgbMid = 0.5;
      final batches = packSceneLines([
        _segment(0, color: const SceneColor(srgbMid, srgbMid, srgbMid, 0.5)),
      ]);

      final linear = srgbToLinear(srgbMid);
      expect(batches.single.lines.colors.sublist(0, 4), [
        closeTo(linear, 1e-6),
        closeTo(linear, 1e-6),
        closeTo(linear, 1e-6),
        0.5,
      ]);
    });
  });

  /// @spec §spec:renderer-interface — CNC keys map onto neutral line data above the packer
  group('SceneLineData', () {
    test('gives a toolpath line its category, progress and color', () {
      const color = SceneColor(1, 0, 0, 0.5);
      final data = SceneLineData([
        LinePrimitive(
          start: vm.Vector3.zero(),
          end: vm.Vector3(1, 0, 0),
          widthPixels: 1,
          key: const ToolpathSegmentKey(
            category: .linearMove,
            progressStart: 0.25,
            progressEnd: 0.5,
            color: color,
          ),
        ),
      ]);

      expect(data.batchKeyOf(0), LineCategory.linearMove);
      expect(data.hasProgress(0), isTrue);
      expect((data.progressStartOf(0), data.progressEndOf(0)), (0.25, 0.5));
      expect(data.colorOf(0), color);
      expect(data.vertexColorsOf(0), isTrue);
    });

    test('gives any other line its category alone', () {
      final data = SceneLineData([
        LinePrimitive(
          start: vm.Vector3.zero(),
          end: vm.Vector3(1, 0, 0),
          widthPixels: 1,
          key: LineCategory.workEnvelope,
        ),
      ]);

      expect(data.batchKeyOf(0), LineCategory.workEnvelope);
      expect(data.hasProgress(0), isFalse);
      expect(data.colorOf(0), isNull);
      expect(data.vertexColorsOf(0), isFalse);
    });

    test('reads every line from the list it wraps, allocating none per '
        'line', () {
      const key = ToolpathSegmentKey(category: .clockwiseArc, progressEnd: 1);
      final lines = [_segmentKeyed(key, 0), _segmentKeyed(key, 1)];
      final data = SceneLineData(lines);

      expect(identical(data.lines, lines), isTrue);
      expect(data.progressEndOf(1), 1);
    });

    test('fades the ground grid line categories with the ground alone', () {
      final data = SceneLineData(const []);

      expect(data.fadesWithGround(LineCategory.groundMinor), isTrue);
      expect(data.fadesWithGround(LineCategory.groundMajor), isTrue);
      expect(data.fadesWithGround(LineCategory.workEnvelope), isFalse);
    });
  });
}

LinePrimitive _segmentKeyed(Object key, int i) => LinePrimitive(
  start: vm.Vector3(i.toDouble(), 0, 0),
  end: vm.Vector3(i + 1.0, 0, 0),
  widthPixels: 1,
  key: key,
);
