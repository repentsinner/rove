import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/scene_line_data.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show GeometryWorker, LineBatchColors, PackedLineBatch;
import 'package:vector_math/vector_math_64.dart' as vm;

// Pins the buffers line packing writes for representative scenes, so a
// change to where packing happens shows as a change of bytes. Each batch
// reads as its batch key, opacity, whether it draws per-vertex colors,
// whether it takes a category's progress, its vertex count, and an FNV-1a
// digest of each buffer: positions, CUSTOM0, UV0, UV1, colors, indices. Floats are quantized to 1e-6, so a last-bit
// difference in `pow` between platforms leaves the digests alone.

const _quantum = 1e6;
const _fnvOffset = 0x811c9dc5;
const _fnvPrime = 0x01000193;
const _mask32 = 0xffffffff;

int _digest(Iterable<num> values) {
  var hash = _fnvOffset;
  for (final value in values) {
    final text = value is double ? (value * _quantum).round() : value;
    for (final unit in '$text,'.codeUnits) {
      hash = ((hash ^ unit) * _fnvPrime) & _mask32;
    }
  }

  return hash;
}

String _hex(Iterable<num> values) =>
    _digest(values).toRadixString(16).padLeft(8, '0');

String _snapshot(PackedLineBatch batch) => [
  (batch.key as LineCategory).name,
  batch.opacity,
  batch.hasVertexColors,
  batch.carriesProgress,
  batch.vertexCount,
  _hex(batch.lines.positions),
  _hex(batch.lines.attribute0),
  _hex(batch.lines.uvs),
  _hex(batch.lines.uvs1),
  _hex(batch.lines.colors),
  _hex(batch.lines.indices),
].join(' ');

String _colorsSnapshot(LineBatchColors batch) =>
    [batch.hasVertexColors, batch.vertexCount, _hex(batch.colors)].join(' ');

LinePrimitive _line(
  Object? key,
  double x, {
  double opacity = 1,
  double width = 1.5,
  double length = 1,
}) => LinePrimitive(
  start: vm.Vector3(x, x * 0.5, -x),
  end: vm.Vector3(x + length, x * 0.5 + 2 * length, 3 - x),
  widthPixels: width,
  key: key,
  opacity: opacity,
);

/// A scene category's own lines: theme-keyed lines at two opacities, a
/// ground grid, a key no category names, a toolpath category keyed
/// directly, and toolpath lines with and without resolved colors.
List<LinePrimitive> _mixedScene() => [
  _line(LineCategory.xAxis, 0, width: 2),
  _line(LineCategory.workEnvelope, 1),
  _line(LineCategory.workEnvelope, 2, opacity: 0.4),
  _line(LineCategory.groundMinor, 3, width: 1),
  _line(LineCategory.groundMajor, 4, width: 1),
  _line('no category', 5),
  _line(LineCategory.rapidMove, 6),
  _line(
    const ToolpathSegmentKey(
      category: .linearMove,
      progressStart: 0.125,
      progressEnd: 0.25,
      color: SceneColor(0.5, 0.25, 1, 0.75),
    ),
    7,
  ),
  _line(
    const ToolpathSegmentKey(
      category: .linearMove,
      progressStart: 0.25,
      progressEnd: 0.375,
    ),
    8,
  ),
  _line(
    const ToolpathSegmentKey(
      category: .rapidMove,
      progressStart: 0.375,
      progressEnd: 0.5,
    ),
    9,
  ),
  _line(
    const ToolpathSegmentKey(category: .clockwiseArc, progressEnd: 0.625),
    10,
    length: 0.5,
  ),
  _line(LineCategory.linearMove, 11, length: 0),
  _line(
    const ToolpathSegmentKey(
      category: .throughCut,
      progressStart: 0.75,
      progressEnd: 0.875,
      color: SceneColor(0.04, 0.9, 0.2, 1),
    ),
    12,
  ),
];

/// Toolpath lines with no resolved colors, one of them violating.
List<LinePrimitive> _violationWithoutColors() => [
  _line(
    const ToolpathSegmentKey(
      category: .linearMove,
      progressEnd: 0.5,
      isViolation: true,
    ),
    0,
  ),
  _line(const ToolpathSegmentKey(category: .linearMove, progressEnd: 0.75), 1),
  _line(const ToolpathSegmentKey(category: .rapidMove, progressEnd: 1), 2),
];

const _program = ToolpathProgram(
  text:
      'G0 X0 Y0 Z5\nG1 Z-0.5 F300\nG1 X10 Y0 Z-0.25 F1200\nG2 X20 Y0 I5 J0\n'
      'G3 X10 Y0 I-5 J0\nG1 X5 Z-1 F600\nG0 Z5\nG0 X0 Y0\n',
  startDistanceMode: .absolute,
  startUnits: .millimeters,
);

ToolpathSource _source({Set<int> violations = const {}}) => ToolpathSource(
  program: _program,
  style: ToolpathStyle(theme: VisualizerTheme.createTheme(.classic)),
  violatingMotionIndices: violations,
);

void main() {
  /// @spec §spec:machine-aware-toolpath-visualization — the per-vertex layout of every line batch
  group('line packing characterization', () {
    test('packs a mixed scene category', () {
      expect(packSceneLines(_mixedScene()).map(_snapshot), [
        'xAxis 1.0 false false 4 1039320b 35f8529b 8790348f f763cac5 33be4145 f6ddd2a7',
        'workEnvelope 1.0 false false 4 61713edf afa071cf 8790348f f763cac5 33be4145 f6ddd2a7',
        'workEnvelope 0.4 false false 4 10f415b9 da2af359 8790348f f763cac5 33be4145 f6ddd2a7',
        'groundMinor 1.0 false false 4 96c5b413 0e21b7b1 8790348f f763cac5 33be4145 f6ddd2a7',
        'groundMajor 1.0 false false 4 77951f55 b221a739 8790348f f763cac5 33be4145 f6ddd2a7',
        'generic 1.0 false false 4 65e6bf1d e9990ba1 8790348f f763cac5 33be4145 f6ddd2a7',
        'rapidMove 1.0 true true 8 21d7fb39 290e7735 d7bf2981 281c0189 1dfee4c5 d7e14585',
        'linearMove 1.0 true true 12 803261dd 17627569 1360188b 860fcb1b 76f38f75 1963bde0',
        'clockwiseArc 1.0 true true 4 e6eed2ff 11ecb96b 8790348f dacbdae9 33be4145 f6ddd2a7',
        'throughCut 1.0 true true 4 addc3c87 fc8498b7 8790348f d07a5c9d 21e02085 f6ddd2a7',
      ]);
    });

    test('colors the vertices of a violating batch without resolved '
        'colors', () {
      expect(packSceneLines(_violationWithoutColors()).map(_snapshot), [
        'linearMove 1.0 true true 8 3fa1e5d5 cea5c8b5 d7bf2981 54194de9 1dfee4c5 d7e14585',
        'rapidMove 1.0 false true 4 10f415b9 da2af359 8790348f 57d55f35 33be4145 f6ddd2a7',
      ]);
    });

    group('on the geometry worker', () {
      late GeometryWorker worker;

      setUp(() => worker = cncGeometryWorker());

      tearDown(() async {
        await worker.dispose();
      });

      test('builds a toolpath', () async {
        final built = await worker.build('gcode', _source(violations: {2}));

        expect(built!.map(_snapshot), [
          'linearMove 1.0 true true 8 4abdd70b 28b17209 d7bf2981 1968861b c1b97e75 d7e14585',
          'clockwiseArc 1.0 true true 628 9fa3dc2b 0f226639 3d790ed7 82030d81 15ffa789 452cbc30',
          'counterClockwiseArc 1.0 true true 628 d15e780b 0e01c669 3d790ed7 6f647339 748c75e1 452cbc30',
          'throughCut 1.0 true true 4 077181f1 a5dbb715 8790348f ac8dffc7 18318b35 f6ddd2a7',
          'rapidMove 1.0 true true 8 a99fa283 91a28501 d7bf2981 8fc71d29 d9ad17c5 d7e14585',
        ]);
      });

      test('recolors a toolpath', () async {
        await worker.build('gcode', _source());

        final colors = await worker.recolor(
          'gcode',
          _source(violations: {1, 3}),
        );

        expect(colors!.map(_colorsSnapshot), [
          'true 8 232f1475',
          'true 628 a9142795',
          'true 628 748c75e1',
          'true 4 18318b35',
          'true 8 d9ad17c5',
        ]);
      });
    });
  });
}
