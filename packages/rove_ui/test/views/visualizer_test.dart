// Verifies §spec:widget-rebuild-scope for the 3D view: the Visualizer is a
// leaf the layout hosts, and a gesture rebuilds nothing (the ticker reads
// the camera each frame).

import 'package:camera_rig/camera_rig.dart' show Lens;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart' show CncSceneTheme;
import 'package:rove_domain/rove_domain.dart' show FramingTarget;
import 'package:rove_ui/rove_ui.dart';
import 'package:rove_ui/src/views/viewport_overlays.dart' show ViewportOverlays;
import 'package:tech_vis_renderer/tech_vis_renderer.dart'
    show FrameContext, SceneColor;
import 'package:vector_math/vector_math_64.dart' as vm;

import '../helpers/build_counts.dart';
import '../helpers/pump_helpers.dart';
import '../helpers/visualizer_harness.dart';

/// One display frame at 120 Hz.
const _frame = Duration(microseconds: 8333);

/// Longer than the Visualizer's texture-settling delay.
const _settled = Duration(seconds: 1);

Future<VisualizerHarness> _pumpVisualizer(WidgetTester tester) async {
  final harness = VisualizerHarness();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: <ThemeExtension>[defaultTestWorkbenchTheme]),
      home: harness.wrap(Visualizer(buildView: harness.buildView)),
    ),
  );
  // Let initialization complete and the spinner settle.
  await tester.pump();
  await tester.pump(_settled);
  return harness;
}

/// Builds of [type] while [run] executes.
Future<int> _buildsOf(Type type, Future<void> Function() run) async =>
    (await countBuilds(run))[type] ?? 0;

void main() {
  group('§spec:widget-rebuild-scope Visualizer', () {
    testWidgets('is a leaf: it builds no layout shell', (tester) async {
      await _pumpVisualizer(tester);

      expect(find.byType(Visualizer), findsOneWidget);
      expect(find.byType(VSCodeLayout), findsNothing);
    });

    testWidgets('shows the view the shell supplies', (tester) async {
      await _pumpVisualizer(tester);

      expect(find.byKey(VisualizerHarness.viewKey), findsOneWidget);
    });

    testWidgets('a scroll zoom moves the camera without a rebuild', (
      tester,
    ) async {
      final harness = await _pumpVisualizer(tester);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      final center = tester.getCenter(find.byType(Visualizer));

      final builds = await _buildsOf(Visualizer, () async {
        tester.binding.handlePointerEvent(pointer.hover(center));
        tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, 20)));
        await tester.pump(_frame);
      });

      verify(() => harness.camera.scroll(20)).called(1);
      expect(builds, 0, reason: 'a scroll zoom rebuilt the Visualizer');
    });

    testWidgets('a drag moves the camera without a rebuild', (tester) async {
      final harness = await _pumpVisualizer(tester);
      final center = tester.getCenter(find.byType(Visualizer));

      final builds = await _buildsOf(Visualizer, () async {
        final gesture = await tester.startGesture(center);
        await gesture.moveBy(const Offset(40, 0));
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump(_frame);
        await gesture.up();
        await tester.pump(_frame);
      });

      verify(() => harness.camera.orbit(any(), any())).called(greaterThan(0));
      expect(builds, 0, reason: 'a drag rebuilt the Visualizer');
    });
  });

  /// @spec §spec:camera-control — pointer and touch input map to camera
  /// intents by the bindings table
  group('Visualizer gesture bindings', () {
    /// Drag from the Visualizer's center with [kind] and [buttons].
    Future<void> drag(
      WidgetTester tester, {
      PointerDeviceKind kind = PointerDeviceKind.touch,
      int buttons = kPrimaryButton,
    }) async {
      final center = tester.getCenter(find.byType(Visualizer));
      final gesture = await tester.startGesture(
        center,
        kind: kind,
        buttons: buttons,
      );
      await gesture.moveBy(const Offset(40, 0));
      await gesture.moveBy(const Offset(40, 10));
      await tester.pump(_frame);
      await gesture.up();
      await tester.pump(_frame);
    }

    testWidgets('a primary-button drag orbits', (tester) async {
      final harness = await _pumpVisualizer(tester);

      await drag(tester, kind: PointerDeviceKind.mouse);

      verify(() => harness.camera.orbit(any(), any())).called(greaterThan(0));
      verifyNever(() => harness.camera.pan(any(), any()));
    });

    testWidgets('a secondary-button drag pans', (tester) async {
      final harness = await _pumpVisualizer(tester);

      await drag(
        tester,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );

      verify(() => harness.camera.pan(any(), any())).called(greaterThan(0));
      verifyNever(() => harness.camera.orbit(any(), any()));
    });

    testWidgets('a primary-button drag with Shift held pans', (tester) async {
      final harness = await _pumpVisualizer(tester);

      await simulateKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await drag(tester, kind: PointerDeviceKind.mouse);
      await simulateKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      verify(() => harness.camera.pan(any(), any())).called(greaterThan(0));
      verifyNever(() => harness.camera.orbit(any(), any()));
    });

    testWidgets('a two-finger drag pans', (tester) async {
      final harness = await _pumpVisualizer(tester);
      final center = tester.getCenter(find.byType(Visualizer));

      final first = await tester.startGesture(center - const Offset(30, 0));
      final second = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 2,
      );
      for (var step = 0; step < 3; step++) {
        await first.moveBy(const Offset(0, 20));
        await second.moveBy(const Offset(0, 20));
      }
      await tester.pump(_frame);
      await first.up();
      await second.up();
      await tester.pump(_frame);

      verify(() => harness.camera.pan(any(), any())).called(greaterThan(0));
      verifyNever(() => harness.camera.orbit(any(), any()));
    });

    testWidgets('a pinch zooms', (tester) async {
      final harness = await _pumpVisualizer(tester);
      final center = tester.getCenter(find.byType(Visualizer));

      final first = await tester.startGesture(center - const Offset(30, 0));
      final second = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 2,
      );
      for (var step = 0; step < 3; step++) {
        await first.moveBy(const Offset(-20, 0));
        await second.moveBy(const Offset(20, 0));
      }
      await tester.pump(_frame);
      await first.up();
      await second.up();
      await tester.pump(_frame);

      final spreads = verify(
        () => harness.camera.zoom(captureAny()),
      ).captured.cast<double>();
      expect(spreads.fold<double>(1, (total, s) => total * s), greaterThan(1));
    });

    /// @spec §spec:framing-target — the camera follows the target the scene publishes
    testWidgets('each frame films the framing target the scene publishes', (
      tester,
    ) async {
      final harness = await _pumpVisualizer(tester);
      final first = harness.framingTarget;

      await tester.pump(_frame);
      verify(() => harness.camera.frame(first)).called(greaterThan(0));

      final moved = FramingTarget(subject: vm.Vector3(4, 5, 6));
      harness.framingTarget = moved;
      await tester.pump(_frame);

      verify(() => harness.camera.frame(moved)).called(greaterThan(0));
    });

    /// @spec §spec:scene-composition — the toolpath's execution progress
    /// is read each frame, and the spindle arcs move with the frame time
    /// (§spec:tool-activity-glyphs)
    testWidgets('each frame gives the scene its frame values', (tester) async {
      final harness = await _pumpVisualizer(tester);
      clearInteractions(harness.sceneManager);

      await tester.pump(_frame);

      final elapsed = verify(
        () => harness.sceneManager.prepareFrame(captureAny()),
      ).captured.cast<Duration>();
      expect(elapsed, isNotEmpty);
    });

    /// @spec §spec:theming — the viewport overlays draw in the theme in
    /// effect, without a rebuild of the 3D view
    testWidgets('the viewport overlays follow a theme change', (tester) async {
      final harness = VisualizerHarness();
      final visualizer = Visualizer(buildView: harness.buildView);
      Widget app(CncSceneTheme theme) => MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension>[defaultTestWorkbenchTheme],
        ),
        home: harness.wrap(visualizer, theme: theme),
      );
      await tester.pumpWidget(app(harness.theme));
      await tester.pump();
      await tester.pump(_settled);
      final next = MockCncSceneTheme();
      when(() => next.colorOf(any())).thenReturn(const SceneColor(0, 0, 0, 1));

      await tester.pumpWidget(app(next));
      await tester.pump(_frame);

      final overlays = tester.widget<ViewportOverlays>(
        find.byType(ViewportOverlays),
      );
      expect(overlays.theme, same(next));
    });

    /// @spec §spec:camera-lens — the renderer receives the camera's lens
    /// and viewport, and owns neither
    testWidgets("each frame hands the renderer the camera's lens and "
        'viewport', (tester) async {
      const fieldOfView = 1.1;
      final harness = await _pumpVisualizer(tester);
      harness.cameraLens = const Lens(verticalFieldOfView: fieldOfView);
      clearInteractions(harness.backend);

      await tester.pump(_frame);

      final frames = verify(
        () => harness.backend.prepareFrame(captureAny()),
      ).captured.cast<FrameContext>();
      expect(frames, isNotEmpty);
      for (final frame in frames) {
        expect(frame.verticalFovRadians, fieldOfView);
        expect(frame.viewportSize, same(harness.cameraViewport));
      }
    });

    /// @spec §spec:camera-lens — the camera reads the viewport from the 3D
    /// view's layout
    testWidgets('the camera frames only for the laid-out viewport', (
      tester,
    ) async {
      final harness = await _pumpVisualizer(tester);
      final size = tester.getSize(find.byType(Visualizer));

      await tester.pump(_frame);

      // Every viewport the camera heard of is the layout's, the first frame
      // included.
      final sizes = verify(
        () => harness.camera.setViewport(captureAny(), captureAny()),
      ).captured;
      expect(sizes, isNotEmpty);
      expect(sizes, [
        for (var i = 0; i < sizes.length ~/ 2; i++) ...[
          size.width,
          size.height,
        ],
      ]);
    });

    /// @spec §spec:frame-budget — a frame where nothing changed does no new
    /// work
    testWidgets('a resize tells the camera the new viewport, and frames '
        'between tell it nothing', (tester) async {
      const tall = Size(300, 900);
      final harness = await _pumpVisualizer(tester);
      clearInteractions(harness.camera);

      await tester.pump(_frame);
      await tester.pump(_frame);
      verifyNever(() => harness.camera.setViewport(any(), any()));

      await tester.binding.setSurfaceSize(tall);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pump(_frame);

      verify(() => harness.camera.setViewport(tall.width, tall.height));
    });
  });
}
