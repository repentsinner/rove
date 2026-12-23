import 'dart:async';

import 'package:tech_vis/tech_vis.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Places billboards drawn by [ThermionBillboards] each frame, so each
/// keeps its content's height in screen pixels.
///
/// A viewer-facing billboard turns with the camera's right and up axes, so
/// every one shares one screen-aligned orientation and text reads
/// horizontally at any camera angle. A coplanar billboard lies in its
/// plane.
///
/// Each billboard sits in a reference frame of type [F] that the caller
/// names. Its anchor, and the transform set on its asset, are local to that
/// frame, so the caller supplies the camera expressed in each frame.
///
/// Placement runs in the space [convention] declares, the space of the
/// billboards and the camera. [toEngine] turns a transform in that space
/// into one in the engine's space as it is set on an asset.
class ThermionBillboardPlacer<F> {
  /// A placer for billboards in the space of [convention].
  ThermionBillboardPlacer({required this.convention, required this.toEngine});

  /// The convention of the billboards' and the camera's space.
  final CoordinateConvention convention;

  /// Converts a transform in [convention]'s space to the engine's space.
  final vm.Matrix4 Function(vm.Matrix4 transform) toEngine;

  final Map<ThermionAsset<dynamic>, ({BillboardPrimitive billboard, F frame})>
  _billboards = {};

  /// Places [asset], which draws [billboard] in [frame], from the next
  /// [placeAll] on.
  void add(
    ThermionAsset<dynamic> asset,
    BillboardPrimitive billboard,
    F frame,
  ) => _billboards[asset] = (billboard: billboard, frame: frame);

  /// Stops placing [asset].
  void remove(ThermionAsset<dynamic> asset) => _billboards.remove(asset);

  /// Stops placing every billboard.
  void clear() => _billboards.clear();

  /// Sets every billboard's transform for one frame of a viewport
  /// [viewportHeight] pixels tall, seen through a lens with a vertical
  /// field of view of [verticalFovRadians].
  ///
  /// [cameraIn] gives the camera expressed in a billboard's frame, and is
  /// asked once per frame value. A billboard whose anchor lies on or behind
  /// the camera plane keeps its last transform.
  void placeAll({
    required CameraBasis Function(F frame) cameraIn,
    required double verticalFovRadians,
    required double viewportHeight,
  }) {
    final cameras = <F, CameraBasis>{};
    for (final MapEntry(key: asset, value: (:billboard, :frame))
        in _billboards.entries) {
      final camera = cameras[frame] ??= cameraIn(frame);
      final transform = _transform(
        billboard,
        camera,
        verticalFovRadians,
        viewportHeight,
      );
      if (transform == null) continue;
      unawaited(asset.setTransform(toEngine(transform)));
    }
  }

  /// The transform of [billboard]'s quad, whose origin is its alignment
  /// point, or null when its anchor is on or behind the camera plane.
  vm.Matrix4? _transform(
    BillboardPrimitive billboard,
    CameraBasis camera,
    double verticalFovRadians,
    double viewportHeight,
  ) {
    final anchor = billboard.anchor;
    // Depth along the view axis sizes the quad, as perspective does.
    final worldUnitsPerPixel = ScreenSpaceUtils.worldUnitsPerPixelAt(
      anchor,
      camera,
      verticalFovRadians,
      viewportHeight,
    );
    if (worldUnitsPerPixel == null) return null;

    // The quad is one unit tall, so this keeps the content's pixel height.
    final scale = billboard.content.heightPixels * worldUnitsPerPixel;

    switch (billboard.orientation) {
      case CoplanarOrientation(:final normal, :final right):
        final up = convention.cross(normal, right);
        final scaledRight = right * scale;
        final scaledUp = up * scale;
        // The quad's aspect ratio is in its geometry, so a uniform scale
        // keeps its proportions. Its flat vertices ignore the normal's
        // length.
        return vm.Matrix4.zero()
          ..setColumn(
            0,
            vm.Vector4(scaledRight.x, scaledRight.y, scaledRight.z, 0),
          )
          ..setColumn(1, vm.Vector4(scaledUp.x, scaledUp.y, scaledUp.z, 0))
          ..setColumn(2, vm.Vector4(normal.x, normal.y, normal.z, 0))
          ..setColumn(3, vm.Vector4(anchor.x, anchor.y, anchor.z, 1));
      case ViewerFacingOrientation():
        final offset = billboard.offset;
        final position = offset == null
            ? anchor
            : billboardOffsetPosition(
                anchor: anchor,
                direction: offset.direction,
                offsetPixels: offset.pixels,
                worldUnitsPerPixel: worldUnitsPerPixel,
                camera: camera,
              );
        return billboardTransform(
          position: position,
          camera: camera,
          scale: scale,
        );
    }
  }
}
