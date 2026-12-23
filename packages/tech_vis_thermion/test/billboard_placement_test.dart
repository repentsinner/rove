import 'dart:math' as math;

import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'fakes.dart';

const _zUp = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

const _content = BillboardContent(
  value: 'label',
  widthPixels: 40,
  heightPixels: 10,
);

const _viewportSize = (width: 800.0, height: 600.0);
final _verticalFov = 2.0 * math.atan(24.0 / (2.0 * 28.0));

/// Within [tolerance] of [expected], component by component.
Matcher _near(vm.Vector3 expected, [double tolerance = 1e-9]) =>
    predicate<vm.Vector3>(
      (v) => (v - expected).length < tolerance,
      'within $tolerance of $expected',
    );

void main() {
  final camera = CameraBasis.lookAt(
    position: vm.Vector3(30, -200, 50),
    target: vm.Vector3.zero(),
    convention: _zUp,
  );

  ThermionBillboardPlacer<String> placer({
    vm.Matrix4 Function(vm.Matrix4 transform)? toEngine,
  }) => ThermionBillboardPlacer<String>(
    convention: _zUp,
    toEngine: toEngine ?? (transform) => transform,
  );

  void placeAll(
    ThermionBillboardPlacer<String> placer, [
    CameraBasis Function(String frame)? cameraIn,
  ]) => placer.placeAll(
    cameraIn: cameraIn ?? (_) => camera,
    verticalFovRadians: _verticalFov,
    viewportHeight: _viewportSize.height,
  );

  vm.Vector2 screenOf(vm.Vector3 point) => ScreenSpaceUtils.worldToScreen(
    point,
    camera,
    _verticalFov,
    vm.Vector2(_viewportSize.width, _viewportSize.height),
  )!;

  BillboardPrimitive billboardAt(
    vm.Vector3 anchor, {
    BillboardOrientation orientation = const ViewerFacingOrientation(),
    ScreenOffset? offset,
  }) => BillboardPrimitive(
    content: _content,
    anchor: anchor,
    orientation: orientation,
    offset: offset,
    key: 'label',
  );

  /// @spec §spec:renderer-interface — billboards face the camera at their content's pixel height
  group('ThermionBillboardPlacer', () {
    test('turns a viewer-facing quad to face the camera', () {
      final asset = RecordingAsset();
      final placement = placer()
        ..add(asset, billboardAt(vm.Vector3(5, 10, 0)), 'machine');

      placeAll(placement);

      final transform = asset.transform!;
      final origin = transform.transformed3(vm.Vector3.zero());
      vm.Vector3 axis(vm.Vector3 local) =>
          (transform.transformed3(local) - origin).normalized();
      expect(origin, _near(vm.Vector3(5, 10, 0)));
      expect(axis(vm.Vector3(1, 0, 0)), _near(camera.right));
      expect(axis(vm.Vector3(0, 1, 0)), _near(camera.up));
      expect(axis(vm.Vector3(0, 0, 1)), _near(camera.toViewer));
    });

    test('keeps the content\'s pixel height at any depth', () {
      final near = RecordingAsset();
      final far = RecordingAsset();
      final placement = placer()
        ..add(near, billboardAt(vm.Vector3(0, -100, 20)), 'machine')
        ..add(far, billboardAt(vm.Vector3(-40, 300, 0)), 'machine');

      placeAll(placement);

      for (final asset in [near, far]) {
        final transform = asset.transform!;
        final bottom = screenOf(transform.transformed3(vm.Vector3.zero()));
        final top = screenOf(transform.transformed3(vm.Vector3(0, 1, 0)));
        expect((bottom - top).length, closeTo(_content.heightPixels, 1e-6));
      }
    });

    test('moves a viewer-facing quad by its screen offset', () {
      final asset = RecordingAsset();
      final anchor = vm.Vector3(0, 0, 10);
      final placement = placer()
        ..add(
          asset,
          billboardAt(
            anchor,
            offset: ScreenOffset(direction: camera.up, pixels: 12),
          ),
          'machine',
        );

      placeAll(placement);

      final origin = asset.transform!.transformed3(vm.Vector3.zero());
      expect((screenOf(anchor) - screenOf(origin)).y, closeTo(12, 1e-6));
    });

    test('lays a coplanar quad in its plane at its pixel height', () {
      final asset = RecordingAsset();
      final anchor = vm.Vector3(0, 0, 0);
      final placement = placer()
        ..add(
          asset,
          billboardAt(
            anchor,
            orientation: CoplanarOrientation(
              normal: vm.Vector3(0, 0, 1),
              right: vm.Vector3(1, 0, 0),
            ),
          ),
          'machine',
        );

      placeAll(placement);

      final worldUnitsPerPixel = ScreenSpaceUtils.worldUnitsPerPixelAt(
        anchor,
        camera,
        _verticalFov,
        _viewportSize.height,
      )!;
      final scale = _content.heightPixels * worldUnitsPerPixel;
      final transform = asset.transform!;
      // Z up and X right: the text's own up is Y by the right-hand rule.
      expect(
        transform.transformed3(vm.Vector3(1, 1, 0)),
        _near(vm.Vector3(scale, scale, 0), 1e-6),
      );
      expect(
        transform.transformed3(vm.Vector3(0, 0, 1)),
        _near(vm.Vector3(0, 0, 1), 1e-6),
      );
    });

    test('leaves a billboard behind the camera where it was', () {
      final asset = RecordingAsset();
      final behind = camera.position - camera.forward * 10;
      final placement = placer()..add(asset, billboardAt(behind), 'machine');

      placeAll(placement);

      expect(asset.transforms, isEmpty);
    });

    test('places each billboard with the camera in its own frame', () {
      final machine = RecordingAsset();
      final program = RecordingAsset();
      final origin = vm.Vector3(10, 20, 30);
      final programCamera = CameraBasis(
        position: camera.position - origin,
        forward: camera.forward,
        right: camera.right,
        up: camera.up,
      );
      final frames = <String>[];
      final placement = placer()
        ..add(machine, billboardAt(vm.Vector3(1, 2, 3) + origin), 'machine')
        ..add(program, billboardAt(vm.Vector3(1, 2, 3)), 'program')
        ..add(RecordingAsset(), billboardAt(vm.Vector3(4, 5, 6)), 'program');

      placeAll(placement, (frame) {
        frames.add(frame);
        return frame == 'program' ? programCamera : camera;
      });

      // The program frame sits at origin in the machine frame, so its
      // billboard draws where the machine-frame one does.
      final world = vm.Matrix4.translation(origin)
        ..multiply(program.transform!);
      for (var i = 0; i < 16; i++) {
        expect(world.storage[i], closeTo(machine.transform!.storage[i], 1e-9));
      }
      expect(frames, unorderedEquals(['machine', 'program']));
    });

    test('hands each transform to the engine through toEngine', () {
      final asset = RecordingAsset();
      final engine = vm.Matrix4.rotationX(-math.pi / 2);
      final placement = placer(toEngine: engine.multiplied)
        ..add(asset, billboardAt(vm.Vector3(5, 10, 0)), 'machine');
      final scene = RecordingAsset();
      final reference = placer()
        ..add(scene, billboardAt(vm.Vector3(5, 10, 0)), 'machine');

      placeAll(placement);
      placeAll(reference);

      expect(asset.transform, engine.multiplied(scene.transform!));
    });

    test('stops placing a removed billboard', () {
      final kept = RecordingAsset();
      final removed = RecordingAsset();
      final placement = placer()
        ..add(kept, billboardAt(vm.Vector3.zero()), 'machine')
        ..add(removed, billboardAt(vm.Vector3.zero()), 'machine')
        ..remove(removed);

      placeAll(placement);

      expect(kept.transforms, hasLength(1));
      expect(removed.transforms, isEmpty);

      placement.clear();
      placeAll(placement);

      expect(kept.transforms, hasLength(1));
    });
  });
}
