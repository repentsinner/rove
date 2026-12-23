import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart' as domain;
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show JogDirection;
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/semantic_button_style.dart';

/// Formats a distance value for display, omitting the decimal when integral.
String formatDistance(double distance) {
  final intValue = distance.toInt();

  return distance == intValue ? intValue.toString() : distance.toString();
}

/// Shared [FilledButton] style for the XY / Z direction pad. The direction
/// pad is an **attended-motion** action (§spec:action-button-semantic-roles) — it moves the machine but
/// stays within the ~5 s tracking window — so it delegates its fill,
/// foreground, and border to [semanticButtonStyle] with
/// [ButtonRole.attendedMotion]; only the pad-specific sizing is layered on
/// top. The 4px corner shape and flat (elevation 0) rendering come from the
/// chrome's `FilledButtonTheme` (§spec:workbench-chrome-vscode-button). The pad passes zero [padding] and
/// is forced square by its enclosing `SizedBox`, so the minimum height is a
/// no-op there. The press-and-hold behaviour lives in the surrounding
/// [Listener], not the button widget.
///
/// The single-select jog *selectors* (mode toggle, distance ladders,
/// percent) are [SegmentedButton]s themed by the chrome (§spec:jogging); only the
/// direction pad — momentary actions, never a selection — uses this
/// style, so it no longer carries a `selected` branch.
ButtonStyle jogButtonStyle(
  BuildContext context, {
  EdgeInsetsGeometry padding = EdgeInsets.zero,
}) {
  return semanticButtonStyle(context, ButtonRole.attendedMotion).copyWith(
    minimumSize: const WidgetStatePropertyAll(
      Size(0, WorkbenchLayoutConstants.buttonHeight),
    ),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: WidgetStatePropertyAll(padding),
  );
}

/// Direction button that dispatches discrete or hold-jog events based
/// on the active [JogMode].
///
/// @spec §spec:jogging
/// - Step mode: tap emits [JoggingDiscreteRequested] with the signed
///   [distanceMm]. The BLoC resolves the per-axis feed rate from
///   `$110`/`$111`/`$112` at dispatch.
/// - Continuous mode: pointer-down emits [HoldJogStarted] with the
///   selected `percent`; pointer-up / pointer-cancel (including
///   drag-off while held) emits [JoggingStopRequested]. The
///   [HoldJogUseCase] computes the envelope-edge distance and
///   dispatches a single `$J=`; release sends `0x85`. Motion is
///   bounded by the dispatched distance, not by reflex.
///
/// The button reports the pointer to the bloc, which owns the jog. A button
/// that leaves the tree or leaves continuous mode while it holds reports
/// the release, because no pointer-up can reach it and the jog would run on
/// to the envelope edge. A button the shell hides while it holds reports
/// the release too.
class JogDirectionButton extends StatefulWidget {
  final bool canJog;
  final JogMode mode;
  final domain.Axis axis;

  /// Signed distance (mm) for [JogMode.discrete]. Sign encodes
  /// direction; magnitude is the selected step.
  final double distanceMm;

  /// Continuous-mode rate fraction in `(0.0, 1.0]`. Resolved against
  /// `$11x` for [axis] at dispatch.
  final double percent;

  final Widget child;
  final String? tooltip;
  final ButtonStyle? style;

  const JogDirectionButton({
    super.key,
    required this.canJog,
    required this.mode,
    required this.axis,
    required this.distanceMm,
    required this.percent,
    required this.child,
    this.tooltip,
    this.style,
  });

  @override
  State<JogDirectionButton> createState() => _JogDirectionButtonState();
}

class _JogDirectionButtonState extends State<JogDirectionButton> {
  /// The bloc the pointer is reported to, captured once so [dispose] can
  /// report a release without an ancestor lookup on a deactivated element.
  late final JoggingBloc _jogging;

  /// True between `HoldJogStarted` dispatch and the matching
  /// `JoggingStopRequested`. Drives whether the button renders as
  /// "actively driving" vs. "disabled by canJog".
  bool _holding = false;

  /// True between `pointer-down` on this button and the final
  /// `pointer-up` / `pointer-cancel`, regardless of whether a jog is
  /// currently dispatching. When true but `_holding` is false, the
  /// gesture has been consumed (drag-off cancelled) and the button
  /// should look disabled until the user releases — otherwise the
  /// button would appear ready to re-press, but the captured pointer
  /// stream would ignore it.
  bool _gestureInFlight = false;

  /// GlobalKey on the underlying button so pointer-move events can be
  /// hit-tested against its bounds for drag-off cancel.
  final GlobalKey _buttonKey = GlobalKey();

  JogDirection get _direction =>
      widget.distanceMm >= 0 ? JogDirection.positive : JogDirection.negative;

  @override
  void initState() {
    super.initState();
    _jogging = context.read<JoggingBloc>();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The shell hides a side bar and an inactive activity by taking them
    // offstage with their tickers off, and keeps their state. A button
    // hidden that way still gets its pointer-up, so a hold would drive the
    // machine from a control the operator cannot see until then.
    //
    // This depends on the shell pairing `Offstage` with a disabled
    // `TickerMode`. A shell that hides content another way needs its own
    // signal here. The pointer is still down, so `_gestureInFlight` stays
    // set and the button renders spent until the pointer-up clears it.
    if (!TickerMode.valuesOf(context).enabled) _reportRelease();
  }

  @override
  void didUpdateWidget(JogDirectionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Outside continuous mode the build has no Listener, so the release of
    // a hold in progress never arrives. Report it here.
    if (widget.mode != JogMode.continuous) {
      _reportRelease();
      _gestureInFlight = false;
    }
  }

  @override
  void dispose() {
    _reportRelease();
    super.dispose();
  }

  /// Reports the release of a hold in progress, if there is one. The bloc
  /// outlives the button except at app teardown, when there is no link
  /// left to stop a jog on.
  void _reportRelease() {
    if (!_holding) return;
    _holding = false;
    if (!_jogging.isClosed) _jogging.add(const JoggingStopRequested());
  }

  void _startHold() {
    if (_holding || !widget.canJog) return;
    setState(() {
      _holding = true;
      _gestureInFlight = true;
    });
    _jogging.add(
      HoldJogStarted(
        axis: widget.axis,
        direction: _direction,
        percent: widget.percent,
      ),
    );
  }

  void _stopHold() {
    if (!_holding) return;
    if (mounted) {
      setState(_reportRelease);
    } else {
      _reportRelease();
    }
  }

  /// Fires on every pointer-up / pointer-cancel reaching this
  /// Listener. Ends any active hold and marks the gesture as no longer
  /// in flight, restoring the button to normal enabled state.
  void _onPointerEnd() {
    _stopHold();
    if (mounted) {
      setState(() => _gestureInFlight = false);
    } else {
      _gestureInFlight = false;
    }
  }

  /// Hit-test [event.position] against the button's bounds. When the
  /// pointer leaves the button while held, treat as a release.
  ///
  /// @spec §spec:jogging — "On release — pointer-up, pointer-cancel, or
  /// leaving the button bounds while held — the system sends `0x85`
  /// to cancel."
  void _onPointerMove(PointerMoveEvent event) {
    if (!_holding) return;
    final renderBox =
        _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final localPosition = renderBox.globalToLocal(event.position);
    final size = renderBox.size;
    final inBounds =
        localPosition.dx >= 0 &&
        localPosition.dy >= 0 &&
        localPosition.dx <= size.width &&
        localPosition.dy <= size.height;
    if (!inBounds) {
      _stopHold();
    }
  }

  void _fireDiscrete() {
    if (!widget.canJog) return;
    // BLoC resolves the dispatch feed rate from $11x for the
    // commanded axis. See JoggingBloc._onDiscreteRequested.
    _jogging.add(
      JoggingDiscreteRequested(
        axis: widget.axis,
        distance: Distance.mm(widget.distanceMm),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget button;
    if (widget.mode == JogMode.continuous) {
      // Three states matter for enabled rendering:
      //   - _holding: this button is actively driving a jog. Keep it
      //     visually enabled even though canJog went false.
      //   - _gestureInFlight && !_holding: gesture was consumed by a
      //     drag-off cancel but the user hasn't released. Render
      //     disabled so the user sees the gesture is spent.
      //   - otherwise: defer to canJog.
      final consumed = _gestureInFlight && !_holding;
      final buttonEnabled = !consumed && (widget.canJog || _holding);

      // Listener sits outside the button so pointer-up, pointer-cancel,
      // and pointer-move-out-of-bounds still fire when the press leaves
      // the button. pointer-up/cancel are intentionally NOT gated on
      // canJog: the firmware drops canJog mid-hold and a null callback
      // would leave the machine running to the envelope edge with no
      // user-initiated cancel. _stopHold is a no-op when nothing is held.
      // The hold behaviour is the Listener's; the button is just a
      // FilledButton, same as the rest of the app.
      button = MouseRegion(
        cursor: consumed
            ? SystemMouseCursors.forbidden
            : SystemMouseCursors.basic,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: widget.canJog ? (_) => _startHold() : null,
          onPointerMove: _onPointerMove,
          onPointerUp: (_) => _onPointerEnd(),
          onPointerCancel: (_) => _onPointerEnd(),
          child: FilledButton(
            key: _buttonKey,
            onPressed: buttonEnabled ? () {} : null,
            style: widget.style,
            child: widget.child,
          ),
        ),
      );
    } else {
      button = FilledButton(
        onPressed: widget.canJog ? _fireDiscrete : null,
        style: widget.style,
        child: widget.child,
      );
    }

    final tooltip = widget.tooltip;
    if (tooltip != null) {
      button = Tooltip(message: tooltip, child: button);
    }
    return button;
  }
}
