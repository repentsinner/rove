// Pixel test for billboard drawing and placement. Renders headless, where
// nothing resamples the target, so every figure here is the package's own.
@Tags(['gpu'])
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'gpu_harness.dart';

/// Largest distance of a billboard's covered box edge from the fixture's,
/// in target pixels. A pixel is covered when its centre lies inside the
/// quad, so a box edge reads to within half a pixel. The worst edge
/// measured 0.49 px on Mesa llvmpipe 25.2 under Xvfb; a tolerance only
/// tightens.
const _boxTolerancePx = 0.5;

/// Largest difference of a captured channel from the expected value. The
/// target holds eight bits per channel, and the worst channel measured
/// half a step off on Mesa llvmpipe 25.2 under Xvfb; a tolerance only
/// tightens.
const _channelTolerance = 1 / 255;

/// Pixels searched around each fixture box for the billboard's coverage.
const _searchMarginPx = 4;

const _opaqueWhite = [255, 255, 255, 255];
const _transparent = [0, 0, 0, 0];

typedef _Json = Map<String, dynamic>;

double _number(Object? json) => (json! as num).toDouble();

List<double> _numbers(Object? json) =>
    (json! as List<dynamic>).map(_number).toList();

vm.Vector3 _vector3(Object? json) => vm.Vector3.array(_numbers(json));

List<_Json> _list(Object? json) => (json! as List<dynamic>).cast<_Json>();

CoordinateConvention _convention(Object? json) {
  final c = json! as _Json;
  return CoordinateConvention(
    up: SpatialAxis.values.byName(c['up'] as String),
    handedness: Handedness.values.byName(c['handedness'] as String),
  );
}

/// The fixture's stand-in text layout: each character is
/// [characterWidthPerHeight] times the requested height wide.
BillboardContent Function(TextRequest) _textResolver(
  double characterWidthPerHeight,
) =>
    (request) => BillboardContent(
      value: request,
      widthPixels:
          request.text.length * characterWidthPerHeight * request.heightPixels,
      heightPixels: request.heightPixels,
    );

/// Rebuilds a scene's billboards through `tech_vis`'s factories, from the
/// inputs the fixture records, as `tech_vis`'s own vector test does.
List<BillboardPrimitive> _billboards(
  _Json build,
  CameraBasis camera,
  double verticalFovRadians,
  double viewportHeight,
  BillboardContent Function(TextRequest) resolveText,
) {
  switch (build['factory']) {
    case 'CoordinateFrameFactory.create':
      return CoordinateFrameFactory.create(
        CoordinateFrameDescriptor(
          origin: _vector3(build['origin']),
          length: _number(build['length']),
          lineThickness: _number(build['lineThickness']),
          labelPixelSize: _number(build['labelPixelSize']),
          labelOffsetPixels: _number(build['labelOffsetPixels']),
        ),
        keyFor: (_) => null,
        resolveText: resolveText,
      ).whereType<BillboardPrimitive>().toList();
    case 'createCalloutLabel':
      final s = build['style'] as _Json;
      final style = LeaderLineStyle(
        lineWidth: _number(s['lineWidth']),
        gapPixels: _number(s['gapPixels']),
        angledLengthPixels: _number(s['angledLengthPixels']),
        horizontalLengthPixels: _number(s['horizontalLengthPixels']),
        angleDegrees: _number(s['angleDegrees']),
      );
      return [
        for (final c in _list(build['callouts']))
          () {
            final anchor = _vector3(c['anchor']);
            final quadrant = CalloutQuadrant.values.byName(
              c['quadrant'] as String,
            );
            final leader = computeCalloutLeaderGeometry(
              anchor: anchor,
              cameraRight: camera.right,
              cameraUp: camera.up,
              worldUnitsPerPixel: ScreenSpaceUtils.worldUnitsPerPixelAt(
                anchor,
                camera,
                verticalFovRadians,
                viewportHeight,
              )!,
              quadrant: quadrant,
              style: style,
            );
            return createCalloutLabel(
              leader: leader,
              quadrant: quadrant,
              content: resolveText(
                TextRequest(
                  text: c['text'] as String,
                  heightPixels: _number(c['textHeightPixels']),
                ),
              ),
              key: null,
              opacity: 1,
            );
          }(),
      ];
    default:
      return const [];
  }
}

/// Plain opaque content of [billboard]'s content size.
BillboardImage _plainContent(BillboardPrimitive billboard) {
  final content = billboard.content;
  final width = content.widthPixels.round();
  final height = content.heightPixels.round();
  expect(width, content.widthPixels, reason: 'whole-pixel content width');
  expect(height, content.heightPixels, reason: 'whole-pixel content height');

  return imageOf(width, height, (_, _) => _opaqueWhite);
}

const _yUp = CoordinateConvention(
  up: SpatialAxis.y,
  handedness: Handedness.right,
);
const _probeSize = 64;
final _probeFovRadians = vm.radians(45);

/// A camera on +Z of the origin, which projects onto the corner shared by
/// the four centre pixels of the probe's target.
final _probeCamera = CameraBasis.lookAt(
  position: vm.Vector3(0, 0, 10),
  target: vm.Vector3.zero(),
  convention: _yUp,
);

/// Renders [image] as one viewer-facing billboard anchored at [anchor] with
/// its bottom-left corner there, over a [background] gray, and captures it.
Future<Capture> _probe(
  BillboardImage image, {
  vm.Vector3? anchor,
  double background = 0,
}) async {
  final scene = await GpuScene.create(
    width: _probeSize,
    height: _probeSize,
    background: background,
  );
  try {
    await scene.setCamera(_probeCamera, _yUp, _probeFovRadians);
    await scene.drawBillboards(
      [
        BillboardPrimitive(
          content: BillboardContent(
            value: null,
            widthPixels: image.width.toDouble(),
            heightPixels: image.height.toDouble(),
          ),
          anchor: anchor ?? vm.Vector3.zero(),
          alignment: vm.Vector2.zero(),
          key: null,
        ),
      ],
      (_) => image,
      camera: _probeCamera,
      convention: _yUp,
      verticalFovRadians: _probeFovRadians,
    );

    return await scene.capture();
  } finally {
    await scene.dispose();
  }
}

/// The world offset on the probe's anchor plane that moves it [pixels]
/// right and up on screen.
vm.Vector3 _probeOffset(double pixels) {
  final perPixel = ScreenSpaceUtils.worldUnitsPerPixelAt(
    vm.Vector3.zero(),
    _probeCamera,
    _probeFovRadians,
    _probeSize.toDouble(),
  )!;

  return vm.Vector3(pixels * perPixel, pixels * perPixel, 0);
}

void main() {
  /// @spec §spec:renderer-interface — billboards place within the package's recorded tolerance of the reference screen geometry
  group('reference screen geometry billboards', () {
    test('cover the fixture box of every billboard', () async {
      final fixture =
          jsonDecode((await referenceScreenGeometry()).readAsStringSync())
              as _Json;
      final resolveText = _textResolver(
        _number((fixture['textResolver'] as _Json)['characterWidthPerHeight']),
      );

      var measured = 0;
      var worstPx = 0.0;
      for (final scene in _list(fixture['scenes'])) {
        final convention = _convention(scene['convention']);
        for (final view in _list(scene['views'])) {
          final records = _list(
            view['primitives'],
          ).where((p) => p['type'] == 'billboard').toList();
          if (records.isEmpty) continue;

          final c = view['camera'] as _Json;
          final [width, height] = _numbers(c['viewport']);
          final fovRadians = vm.radians(_number(c['verticalFovDegrees']));
          final camera = CameraBasis.lookAt(
            position: _vector3(c['position']),
            target: _vector3(c['target']),
            convention: convention,
          );
          final billboards = _billboards(
            scene['build'] as _Json,
            camera,
            fovRadians,
            height,
            resolveText,
          );
          final reason = '${scene['name']} / ${view['name']}';
          expect(billboards, hasLength(records.length), reason: reason);

          final gpu = await GpuScene.create(
            width: width.toInt(),
            height: height.toInt(),
          );
          final Capture frame;
          try {
            await gpu.setCamera(camera, convention, fovRadians);
            await gpu.drawBillboards(
              billboards,
              _plainContent,
              camera: camera,
              convention: convention,
              verticalFovRadians: fovRadians,
            );
            frame = await gpu.capture();
          } finally {
            await gpu.dispose();
          }

          for (final (i, record) in records.indexed) {
            final want = _numbers(record['box']);
            final [left, top, right, bottom] = want;
            final got = frame.coveredBox(
              left.floor() - _searchMarginPx,
              top.floor() - _searchMarginPx,
              right.ceil() + _searchMarginPx,
              bottom.ceil() + _searchMarginPx,
            );
            expect(got, isNotNull, reason: '$reason #$i drew nothing');
            for (var e = 0; e < want.length; e++) {
              final error = (got![e] - want[e]).abs();
              worstPx = math.max(worstPx, error);
              expect(
                error,
                lessThanOrEqualTo(_boxTolerancePx),
                reason: '$reason #$i edge $e: got $got, want $want',
              );
            }
            measured++;
          }
        }
      }
      expect(measured, greaterThan(0));
      printOnFailure('worst box edge error: $worstPx px');
    });
  });

  /// @spec §spec:renderer-interface — content at a pixel-aligned anchor reaches the target one texel per pixel
  test('content at a pixel-aligned anchor reaches the target one texel '
      'per pixel', () async {
    const width = 16;
    const height = 8;
    // A checkerboard, whose every texel differs from its neighbours, so
    // any filtering across texels shows as a gray pixel.
    bool white(int x, int y) => (x + y).isEven;
    final frame = await _probe(
      imageOf(
        width,
        height,
        (x, y) => white(x, y) ? _opaqueWhite : [0, 0, 0, 255],
      ),
    );

    // The anchor is the bottom-left corner, at the centre of the target.
    const left = _probeSize ~/ 2;
    const top = _probeSize ~/ 2 - height;
    expect(frame.coveredBox(0, 0, _probeSize, _probeSize), [
      left,
      top,
      left + width,
      top + height,
    ]);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        for (var channel = 0; channel < 3; channel++) {
          expect(
            frame.at(left + x, top + y, channel),
            closeTo(white(x, y) ? 1 : 0, _channelTolerance),
            reason: 'texel ($x, $y) channel $channel',
          );
        }
      }
    }
  });

  /// @spec §spec:renderer-interface — content alpha blends premultiplied, with no dark fringe at its edges
  test('content alpha blends premultiplied, with no dark fringe', () async {
    const size = 12;
    const border = 3;
    // A linear gray the white core lightens; straight-alpha filtering of
    // the transparent border would darken the edge below it.
    const background = 0.8;
    final frame = await _probe(
      imageOf(size, size, (x, y) {
        final inside =
            x >= border &&
            x < size - border &&
            y >= border &&
            y < size - border;
        return inside ? _opaqueWhite : _transparent;
      }),
      // Half a pixel off the grid, so each edge pixel samples between a
      // transparent and an opaque texel.
      anchor: _probeOffset(0.5),
      background: background,
    );

    var lit = 0;
    for (var y = 0; y < _probeSize; y++) {
      for (var x = 0; x < _probeSize; x++) {
        final value = frame.at(x, y);
        expect(
          value,
          greaterThanOrEqualTo(background - _channelTolerance),
          reason: 'pixel ($x, $y) is darker than the background',
        );
        if (value > background + _channelTolerance) lit++;
      }
    }
    // The core and its blended edge brighten the background.
    expect(lit, greaterThan((size - 2 * border) * (size - 2 * border)));
  });

  /// @spec §spec:renderer-interface — content alpha blends premultiplied, with no dark fringe at its edges
  test(
    'partly covered content blends its decoded color over the scene',
    () async {
      const size = 8;
      const background = 0.8;
      // Half coverage, as a premultiplied byte and as the fraction the
      // target blends with.
      const alphaByte = 128;
      const alpha = alphaByte / 255;

      double srgbToLinear(double c) => c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

      // Premultiplied bytes, with the straight sRGB value each stands for.
      final fields = [(255 * alpha, 1.0), (64.0, 64 / alphaByte)];
      for (final (premultiplied, straight) in fields) {
        final byte = premultiplied.round();
        final frame = await _probe(
          imageOf(size, size, (_, _) => [byte, byte, byte, alphaByte]),
          background: background,
        );
        final expected =
            srgbToLinear(straight) * alpha + background * (1 - alpha);

        // The field's anchor is its bottom-left corner at the probe's centre;
        // read its interior, clear of filtered edges.
        const left = _probeSize ~/ 2;
        const top = _probeSize ~/ 2 - size;
        const margin = 2;
        for (var y = margin; y < size - margin; y++) {
          for (var x = margin; x < size - margin; x++) {
            expect(
              frame.at(left + x, top + y),
              closeTo(expected, 2 * _channelTolerance),
              reason: 'byte $byte pixel ($x, $y)',
            );
          }
        }
      }
    },
  );

  /// @spec §spec:renderer-interface — content colors reach the target as the content gives them
  test('content colors reach the target as the content gives them', () async {
    // sRGB bytes, including mid-range values that a missing or doubled
    // transfer function moves.
    const colors = [
      [255, 0, 0],
      [0, 255, 0],
      [0, 0, 255],
      [128, 128, 128],
      [64, 192, 32],
      [200, 100, 50],
    ];
    const swatch = 4;
    final frame = await _probe(
      imageOf(swatch * colors.length, swatch, (x, _) {
        final [r, g, b] = colors[x ~/ swatch];
        return [r, g, b, 255];
      }),
    );

    const left = _probeSize ~/ 2;
    const top = _probeSize ~/ 2 - swatch;
    for (final (i, color) in colors.indexed) {
      for (var y = 0; y < swatch; y++) {
        for (var x = 0; x < swatch; x++) {
          for (var channel = 0; channel < 3; channel++) {
            // The target holds linear values, as the app's line colors
            // arrive, so an sRGB byte reaches it decoded.
            expect(
              frame.at(left + i * swatch + x, top + y, channel),
              closeTo(srgbByteToLinear(color[channel]), _channelTolerance),
              reason: 'color $color channel $channel',
            );
          }
        }
      }
    }
  });
}
