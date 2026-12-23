import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

final _space = FilamentSpace(
  const CoordinateConvention(up: SpatialAxis.z, handedness: Handedness.right),
);

LinePrimitive _line(int i, {double opacity = 1, double length = 1}) =>
    LinePrimitive(
      start: vm.Vector3(i.toDouble(), 0, 0),
      end: vm.Vector3(i + length, 2 * length, 3 * length),
      widthPixels: 1.5,
      key: null,
      opacity: opacity,
    );

/// One line's data, as a test writes it.
typedef _Data = ({
  Object key,
  SceneColor? color,
  ({double start, double end})? progress,
  bool vertexColors,
});

_Data _data(
  Object key, {
  SceneColor? color,
  ({double start, double end})? progress,
  bool vertexColors = false,
}) => (key: key, color: color, progress: progress, vertexColors: vertexColors);

/// Answers for each line from a list of [_Data].
final class _ListSource implements LineDataSource {
  const _ListSource(this.data);

  final List<_Data> data;

  @override
  Object batchKeyOf(int i) => data[i].key;

  @override
  SceneColor? colorOf(int i) => data[i].color;

  @override
  bool hasProgress(int i) => data[i].progress != null;

  @override
  double progressStartOf(int i) => data[i].progress!.start;

  @override
  double progressEndOf(int i) => data[i].progress!.end;

  @override
  bool vertexColorsOf(int i) => data[i].vertexColors;

  @override
  bool fadesWithGround(Object batchKey) => batchKey == 'grid';
}

List<PackedLineBatch> _pack(List<(LinePrimitive, _Data)> lines) =>
    packLineBatches(
      [for (final (line, _) in lines) line],
      _ListSource([for (final (_, data) in lines) data]),
      space: _space,
    );

void main() {
  /// @spec §spec:renderer-interface — lines pack from their primitives and the data beside them, with no app keys
  group('packLineBatches', () {
    test('packs four vertices per segment in Filament coordinates', () {
      final batch = _pack([(_line(0), _data('a'))]).single;

      expect(batch.vertexCount, 4);
      // Z-up (1, 2, 3) is Filament (1, 3, -2): the end corners sit there,
      // and the start corners carry it as the other endpoint.
      expect(batch.lines.positions.sublist(6, 9), [1, 3, -2]);
      expect(batch.lines.attribute0.sublist(0, 3), [1, 3, -2]);
      expect(batch.lines.attribute0[3], 1.5);
    });

    test('batches by batch key and opacity, skipping degenerate lines', () {
      final batches = _pack([
        (_line(0), _data('a')),
        (_line(1), _data('b')),
        (_line(2, length: 0), _data('c')),
        (_line(3, opacity: 0.5), _data('a')),
        (_line(4), _data('a')),
      ]);

      expect(batches.map((b) => (b.key, b.opacity, b.vertexCount)), [
        ('a', 1.0, 8),
        ('b', 1.0, 4),
        ('a', 0.5, 4),
      ]);
    });

    test('marks the batches whose key the source says fade with the '
        'ground', () {
      final batches = _pack([
        (_line(0), _data('grid')),
        (_line(1), _data('a')),
      ]);

      expect(batches.map((b) => (b.key, b.fadesWithGround)), [
        ('grid', true),
        ('a', false),
      ]);
    });

    test('carries progress into UV1 in batches that carry it', () {
      final batches = _pack([
        (_line(0), _data('a', progress: (start: 0.25, end: 0.5))),
        (_line(1), _data('a')),
        (_line(2), _data('b')),
      ]);

      expect(batches.map((b) => b.carriesProgress), [true, false]);
      // Start vertices, then end vertices, as (progress, 0) pairs; a line
      // without progress packs 0.
      expect(batches.first.lines.uvs1, [
        ...[0.25, 0, 0.25, 0, 0.5, 0, 0.5, 0],
        ...[0, 0, 0, 0, 0, 0, 0, 0],
      ]);
    });

    test('colors the vertices of a batch a line asks it to, white without '
        'a color', () {
      final batches = _pack([
        (
          _line(0),
          _data('a', color: const SceneColor(1, 0, 0, 0.5), vertexColors: true),
        ),
        (_line(1), _data('a')),
        (_line(2), _data('b', color: const SceneColor(1, 0, 0, 0.5))),
      ]);

      expect(batches.map((b) => b.hasVertexColors), [true, false]);
      final colors = batches.first.lines.colors;
      expect(colors.sublist(0, 4), [1, 0, 0, 0.5]);
      expect(colors.sublist(16, 20), [1, 1, 1, 1]);
      expect(batches.first.colorsOnly.vertexCount, 8);
    });

    test('writes line colors as linear RGB', () {
      const srgbMid = 0.5;
      final batch = _pack([
        (
          _line(0),
          _data(
            'a',
            color: const SceneColor(srgbMid, srgbMid, srgbMid, 0.5),
            vertexColors: true,
          ),
        ),
      ]).single;

      final linear = srgbToLinear(srgbMid);
      expect(batch.lines.colors.sublist(0, 4), [
        closeTo(linear, 1e-6),
        closeTo(linear, 1e-6),
        closeTo(linear, 1e-6),
        0.5,
      ]);
    });
  });
}
