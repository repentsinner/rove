import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
// FFIFilamentApp is the headless entry point; the public library exports
// only its interface.
// ignore: implementation_imports
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const _near = 0.1;
const _far = 2000.0;

/// The single reference frame the tests place billboards in.
const _sceneFrame = 0;

bool _appCreated = false;

/// The billboard material, loaded once for the one Filament app.
Material<dynamic>? _billboardMaterial;

/// Loads the package's billboard material from its file beside `lib/`.
Future<Material<dynamic>> _loadBillboardMaterial() async {
  final lib = await Isolate.resolvePackageUri(
    Uri.parse('package:tech_vis_thermion/'),
  );
  if (lib == null) {
    throw StateError('package:tech_vis_thermion does not resolve');
  }

  return ThermionBillboards.loadMaterial(
    (key) async => File.fromUri(
      lib.resolve('../${key.replaceFirst('packages/tech_vis_thermion/', '')}'),
    ).readAsBytesSync(),
  );
}

/// The platform's native backend, as the app draws with. Headless OpenGL
/// never returns from its first engine call on macOS, and Metal is what the
/// macOS app renders through.
final _backend = Platform.isMacOS ? Backend.METAL : Backend.OPENGL;

/// Returns `tech_vis`'s reference screen geometry fixture, from the
/// checkout of the pinned `tech_vis` commit that pub resolved.
///
/// Pub clones the whole repository for a git dependency, so `vectors/`
/// sits beside the `dart/` package it resolves to.
Future<File> referenceScreenGeometry() async {
  final lib = await Isolate.resolvePackageUri(Uri.parse('package:tech_vis/'));
  if (lib == null) throw StateError('package:tech_vis does not resolve');
  final fixture = File.fromUri(
    lib.resolve('../../vectors/reference_screen_geometry.json'),
  );
  if (!fixture.existsSync()) {
    throw StateError(
      'No reference screen geometry at ${fixture.path}. The fixture is read '
      "from the git checkout of tech_vis's pinned commit, beside its dart/ "
      'package; a hosted tech_vis carries no vectors/.',
    );
  }

  return fixture;
}

/// Maps a transform in a convention's space to Filament's right-handed
/// space.
///
/// Filament takes any up axis the camera names, so a right-handed space
/// passes through unchanged. A left-handed space mirrors its X axis, which
/// turns its cross product into Filament's and keeps every projected point
/// where the convention's own projection puts it.
vm.Matrix4 engineSpace(CoordinateConvention convention) =>
    switch (convention.handedness) {
      Handedness.right => vm.Matrix4.identity(),
      Handedness.left => vm.Matrix4.diagonal3Values(-1, 1, 1),
    };

/// A headless viewer rendering into an offscreen swap chain.
///
/// Nothing resamples the render target, so a capture shows exactly what
/// the billboard material produced.
class GpuScene {
  GpuScene._(this.viewer, this.swapChain, this.width, this.height);

  final ThermionViewer viewer;
  final SwapChain<dynamic> swapChain;
  final int width;
  final int height;

  final List<BillboardAsset> _billboards = [];

  /// Creates a scene of [width] × [height] target pixels, cleared to
  /// [background], a linear RGB gray level.
  static Future<GpuScene> create({
    required int width,
    required int height,
    double background = 0,
  }) async {
    if (!_appCreated) {
      await FFIFilamentApp.create(
        config: FFIFilamentConfig(
          loadResource: (uri) async =>
              File(uri.replaceAll('file://', '')).readAsBytesSync(),
          backend: _backend,
        ),
      );
      _appCreated = true;
    }
    final app = FilamentApp.instance!;
    final swapChain = await app.createHeadlessSwapChain(width, height);
    final viewer = ThermionViewerFFI(app: app as FFIFilamentApp);
    await viewer.initialized;
    await app.renderManager.attach(viewer.view, swapChain);
    await viewer.view.setViewport(width, height);
    // As in the app: the target receives the material's output untouched.
    await viewer.view.setPostProcessing(false);
    await app.setClearOptions(background, background, background, 1);

    return GpuScene._(viewer, swapChain, width, height);
  }

  /// Points the engine camera along [camera], a basis in [convention]'s
  /// space, with a vertical field of view of [verticalFovRadians].
  Future<void> setCamera(
    CameraBasis camera,
    CoordinateConvention convention,
    double verticalFovRadians,
  ) async {
    final toEngine = engineSpace(convention);
    vm.Vector3 axis(vm.Vector3 v) => toEngine.transformed3(v);
    final right = axis(camera.right);
    final up = axis(camera.up);
    // A Filament camera looks down its -Z axis.
    final back = -axis(camera.forward);
    final position = axis(camera.position);
    final model = vm.Matrix4.zero()
      ..setColumn(0, vm.Vector4(right.x, right.y, right.z, 0))
      ..setColumn(1, vm.Vector4(up.x, up.y, up.z, 0))
      ..setColumn(2, vm.Vector4(back.x, back.y, back.z, 0))
      ..setColumn(3, vm.Vector4(position.x, position.y, position.z, 1));

    final engineCamera = await viewer.getActiveCamera();
    await engineCamera.setProjectionFromVerticalFieldOfView(
      verticalFovRadians * 180 / math.pi,
      _near,
      _far,
      width / height,
    );
    await engineCamera.setModelMatrix(model);
  }

  /// Draws [billboards], each with the image [imageOf] gives it, and places
  /// them through [ThermionBillboardPlacer] for [camera].
  Future<void> drawBillboards(
    List<BillboardPrimitive> billboards,
    BillboardImage Function(BillboardPrimitive billboard) imageOf, {
    required CameraBasis camera,
    required CoordinateConvention convention,
    required double verticalFovRadians,
  }) async {
    final toEngine = engineSpace(convention);
    final placer = ThermionBillboardPlacer<int>(
      convention: convention,
      toEngine: toEngine.multiplied,
    );
    final material = _billboardMaterial ??= await _loadBillboardMaterial();
    for (final billboard in billboards) {
      final drawn = await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: billboard,
        image: imageOf(billboard),
      );
      _billboards.add(drawn!);
      placer.add(drawn.asset, billboard, _sceneFrame);
    }
    placer.placeAll(
      cameraIn: (_) => camera,
      verticalFovRadians: verticalFovRadians,
      viewportHeight: height.toDouble(),
    );
  }

  /// Renders one frame and returns the target's linear RGBA.
  Future<Capture> capture() async {
    final frames = await FilamentApp.instance!.capture(
      swapChain,
      view: viewer.view,
    );

    return Capture(frames.first.$2.buffer.asFloat32List(), width, height);
  }

  Future<void> dispose() async {
    for (final billboard in _billboards) {
      await viewer.destroyAsset(billboard.asset);
      await billboard.texture.destroy();
    }
    await viewer.dispose();
    await FilamentApp.instance!.destroySwapChain(swapChain);
  }
}

/// One captured frame of the render target.
class Capture {
  Capture(this.rgba, this.width, this.height);

  /// Four floats per pixel, rows from the top as screen coordinates run.
  final Float32List rgba;
  final int width;
  final int height;

  /// Returns channel [channel] of the pixel in column [x] and row [y] from
  /// the top.
  double at(int x, int y, [int channel = 0]) =>
      rgba[(y * width + x) * 4 + channel];

  /// The box of pixels in the window [left, right) × [top, bottom) whose
  /// red channel exceeds [threshold], as [left, top, right, bottom] pixel
  /// edges, or null when none does.
  List<int>? coveredBox(
    int left,
    int top,
    int right,
    int bottom, {
    double threshold = 0.5,
  }) {
    int? x0, y0, x1, y1;
    for (var y = math.max(top, 0); y < math.min(bottom, height); y++) {
      for (var x = math.max(left, 0); x < math.min(right, width); x++) {
        if (at(x, y) <= threshold) continue;
        x0 = math.min(x0 ?? x, x);
        y0 = math.min(y0 ?? y, y);
        x1 = math.max(x1 ?? x + 1, x + 1);
        y1 = math.max(y1 ?? y + 1, y + 1);
      }
    }
    if (x0 == null) return null;

    return [x0, y0!, x1!, y1!];
  }
}

/// Returns an image [width] × [height] pixels whose pixel in column `x`
/// and row `y` from the top is the RGBA [pixel] returns.
BillboardImage imageOf(
  int width,
  int height,
  List<int> Function(int x, int y) pixel,
) {
  final pixels = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      pixels.setAll((y * width + x) * 4, pixel(x, y));
    }
  }

  return BillboardImage(pixels: pixels, width: width, height: height);
}

/// Returns the linear value of the eight-bit sRGB-encoded [byte].
double srgbByteToLinear(int byte) {
  final c = byte / 255;

  return c <= 0.04045
      ? c / 12.92
      : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}
