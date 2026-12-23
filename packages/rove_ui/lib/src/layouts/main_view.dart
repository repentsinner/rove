import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../views/viewport_overlays.dart';
import '../widgets/dro_display.dart';
import '../widgets/feed_hold_overlay.dart';
import '../widgets/gcode_overlay.dart';

/// Distance of the DRO from the top and right edges of the view.
const double _droInset = 8;

/// Main View widget - central content area for visualizer rendering
class MainView extends StatefulWidget {
  final Widget child;

  const MainView({super.key, required this.child});

  @override
  State<MainView> createState() => _MainViewState();
}

class _MainViewState extends State<MainView> {
  /// How far down the DRO reaches, which the navigation cube stays below.
  final _topInset = ViewportTopInset();

  @override
  void dispose() {
    _topInset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // RepaintBoundary isolates the renderer and overlays from sidebar
    // and status bar repaints so those regions do not dirty the GPU layer.
    return ViewportTopInsetScope(inset: _topInset, child: _buildView(context));
  }

  Widget _buildView(BuildContext context) {
    final child = widget.child;
    return RepaintBoundary(
      child: ColoredBox(
        color: context.workbenchTheme.editorBackground,
        child: Stack(
          children: [
            // G-code file overlay on the left edge. It sits its fixed window
            // at the bottom of this space. Its own repaint boundary keeps an
            // active-line change from repainting the DRO and the floating
            // controls.
            const Positioned(
              top: 8,
              left: 8,
              bottom: 8,
              child: RepaintBoundary(child: GCodeOverlay()),
            ),

            // Main visualizer content (transparent background composites over G-code)
            ClipRect(child: child),

            // DRO positioned at top right with frosted-glass backdrop.
            // BackdropFilter dims/blurs 3D content that passes beneath the DRO
            // while remaining transparent over flat background.
            Positioned(
              top: _droInset,
              right: _droInset,
              // The DRO is empty while disconnected, which leaves the top
              // of the view clear.
              child: ViewportTopInsetReporter(
                inset: _topInset,
                top: _droInset,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: context.workbenchTheme.panelBorderOrTransparent
                          .withValues(alpha: 0.3),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: BackdropFilter(
                      filter: ImageFilter.compose(
                        outer: ImageFilter.blur(
                          sigmaX: viewportBackdropBlurSigma,
                          sigmaY: viewportBackdropBlurSigma,
                        ),
                        inner: ColorFilter.mode(
                          context.workbenchTheme.editorBackground.withValues(
                            alpha: 0.65,
                          ),
                          BlendMode.srcOver,
                        ),
                      ),
                      // The DRO repaints at the status-report rate; its own
                      // boundary keeps those repaints off the overlay and the
                      // floating controls.
                      child: const RepaintBoundary(child: DRODisplay()),
                    ),
                  ),
                ),
              ),
            ),

            // Feed hold / resume overlay at bottom right. A DRO tick
            // relayouts the stack, which repaints this view's root
            // boundary; the controls' own boundary keeps them out of it.
            const Positioned(
              bottom: 16,
              right: 16,
              child: RepaintBoundary(child: FeedHoldOverlay()),
            ),
          ],
        ),
      ),
    );
  }
}
