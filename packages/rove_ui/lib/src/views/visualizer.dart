import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:workbench_shell/workbench_shell.dart';

import 'viewport_overlays.dart';

final _log = Logger('Visualizer');

/// Visualizer View - 3D visualization and interaction with CNC machine data
///
/// Shows the view [buildView] supplies. The [CncSceneRendererBackend] from
/// DI drives its frames, and CameraDirectorService controls its camera.
class Visualizer extends StatefulWidget {
  const Visualizer({required this.buildView, super.key});

  /// Builds the bound renderer's view. The composition root supplies it
  /// from the same implementation it binds as [CncSceneRendererBackend].
  final ValueGetter<Widget> buildView;

  @override
  State<Visualizer> createState() => _VisualizerState();
}

class _VisualizerState extends State<Visualizer> {
  Ticker? _ticker;
  bool _renderersInitialized = false;

  /// Whether the Thermion texture has settled and content is visible.
  /// Widget-mode backends need a settling period after initialization
  /// (texture allocation + first frame render) before hiding the spinner.
  bool _thermionContentVisible = false;

  /// Settling delay for widget-mode backends to cover texture allocation,
  /// debounce (100ms in ThermionWidgetInternal), and first frame render.
  static const _thermionTextureSettlingDuration = Duration(milliseconds: 500);

  // Camera control system and scene management
  // ignore: avoid-late-keyword
  late CameraDirectorService _cameraDirectorService;
  // ignore: avoid-late-keyword
  late SceneManager _sceneManager;

  /// The buttons held when the latest pointer went down, which choose
  /// between orbit and pan for a one-pointer drag.
  int _dragButtons = kPrimaryButton;

  /// The pinch scale of the latest gesture update, so each update zooms by
  /// its own spread.
  double _lastScale = 1.0;

  /// Read once in [initState]: the ticker records an event every frame and
  /// would otherwise walk the tree for the bloc each time.
  // ignore: avoid-late-keyword
  late PerformanceMonitoringBloc _performanceMonitoring;

  // Renderer backend
  // ignore: avoid-late-keyword
  late CncSceneRendererBackend _backend;

  /// Camera of the latest frame, which the viewport overlays paint from.
  final _viewCamera = ValueNotifier<ViewCamera?>(null);

  /// The operator's side, which the navigation cube's Front faces.
  final _operatorFront = ValueNotifier<SignedAxis>(MachineFront.standard.axis);

  @override
  void initState() {
    super.initState();
    _cameraDirectorService = context.read<CameraDirectorService>();
    _sceneManager = context.read<SceneManager>();

    _performanceMonitoring = context.read<PerformanceMonitoringBloc>();

    // Register visualizer source with performance monitoring
    _performanceMonitoring.registerSource(const VisualizerSource());

    _initializeRenderer();
  }

  Future<void> _initializeRenderer() async {
    _backend = context.read<CncSceneRendererBackend>();

    _log.info('Initializing Thermion backend...');

    final initStopwatch = Stopwatch()..start();
    final success = await _backend.initialize();
    initStopwatch.stop();

    _log.info(
      'Backend initialized in ${initStopwatch.elapsedMilliseconds}ms '
      '(success: $success)',
    );

    if (success) {
      // Register backend with SceneManager — replays the theme, then all
      // cached categories
      _sceneManager.registerBackend(_backend);
      _log.fine('Backend registered with SceneManager');
    }

    if (!mounted) return;
    setState(() {
      _renderersInitialized = true;
    });

    // Allow a settling period for texture allocation and first frame render
    // before hiding the spinner overlay.
    _log.fine(
      'Thermion content settling timer started '
      '(${_thermionTextureSettlingDuration.inMilliseconds}ms)',
    );
    Future.delayed(_thermionTextureSettlingDuration, () {
      if (mounted) {
        setState(() {
          _thermionContentVisible = true;
        });
        _log.fine('Thermion content visible');
      }
    });

    _ticker = Ticker((elapsed) {
      final camera = _cameraDirectorService;
      // The camera follows the framing target the scene publishes, read
      // each frame so it is current whichever fact moved it last.
      final sceneManager = _sceneManager;
      final cameraPose = camera.frame(sceneManager.framingTarget);

      _backend.setCameraState(
        position: cameraPose.eye,
        target: cameraPose.target,
      );

      // The scene gives the toolpath its execution progress, read each
      // frame so it is current whichever fact moved it last. Then the
      // backend prepares the frame (billboard placement, material params)
      // through the camera's lens onto the viewport the camera framed for,
      // so framing and screen-space sizing read one lens
      // (§spec:camera-lens).
      sceneManager.prepareFrame(elapsed);
      _backend.prepareFrame(
        FrameContext(
          viewportSize: camera.viewport,
          devicePixelRatio: _devicePixelRatio,
          verticalFovRadians: camera.lens.verticalFieldOfView,
        ),
      );

      // The overlays turn and measure with the camera the frame drew with.
      _viewCamera.value = _backend.viewCamera;
      _operatorFront.value = sceneManager.machineFront.axis;

      // Record visualizer performance event
      _performanceMonitoring.recordEvent(const VisualizerSource());
    });
    // The 3D view lays out in the frame the setState above schedules, and
    // its layout tells the camera the viewport. Starting after that frame
    // means the first pose frames for the view's real size.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _log.fine('Starting render ticker');
      unawaited(_ticker?.start());
    });
  }

  /// The display's device pixel ratio, which the renderer scales its lines
  /// by. The view's build reads it.
  double _devicePixelRatio = 1.0;

  @override
  void dispose() {
    _ticker?.dispose();
    _viewCamera.dispose();
    _operatorFront.dispose();
    if (_renderersInitialized) {
      _backend.dispose();
    }
    super.dispose();
  }

  Widget _buildRendererWidget() {
    if (!_renderersInitialized) {
      final colors = context.workbenchTheme;
      return ColoredBox(
        color: colors.editorBackground,
        child: Center(
          child: CircularProgressIndicator(color: colors.focusBorder),
        ),
      );
    }

    // Mount the Thermion widget immediately so texture allocation begins,
    // but keep a spinner overlay until the settling period completes.
    // This avoids the black rectangle flash between spinner and content.
    //
    // Builder captures the device pixel ratio the renderer scales its lines
    // by. LayoutBuilder hands the camera the view's logical size, which the
    // camera frames for and each frame hands the renderer
    // (§spec:camera-lens). It runs only when the layout changes, so a
    // steady frame passes the camera's viewport along unchanged.
    return Builder(
      builder: (context) {
        _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

        return LayoutBuilder(
          builder: (context, constraints) {
            _cameraDirectorService.setViewport(
              constraints.maxWidth,
              constraints.maxHeight,
            );

            return Stack(
              children: [
                widget.buildView(),
                ViewportOverlays(
                  view: _viewCamera,
                  front: _operatorFront,
                  // Watched, so a theme change redraws the overlays
                  // without rebuilding the 3D view.
                  theme: context.watch<CncSceneTheme>(),
                  topInset: ViewportTopInsetScope.maybeOf(context),
                ),
                if (!_thermionContentVisible)
                  ColoredBox(
                    color: context.workbenchTheme.editorBackground,
                    child: Center(
                      child: CircularProgressIndicator(
                        color: context.workbenchTheme.focusBorder,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Gestures move the camera and nothing else: the ticker reads the camera
    // every frame and records performance, so no gesture rebuilds this
    // widget (§spec:widget-rebuild-scope).
    return Listener(
      onPointerDown: (event) => _dragButtons = event.buttons,
      // Scroll zooms.
      onPointerSignal: (event) {
        if (event case PointerScrollEvent(:final scrollDelta)) {
          _cameraDirectorService.scroll(scrollDelta.dy);
        }
      },
      // One scale gesture carries drags, two-finger drags and pinches, from
      // touch and from a trackpad alike.
      child: GestureDetector(
        onScaleStart: (_) => _lastScale = 1.0,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: (_) => _lastScale = 1.0,
        child: SizedBox.expand(child: _buildRendererWidget()),
      ),
    );
  }

  /// Map a gesture update to camera intents by the bindings table
  /// (§spec:camera-control): two pointers pan and pinch-zoom; one pointer
  /// pans with the secondary button or with Shift held, and orbits
  /// otherwise.
  void _onScaleUpdate(ScaleUpdateDetails details) {
    final camera = _cameraDirectorService;
    final delta = details.focalPointDelta;
    if (details.pointerCount > 1) {
      final spread = details.scale / _lastScale;
      _lastScale = details.scale;
      if (spread != 1) camera.zoom(spread);
      if (delta != Offset.zero) camera.pan(delta.dx, delta.dy);

      return;
    }
    if (delta == Offset.zero) return;
    final pans =
        _dragButtons & kSecondaryMouseButton != 0 ||
        HardwareKeyboard.instance.isShiftPressed;
    if (pans) {
      camera.pan(delta.dx, delta.dy);
    } else {
      camera.orbit(delta.dx, delta.dy);
    }
  }
}
