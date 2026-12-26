import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_scroll_kit/sticky_hierarchical_scroll.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../../theming/layout_constants.dart';
import 'pinned_status_region.dart';

/// The text styles the Status panel's shared columns are measured in, as a
/// `Text` resolves them.
typedef ColumnTextStyles = ({
  TextStyle key,
  TextStyle value,
  TextStyle direction,
});

/// Memoizes the Status panel's shared column widths across rebuilds
/// (§spec:memoized-derivations).
///
/// Laying every row out with [TextPainter] each rebuild dominates the cost
/// during continuous jog (~27 ms/frame at ~538 rows, capping the panel at
/// ~36 Hz), so the widths are held with the key they were measured from and
/// measured again only when the key changes.
///
/// The key names every input the measurement reads. The value and
/// direction columns are editor-derived monospace
/// (§spec:editor-derived-surfaces), so their width follows from the
/// longest string's character count, and the value digits that churn every
/// status tick without changing length keep the key. The key column renders
/// the label font, which need not be monospace, so its strings themselves
/// are the key: a relabel to another string of the same length measures
/// again. The text scaler and the styles the columns are measured in are
/// part of the key, so a theme or font change measures again.
class MonospaceColumnWidthCache {
  List<String>? _keyTexts;
  (int, int, TextScaler, ColumnTextStyles)? _signature;
  ({double key, double value, double direction})? _widths;

  /// Returns the cached widths when every key component matches; otherwise
  /// invokes [measure] (the expensive [TextPainter] pass) once and caches
  /// its result.
  ({double key, double value, double direction}) resolve({
    required List<String> keyTexts,
    required int maxValueChars,
    required int maxDirectionChars,
    required TextScaler textScaler,
    required ColumnTextStyles styles,
    required ({double key, double value, double direction}) Function() measure,
  }) {
    final signature = (maxValueChars, maxDirectionChars, textScaler, styles);
    final cached = _widths;
    if (cached != null &&
        signature == _signature &&
        listEquals(keyTexts, _keyTexts)) {
      return cached;
    }
    _signature = signature;
    _keyTexts = List.unmodifiable(keyTexts);
    return _widths = measure();
  }
}

/// A widget that displays all machine state information in a hierarchical tree format
/// Now with sticky scroll functionality inspired by VSCode
class HierarchicalMachineStateView extends StatefulWidget {
  /// The panel's focus lifecycle. The Pins & Signals rows poll the live
  /// signal layer only while the panel is focused, keeping introspection
  /// off the hot path (§spec:live-introspection). Null in contexts with no
  /// panel host (polling then runs whenever connected).
  final PanelLifecycle? lifecycle;

  const HierarchicalMachineStateView({super.key, this.lifecycle});

  @override
  State<HierarchicalMachineStateView> createState() =>
      _HierarchicalMachineStateViewState();
}

class _HierarchicalMachineStateViewState
    extends State<HierarchicalMachineStateView> {
  /// Memoizes the shared column widths so a jog frame skips the per-row
  /// [TextPainter] pass (see [MonospaceColumnWidthCache]).
  final MonospaceColumnWidthCache _columnWidths = MonospaceColumnWidthCache();

  /// The panel's view model, captured once so [dispose] can hide the view
  /// without an (unsafe) ancestor lookup on a deactivated element.
  late final MachineStatePanelCubit _panel;

  /// The Status rows the last build rendered. A state whose rows are this
  /// same list has nothing new to show.
  List<HierarchicalItem>? _builtItems;

  @override
  void initState() {
    super.initState();
    _panel = context.read<MachineStatePanelCubit>();
    widget.lifecycle?.isFocused.addListener(_onFocusChanged);
    _applyVisibility();
  }

  @override
  void didUpdateWidget(HierarchicalMachineStateView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lifecycle != widget.lifecycle) {
      oldWidget.lifecycle?.isFocused.removeListener(_onFocusChanged);
      widget.lifecycle?.isFocused.addListener(_onFocusChanged);
      _applyVisibility();
    }
  }

  @override
  void dispose() {
    widget.lifecycle?.isFocused.removeListener(_onFocusChanged);
    // Leave the view model idle when the panel leaves the tree.
    _panel.setStatusVisible(false);
    super.dispose();
  }

  bool get _panelFocused => widget.lifecycle?.isFocused.value ?? true;

  /// Push the panel's focus down to the view model, which builds the Status
  /// tree and polls the live signal layer only while the panel is focused —
  /// off any other tab it drops to zero traffic (§spec:live-introspection).
  /// Does not rebuild; the build itself is gated on focus.
  void _applyVisibility() {
    _panel.setStatusVisible(_panelFocused);
  }

  /// Focus changed: re-apply the gate, and rebuild a refocused panel whose
  /// rows changed while it was hidden. The build reads the cubit's current
  /// state, so a refocused panel shows what the cubit holds at that moment.
  void _onFocusChanged() {
    _applyVisibility();
    if (mounted && _panelFocused && !_isBuilt(_panel.state)) {
      setState(() {});
    }
  }

  /// Whether the last build rendered [state]'s rows.
  bool _isBuilt(MachineStatePanelState state) =>
      identical(state.statusItems, _builtItems);

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    final styles = MachineStateTextStyles(ct);
    return BlocBuilder<MachineStatePanelCubit, MachineStatePanelState>(
      // The panel is kept alive off-tab (AutomaticKeepAliveClientMixin +
      // Visibility(maintainState: true)), so its view-model keeps emitting at
      // status rate even when hidden. Gate the rebuild on focus so an
      // unfocused panel does no layout work, and on new rows, since the
      // Status tree is all the panel renders from this state
      // (§spec:widget-rebuild-scope).
      buildWhen: (_, next) => _panelFocused && !_isBuilt(next),
      // The builder's state argument is the one the gate last let through.
      // An emit that arrived while the panel was hidden is not in it, so
      // the rebuild on refocus reads the cubit, which owns the panel state
      // (§spec:derived-state).
      builder: (context, _) {
        final items = _builtItems = _panel.state.statusItems;

        // Editor (monospace) typography is applied panel-wide by the
        // host (BottomPanelTabIds.mono in vscode_layout), so section /
        // label / value text inherits the family here — no per-panel
        // wrapper. The Pins & Signals rows are appended to this same
        // list, so the whole Status column scrolls together.
        return Padding(
          padding: const EdgeInsets.all(
            WorkbenchLayoutConstants.spacingSize160,
          ),
          // A Builder scopes the pinned-items watch below to this
          // subtree, so a pin change rebuilds only the rows.
          child: Builder(
            builder: (context) {
              final pinnedRows = resolvePinnedRows(
                context.watch<PinnedStatusItemsCubit>().state.pinnedKeys,
                items,
              );
              // Shared column geometry, measured from rendered width (not
              // a monospace char count, which under-measures the wider
              // label/value fonts and clips long keys). The key column
              // pads to the longest key across both sections so values
              // align across sections. The value and direction columns
              // are sized only over annotated (pin) rows, so a wide value
              // elsewhere in the tree does not balloon the gap before the
              // annotation. Type is the trailing column — no fixed width.
              //
              // The expensive [TextPainter] pass is gated behind a cheap
              // length signature ([MonospaceColumnWidthCache]): a jog
              // frame, whose value digits churn but keep their length,
              // reuses the cached widths instead of re-measuring.
              final keyTexts = [
                // Every non-section row renders a key, including
                // identity-only pins (no value), so measure them all.
                for (final i in items)
                  if (!i.isSection) '${'  ' * i.level}${i.title}',
                for (final r in pinnedRows) r.label,
              ];
              final valueTexts = [
                for (final i in items)
                  if (i.annotation != null) i.value ?? '',
                for (final r in pinnedRows)
                  if (r.annotation != null) r.value,
              ];
              final directionTexts = [
                for (final i in items)
                  if (i.annotation case final a?) a.direction,
                for (final r in pinnedRows)
                  if (r.annotation case final a?) a.direction,
              ];
              final columnStyles = (
                key: _resolvedStyle(context, styles.label),
                value: _resolvedStyle(context, styles.value),
                direction: _resolvedStyle(context, styles.annotation),
              );
              final textScaler = MediaQuery.textScalerOf(context);
              final resolved = _columnWidths.resolve(
                keyTexts: keyTexts,
                maxValueChars: _maxChars(valueTexts),
                maxDirectionChars: _maxChars(directionTexts),
                textScaler: textScaler,
                styles: columnStyles,
                measure: () => (
                  key: _maxTextWidth(keyTexts, columnStyles.key, textScaler),
                  value: _maxTextWidth(
                    valueTexts,
                    columnStyles.value,
                    textScaler,
                  ),
                  direction: _maxTextWidth(
                    directionTexts,
                    columnStyles.direction,
                    textScaler,
                  ),
                ),
              );
              final keyColWidth = resolved.key;
              final columns = (
                value: resolved.value,
                direction: resolved.direction,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PinnedStatusRegion(
                    items: items,
                    styles: styles,
                    keyColumnWidth: keyColWidth,
                    columns: columns,
                  ),
                  Expanded(
                    child: StickyHierarchicalScrollView<HierarchicalItem>(
                      items: items,
                      getLevel: (item) => item.level,
                      isSection: (item) => item.isSection,
                      itemExtent: RoveLayoutConstants.panelItemExtent,
                      itemBuilder: (context, item, index) =>
                          _buildHierarchicalItem(
                            styles,
                            item,
                            pinKeyFor(items, index),
                            keyColWidth,
                            columns,
                          ),
                      config: StickyScrollConfig<HierarchicalItem>(
                        maxStickyHeaders: 4,
                        stickyDecoration: BoxDecoration(
                          color: ct.sideBarBackground,
                        ),
                        stickyHeaderBuilder: (context, candidate) {
                          final indent = ' ' * (candidate.level * 2);
                          // Match the leaf rows' leading affordance zone
                          // so headers and keys share a left edge.
                          return Row(
                            children: [
                              const SizedBox(
                                width: RoveLayoutConstants.rowLeadingZone,
                              ),
                              Expanded(
                                child: Text(
                                  '$indent${candidate.data.title}',
                                  style: styles.section,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  /// Longest character count among [texts], or zero for an empty set. The
  /// cheap O(n) length scan that feeds [MonospaceColumnWidthCache] — no
  /// [TextPainter].
  int _maxChars(Iterable<String> texts) {
    var max = 0;
    for (final text in texts) {
      if (text.length > max) max = text.length;
    }
    return max;
  }

  /// Resolves [style] exactly as a `Text` will, merging the ancestor
  /// `DefaultTextStyle` (the panel's monospace blanket), so a style that
  /// inherits its font family (the label) is measured in the font it
  /// renders in, not a narrower default.
  TextStyle _resolvedStyle(BuildContext context, TextStyle style) =>
      style.inherit ? DefaultTextStyle.of(context).style.merge(style) : style;

  /// Widest rendered width (pixels) of [texts] in the resolved [style] at
  /// [scaler], plus one space of slack, used to size a shared column so its
  /// content never truncates. The space of slack absorbs sub-pixel rounding
  /// that would otherwise clip an exact-fit string (e.g. `unknown`). Zero
  /// for an empty set.
  double _maxTextWidth(
    Iterable<String> texts,
    TextStyle style,
    TextScaler scaler,
  ) {
    double width(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      return painter.width;
    }

    var max = 0.0;
    for (final text in texts) {
      final w = width(text);
      if (w > max) max = w;
    }
    return max == 0 ? 0 : max + width(' ');
  }

  /// Build a single hierarchical item. Leaves render as
  /// `[affordance gutter] key (padded column) value`; the pin reveals in the
  /// left gutter on hover ([pinKey] is null only for sections).
  Widget _buildHierarchicalItem(
    MachineStateTextStyles styles,
    HierarchicalItem item,
    PinnedItemKey? pinKey,
    double keyColumnWidth,
    ({double value, double direction}) columns,
  ) {
    final indent = '  ' * item.level;

    if (item.isSection) {
      return Row(
        children: [
          const SizedBox(width: RoveLayoutConstants.rowLeadingZone),
          Expanded(
            child: Text(
              '$indent${item.title}',
              style: styles.section,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    // Key fills a shared fixed column (left-aligned); the trailing Expanded
    // holds the value and, for a pin row, the direction/type annotation in
    // aligned columns after it. The annotation is full-opacity only on the
    // hovered row, so [hovered] is threaded in from the hover wrapper.
    Widget content(bool hovered) => Row(
      children: [
        SizedBox(
          width: keyColumnWidth,
          child: Text(
            '$indent${item.title}',
            style: styles.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: RoveLayoutConstants.valueColumnGap),
        Expanded(
          child: MachineStateLeafTrailing(
            value: item.value ?? '',
            annotation: item.annotation,
            styles: styles,
            valueWidth: columns.value,
            directionWidth: columns.direction,
            dimmed: !hovered,
            overdue: item.isOverdue,
          ),
        ),
      ],
    );

    if (pinKey == null) {
      return Row(
        children: [
          const SizedBox(width: RoveLayoutConstants.rowLeadingZone),
          Expanded(child: content(false)),
        ],
      );
    }
    return _HoverPinRow(pinKey: pinKey, builder: content);
  }
}

/// A leaf row that reveals a pin icon in the left gutter on hover; clicking it
/// pins the row (§spec:pinned-status-items). The hover highlight spans the full
/// row. The leftmost (drag-reserved) slot is empty here — it keeps the keys
/// aligned with the pinned region's drag+unpin pair. When already pinned the
/// filled-pin icon stays visible so the operator sees its state in both views.
class _HoverPinRow extends StatefulWidget {
  final PinnedItemKey pinKey;

  /// Builds the row content, told whether the row is hovered so the trailing
  /// annotation can render full-opacity only on the active row.
  final Widget Function(bool hovered) builder;

  const _HoverPinRow({required this.pinKey, required this.builder});

  @override
  State<_HoverPinRow> createState() => _HoverPinRowState();
}

class _HoverPinRowState extends State<_HoverPinRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    return BlocBuilder<PinnedStatusItemsCubit, PinnedStatusItemsState>(
      buildWhen: (a, b) =>
          a.pinnedKeys.contains(widget.pinKey) !=
          b.pinnedKeys.contains(widget.pinKey),
      builder: (context, state) {
        final pinned = state.pinnedKeys.contains(widget.pinKey);
        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: ColoredBox(
            color: _hovered ? ct.listHoverBackground : const Color(0x00000000),
            child: Row(
              children: [
                // Drag-reserved slot (empty in the tree) — aligns keys with the
                // pinned region, whose left gutter holds drag + unpin.
                const SizedBox(width: RoveLayoutConstants.rowAffordanceSlot),
                SizedBox(
                  width: RoveLayoutConstants.rowAffordanceSlot,
                  child: (_hovered || pinned)
                      ? IconButton(
                          tooltip: pinned ? 'Unpin' : 'Pin',
                          iconSize: RoveLayoutConstants.panelFontSize,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          color: ct.descriptionForeground,
                          icon: Icon(
                            pinned ? Icons.push_pin : Icons.push_pin_outlined,
                          ),
                          onPressed: () {
                            final cubit = context
                                .read<PinnedStatusItemsCubit>();
                            pinned
                                ? cubit.unpin(widget.pinKey)
                                : cubit.pin(widget.pinKey);
                          },
                        )
                      : null,
                ),
                Expanded(child: widget.builder(_hovered)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Typography roles for the Machine State panel, resolved from the
/// chrome [WorkbenchTheme] tokens — no hardcoded colours or sizes.
///
/// Re-establishes the label→value→header hierarchy the flat
/// w500/w600-on-`foreground` styling had collapsed. Modelled on the
/// DRO (`dro_display.dart`), which pairs weight (w400–w600) with
/// `foreground`/`descriptionForeground` so the eye reads a table:
///
/// - [section] — heaviest (w700) on bright `foreground`; reads as a
///   header, distinct from values below it.
/// - [label] — lightest (w400) on dimmer `descriptionForeground`; the
///   leaf key recedes.
/// - [value] — heavier (w600) on bright `foreground`; the leaf value
///   stands out against its label.
/// - [annotation] — subdued (w400 on dimmer `descriptionForeground`); the
///   decoded type/direction trailing a Pins & Signals value
///   (§spec:live-introspection), recessive so it does not compete with
///   the value.
///
/// All carry the rove panel line metrics
/// ([RovePanelTextStyle.withPanelMetrics]).
@immutable
class MachineStateTextStyles {
  final TextStyle section;
  final TextStyle label;
  final TextStyle value;
  final TextStyle annotation;

  MachineStateTextStyles(WorkbenchTheme ct)
    : section = ct.labelText.withPanelMetrics().copyWith(
        fontWeight: FontWeight.w700,
        color: ct.foreground,
      ),
      label = ct.labelText.withPanelMetrics().copyWith(
        fontWeight: FontWeight.w400,
        color: ct.descriptionForeground,
      ),
      value = ct.valueText.withPanelMetrics().copyWith(
        fontWeight: FontWeight.w600,
        color: ct.foreground,
      ),
      annotation = ct.valueText.withPanelMetrics().copyWith(
        fontWeight: FontWeight.w400,
        color: ct.descriptionForeground,
      );
}

/// A leaf row's trailing content — the value, plus the decoded
/// direction/type annotation when present (§spec:live-introspection). Shared
/// by the tree rows and the pinned region so both lay out identically.
///
/// Must occupy a bounded slot (the row's trailing `Expanded`). Every row's
/// value is left-aligned at the same offset (the parent's key column is a
/// shared width), so values line up across all sections. A row with no
/// annotation (a curated coordinate / safety / performance row) renders the
/// value alone. A Pins & Signals row reserves a fixed [valueWidth] column
/// (measured across the pin rows) so the direction column starts at a
/// constant offset; direction fills a fixed [directionWidth]; type is the
/// trailing column and fills the rest. The two gaps (value→direction,
/// direction→type) are equal.
///
/// The direction/type annotation is half-opacity by default and full when
/// [dimmed] is false (the hovered row), so the active row's metadata reads
/// clearly while the rest recedes. The value fades only when [overdue].
class MachineStateLeafTrailing extends StatelessWidget {
  final String value;
  final ({String direction, String type})? annotation;
  final MachineStateTextStyles styles;
  final double valueWidth;
  final double directionWidth;
  final bool dimmed;

  /// Whether [value] is a last known one, which draws faded
  /// (§spec:status-report-watchdog).
  final bool overdue;

  const MachineStateLeafTrailing({
    super.key,
    required this.value,
    required this.annotation,
    required this.styles,
    required this.valueWidth,
    required this.directionWidth,
    required this.dimmed,
    this.overdue = false,
  });

  @override
  Widget build(BuildContext context) {
    final annotation = this.annotation;
    final color = styles.value.color;
    final valueStyle = overdue
        ? styles.value.copyWith(
            color: color?.withValues(
              alpha: color.a * RoveLayoutConstants.overdueValueOpacity,
            ),
          )
        : styles.value;
    if (annotation == null) {
      return Text(
        value,
        style: valueStyle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final base = styles.annotation;
    final annotationStyle = dimmed
        ? base.copyWith(
            color: base.color?.withValues(alpha: (base.color?.a ?? 1) * 0.5),
          )
        : base;
    return Row(
      children: [
        SizedBox(
          width: valueWidth,
          child: Text(
            value,
            style: valueStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: RoveLayoutConstants.valueColumnGap),
        SizedBox(
          width: directionWidth,
          child: Text(
            annotation.direction,
            style: annotationStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: RoveLayoutConstants.valueColumnGap),
        Expanded(
          child: Text(
            annotation.type,
            style: annotationStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
