import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../../theming/layout_constants.dart';
import 'hierarchical_machine_state_view.dart'
    show MachineStateLeafTrailing, MachineStateTextStyles;

/// The Pinned region at the top of the Status panel (§spec:pinned-status-items).
///
/// Renders the operator's pinned rows as a flat, drag-reorderable
/// [ReorderableListView] above the hierarchical list. Each row shows the live
/// `label: value` of its source row (resolved against [items] every tick), a
/// drag handle, and an unpin affordance. When nothing is pinned the region is
/// absent — no empty placeholder.
class PinnedStatusRegion extends StatelessWidget {
  /// The current flat Status list. Pinned keys resolve against it each build
  /// so values stay live and absent pins render identity-only.
  final List<HierarchicalItem> items;

  /// Shared typography roles, so pinned rows match their tree counterparts.
  final MachineStateTextStyles styles;

  /// Shared key-column width (pixels) so pinned values align with the tree
  /// values below. Measured once by the parent across both sections.
  final double keyColumnWidth;

  /// Shared value- and direction-column widths (pixels), measured by the
  /// parent across both sections so a pinned pin's value and type/direction
  /// align with the tree rows' below.
  final ({double value, double direction}) columns;

  const PinnedStatusRegion({
    super.key,
    required this.items,
    required this.styles,
    required this.keyColumnWidth,
    required this.columns,
  });

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    return BlocBuilder<PinnedStatusItemsCubit, PinnedStatusItemsState>(
      builder: (context, state) {
        // Overlay the bridge's display-rate samples onto HAL-backed rows so
        // the operator's pinned values refresh at display rate while the
        // rest of the Pins & Signals list refreshes only at the slow
        // bulk-walk rate (§spec:live-introspection, Full-rate value
        // sampling). A row is HAL-backed when it carries a kind; its label
        // is the HAL node name the bridge keyed the sample by.
        final samples = context.watch<PinnedSamplesCubit>().state.values;
        final rows = [
          for (final row in resolvePinnedRows(state.pinnedKeys, items))
            _overlaySample(row, samples),
        ];
        if (rows.isEmpty) return const SizedBox.shrink();

        final cubit = context.read<PinnedStatusItemsCubit>();
        return Padding(
          padding: const EdgeInsets.only(
            bottom: WorkbenchLayoutConstants.spacingSize120,
          ),
          child: ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: rows.length,
            onReorderItem: cubit.reorder,
            proxyDecorator: (child, index, animation) =>
                pinnedDragProxy(child, ct),
            itemBuilder: (context, index) {
              final row = rows[index];
              return _PinnedRow(
                key: ValueKey(row.key),
                index: index,
                row: row,
                styles: styles,
                keyColumnWidth: keyColumnWidth,
                columns: columns,
                affordanceColor: ct.descriptionForeground,
                onUnpin: () => cubit.unpin(row.key),
              );
            },
          ),
        );
      },
    );
  }
}

/// A pinned [row] with its display-rate sample applied (SPEC
/// §spec:live-introspection, Full-rate value sampling). A HAL-backed row
/// (one carrying a kind) takes the live value the bridge sampled this frame,
/// keyed by its HAL node name ([PinnedStatusRow.label]); curated rows and
/// rows the bridge did not sample keep their slow-tree value.
PinnedStatusRow _overlaySample(
  PinnedStatusRow row,
  Map<String, String> samples,
) {
  if (row.kind == null) return row;
  final sampled = samples[row.label];
  if (sampled == null) return row;
  // The sample arrives as raw str(float); format it to the curated
  // coordinate precision so a pinned float reads as -786.775, matching the
  // tree (§spec:live-introspection). The row carries its decoded type as a
  // string in its annotation.
  final formatted = formatHalDisplayValue(
    sampled,
    isFloat: row.annotation?.type == IntrospectionType.float.name,
  );
  return row.withValue(formatted);
}

/// Material drag-lift elevation, matching `ReorderableListView`'s default
/// proxy decorator (Flutter lerps 0→6 while lifting).
const double _dragElevation = 6;

/// Wraps a row lifted into the drag [Overlay] by [ReorderableListView] so it
/// keeps the panel's editor (monospace) typography.
///
/// The overlay sits above the host's panel-level editor `DefaultTextStyle`
/// (BottomPanelTabIds.mono), so a label that *inherits* its font family
/// (rather than setting it explicitly, as the value does via `valueText`)
/// falls back to the Material default sans while dragged. Re-applying
/// [WorkbenchTheme.editorStyle] here restores the inherited family; the
/// [Material] preserves the default lift.
@visibleForTesting
Widget pinnedDragProxy(Widget child, WorkbenchTheme theme) => Material(
  elevation: _dragElevation,
  color: theme.sideBarBackground,
  child: DefaultTextStyle.merge(style: theme.editorStyle, child: child),
);

/// A single pinned row: the live `label: value` is always shown; the drag
/// handle and unpin button reveal on hover in the left gutter — the drag in the
/// leftmost slot, the unpin in the second slot, vertically aligned with the
/// tree row's pin icon below (§spec:pinned-status-items). The key column shares
/// the tree's measured width so the values align across both sections.
///
/// Desktop-first: hover-only affordances suit a pointer surface. Touch
/// surfaces will get a long-press menu (or similar) in a later pass rather
/// than always-visible handles.
class _PinnedRow extends StatefulWidget {
  final int index;
  final PinnedStatusRow row;
  final MachineStateTextStyles styles;
  final double keyColumnWidth;
  final ({double value, double direction}) columns;
  final Color affordanceColor;
  final VoidCallback onUnpin;

  const _PinnedRow({
    super.key,
    required this.index,
    required this.row,
    required this.styles,
    required this.keyColumnWidth,
    required this.columns,
    required this.affordanceColor,
    required this.onUnpin,
  });

  @override
  State<_PinnedRow> createState() => _PinnedRowState();
}

class _PinnedRowState extends State<_PinnedRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: ColoredBox(
        color: _hovered ? ct.listHoverBackground : const Color(0x00000000),
        child: SizedBox(
          height: RoveLayoutConstants.panelItemExtent,
          child: Row(
            children: [
              // Drag slot (leftmost).
              SizedBox(
                width: RoveLayoutConstants.rowAffordanceSlot,
                child: _hovered
                    ? ReorderableDragStartListener(
                        index: widget.index,
                        child: Icon(
                          Icons.drag_handle,
                          size: RoveLayoutConstants.panelFontSize,
                          color: widget.affordanceColor,
                        ),
                      )
                    : null,
              ),
              // Unpin slot — vertically aligned with the tree's pin icon.
              SizedBox(
                width: RoveLayoutConstants.rowAffordanceSlot,
                child: _hovered
                    ? IconButton(
                        tooltip: 'Unpin',
                        iconSize: RoveLayoutConstants.panelFontSize,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: const Icon(Icons.push_pin),
                        color: widget.affordanceColor,
                        onPressed: widget.onUnpin,
                      )
                    : null,
              ),
              // Key column (shared width) then the value — same geometry as
              // the tree rows, so the values align across both sections.
              Expanded(
                child: Row(
                  children: [
                    SizedBox(
                      width: widget.keyColumnWidth,
                      child: Text(
                        widget.row.label,
                        style: widget.styles.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: RoveLayoutConstants.valueColumnGap),
                    Expanded(
                      child: MachineStateLeafTrailing(
                        value: widget.row.value,
                        annotation: widget.row.annotation,
                        styles: widget.styles,
                        valueWidth: widget.columns.value,
                        directionWidth: widget.columns.direction,
                        dimmed: !_hovered,
                        overdue: widget.row.isOverdue,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
