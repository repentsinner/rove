import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show MachineFront;
import 'package:rove_ui/src/views/viewport_overlays.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// A theme that records each category it resolves.
class _RecordingTheme implements CncSceneTheme {
  final resolved = <Object?>{};

  @override
  SceneColor colorOf(Object? key) {
    resolved.add(key);
    return const SceneColor(0.8, 0.8, 0.8, 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A theme that resolves every category to one color.
class _FlatTheme implements CncSceneTheme {
  @override
  SceneColor colorOf(Object? key) => const SceneColor(0.8, 0.8, 0.8, 1);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ViewCamera _viewFrom(vm.Vector3 position, {vm.Vector3? target}) {
  final at = target ?? vm.Vector3.zero();
  return ViewCamera(
    camera: CameraBasis.lookAt(
      position: position,
      target: at,
      convention: cncConvention,
    ),
    target: at,
  );
}

void main() {
  final viewport = vm.Vector2(1200, 800);

  const plusY = SignedAxis(SpatialAxis.y);
  const minusY = SignedAxis(SpatialAxis.y, negative: true);

  /// @spec §spec:camera-front-bias — the cube's front is the operator's side
  group('navigationCubeFacing', () {
    test('FRONT faces the operator and RIGHT follows the hand rule', () {
      for (final front in [
        plusY,
        minusY,
        const SignedAxis(SpatialAxis.x),
        const SignedAxis(SpatialAxis.x, negative: true),
      ]) {
        final cube = navigationCubeFacing(front);
        final up = cncConvention.up.unitVector;

        expect(cube.normal(NavigationCubeFace.front), front.unitVector);
        expect(
          cube.normal(NavigationCubeFace.right),
          cncConvention.cross(up, front.unitVector),
        );
      }
    });

    test('the default operator side labels -Y FRONT and +X RIGHT', () {
      final cube = navigationCubeFacing(MachineFront.standard.axis);

      expect(cube.normal(NavigationCubeFace.front), vm.Vector3(0, -1, 0));
      expect(cube.normal(NavigationCubeFace.right), vm.Vector3(1, 0, 0));
    });

    test('an operator on the +Y side has RIGHT at -X', () {
      expect(
        navigationCubeFacing(plusY).normal(NavigationCubeFace.right),
        vm.Vector3(-1, 0, 0),
      );
    });
  });

  /// @spec §spec:viewport-overlays — the navigation cube turns with the view
  group('ViewportOverlayModel navigation cube', () {
    test('a view from the operator\'s side sees FRONT most squarely', () {
      final model = ViewportOverlayModel();

      expect(
        model
            .frame(_viewFrom(vm.Vector3(0, 500, 50)), viewport, front: plusY)
            .cubeFaces
            .last
            .face,
        NavigationCubeFace.front,
      );
      expect(
        model
            .frame(_viewFrom(vm.Vector3(0, -500, 50)), viewport, front: minusY)
            .cubeFaces
            .last
            .face,
        NavigationCubeFace.front,
      );
      expect(
        model
            .frame(_viewFrom(vm.Vector3(0, -500, 50)), viewport, front: plusY)
            .cubeFaces
            .last
            .face,
        NavigationCubeFace.back,
      );
    });

    test('a view from above sees TOP most squarely', () {
      final frame = ViewportOverlayModel().frame(
        _viewFrom(vm.Vector3(0, -1, 500)),
        viewport,
        front: plusY,
      );

      expect(frame.cubeFaces.last.face, NavigationCubeFace.top);
    });

    test('the cube sits in the top-right corner', () {
      final frame = ViewportOverlayModel().frame(
        _viewFrom(vm.Vector3(300, -300, 300)),
        viewport,
        front: plusY,
      );

      final rect = frame.cubeRect;
      expect(rect.right, lessThan(viewport.x));
      expect(rect.left, greaterThan(viewport.x / 2));
      expect(rect.top, lessThan(viewport.y / 2));
      for (final face in frame.cubeFaces) {
        for (final corner in face.corners) {
          expect(corner.x, inInclusiveRange(rect.left, rect.right));
          expect(corner.y, inInclusiveRange(rect.top, rect.bottom));
        }
      }
    });
    test('the cube moves down by the top inset, keeping its size', () {
      final view = _viewFrom(vm.Vector3(300, -300, 300));
      final model = ViewportOverlayModel();
      final clear = model.frame(view, viewport, front: plusY).cubeRect;

      final below = model
          .frame(view, viewport, front: plusY, topInset: 120)
          .cubeRect;

      expect(below.top, clear.top + 120);
      expect(below.bottom, clear.bottom + 120);
      expect(below.left, clear.left);
      expect(below.right, clear.right);
    });
  });

  /// @spec §spec:viewport-overlays — the overlay paints above the view and passes input through
  testWidgets('paints the overlay and ignores pointer input', (tester) async {
    final view = ValueNotifier<ViewCamera?>(
      _viewFrom(vm.Vector3(300, -300, 300)),
    );
    addTearDown(view.dispose);
    final front = ValueNotifier<SignedAxis>(plusY);
    addTearDown(front.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            ViewportOverlays(view: view, front: front, theme: _FlatTheme()),
          ],
        ),
      ),
    );
    view.value = _viewFrom(vm.Vector3(0, -300, 300));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(ViewportOverlays),
        matching: find.byType(IgnorePointer),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ViewportOverlays),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
  });

  /// @spec §spec:viewport-overlays — the cube frosts the view behind it the
  /// way the DRO does, and nowhere else
  testWidgets('blurs the view behind the cube, clipped to its outline', (
    tester,
  ) async {
    final camera = _viewFrom(vm.Vector3(300, -300, 300));
    final view = ValueNotifier<ViewCamera?>(camera);
    addTearDown(view.dispose);
    final front = ValueNotifier<SignedAxis>(plusY);
    addTearDown(front.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            ViewportOverlays(view: view, front: front, theme: _FlatTheme()),
          ],
        ),
      ),
    );

    final blur = find.descendant(
      of: find.byType(ViewportOverlays),
      matching: find.byType(BackdropFilter),
    );
    expect(blur, findsOneWidget);
    final clip = tester.widget<ClipPath>(
      find.ancestor(of: blur, matching: find.byType(ClipPath)),
    );
    final size = tester.getSize(find.byType(ViewportOverlays));
    final frame = ViewportOverlayModel().frame(
      camera,
      vm.Vector2(size.width, size.height),
      front: plusY,
    );
    final corners = [
      for (final face in frame.cubeFaces)
        for (final c in face.corners) Offset(c.x, c.y),
    ];
    final expected = Rect.fromPoints(corners.first, corners.first);
    final outline = corners.fold(
      expected,
      (r, c) => r.expandToInclude(Rect.fromPoints(c, c)),
    );
    final bounds = clip.clipper!.getClip(size).getBounds();
    expect(bounds.left, closeTo(outline.left, 0.5));
    expect(bounds.top, closeTo(outline.top, 0.5));
    expect(bounds.right, closeTo(outline.right, 0.5));
    expect(bounds.bottom, closeTo(outline.bottom, 0.5));
  });

  /// @spec §spec:model-measurements — the cube draws in the ground grid's colors
  testWidgets('colors the cube\'s edges, labels, and faces from their own '
      'categories', (tester) async {
    final view = ValueNotifier<ViewCamera?>(
      _viewFrom(vm.Vector3(300, -300, 300)),
    );
    addTearDown(view.dispose);
    final front = ValueNotifier<SignedAxis>(plusY);
    addTearDown(front.dispose);
    final theme = _RecordingTheme();

    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [ViewportOverlays(view: view, front: front, theme: theme)],
        ),
      ),
    );

    expect(theme.resolved, {
      LineCategory.overlay,
      LineCategory.overlayLabel,
      LineCategory.overlayFill,
    });
  });

  /// @spec §spec:viewport-overlays — the cube stays below the controls over the view
  group('ViewportTopInsetReporter', () {
    Future<ViewportTopInset> pumpReporter(
      WidgetTester tester, {
      required double height,
    }) async {
      final inset = ViewportTopInset();
      addTearDown(inset.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              Positioned(
                top: 8,
                right: 8,
                child: ViewportTopInsetReporter(
                  inset: inset,
                  top: 8,
                  child: SizedBox(width: 50, height: height),
                ),
              ),
            ],
          ),
        ),
      );
      return inset;
    }

    testWidgets('reports where the controls end', (tester) async {
      final inset = await pumpReporter(tester, height: 90);

      expect(inset.value, 98);
    });

    testWidgets('reports no inset while the controls are empty', (
      tester,
    ) async {
      final inset = await pumpReporter(tester, height: 0);

      expect(inset.value, 0);
    });
  });
}
