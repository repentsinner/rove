import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../owned_text_field.dart';
import '../section_content.dart';

/// Renders a [WellKnownDestination] or [NamedDestination] as a single
/// [RoveToggleCard]. Adapts visible fields based on the sealed
/// subtype so both destination flavors share one layout.
///
/// [MachineDestination] is intentionally excluded — it has no operator-
/// editable fields and is read from the controller.
///
/// The profile owns the label and the coordinates, so each field shows the
/// profile's value unless it has focus (§spec:derived-state). Leaving the
/// label commits its edit or drops it. A coordinate is where a route
/// drives the machine, so only Enter commits one and leaving the field
/// drops the edit: a number left half-typed is a position of its own
/// (§spec:route-management). Key the card by profile and destination.
/// A linear axis of a destination's coordinates.
enum _Axis {
  x('X'),
  y('Y'),
  z('Z');

  const _Axis(this.label);

  final String label;

  double of(Point point) => switch (this) {
    x => point.x,
    y => point.y,
    z => point.z,
  };

  /// [point] with this axis set to [value].
  Point replace(Point point, double value) => switch (this) {
    x => Point.xyz(value, point.y, point.z),
    y => Point.xyz(point.x, value, point.z),
    z => Point.xyz(point.x, point.y, value),
  };
}

class DestinationCard extends StatelessWidget {
  /// Must be a [WellKnownDestination] or [NamedDestination].
  final Destination destination;

  /// Toggle the destination's enabled state.
  final ValueChanged<bool> onEnabledChanged;

  /// Submit a new display label.
  final ValueChanged<String> onLabelChanged;

  /// Submit new coordinates (full XYZ).
  final ValueChanged<Point> onCoordinatesChanged;

  /// Remove the destination. Null hides the Remove button. Only
  /// meaningful for [NamedDestination] — well-known destinations
  /// cannot be removed.
  final VoidCallback? onRemove;

  const DestinationCard({
    super.key,
    required this.destination,
    required this.onEnabledChanged,
    required this.onLabelChanged,
    required this.onCoordinatesChanged,
    this.onRemove,
  }) : assert(
         destination is WellKnownDestination || destination is NamedDestination,
         'DestinationCard supports WellKnown and Named destinations only',
       );

  static String _fmt(double? v) => v?.toStringAsFixed(3) ?? '';

  @override
  Widget build(BuildContext context) {
    final dest = destination;
    final colors = context.workbenchTheme;

    final String title = switch (dest) {
      WellKnownDestination(:final kind) =>
        wellKnownDestinationDefaultLabels[kind]!,
      NamedDestination() => 'Operator Destination',
      _ => '',
    };

    final bool enabled = switch (dest) {
      WellKnownDestination(:final enabled) => enabled,
      NamedDestination(:final enabled) => enabled,
      _ => true,
    };

    final String? description = switch (dest) {
      WellKnownDestination(kind: WellKnownDestinationKind.toolSetter) =>
        'Fixed tool length sensor (TLS) position.',
      WellKnownDestination(kind: WellKnownDestinationKind.preflightPause) =>
        'Pre/post-flight pause during tool changes, e.g., to '
            'remove/reattach a dust shoe that would collide with a TLS.',
      _ => null,
    };

    final bool coordinatesMissing = dest.coordinates == null;

    return Padding(
      padding: const EdgeInsets.only(
        bottom: WorkbenchLayoutConstants.spacingSize120,
      ),
      child: RoveToggleCard(
        title: title,
        enabled: enabled,
        onChanged: onEnabledChanged,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (description != null) ...[
              Text(
                description,
                style: colors.smallText.copyWith(
                  color: colors.descriptionForeground,
                ),
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
            ],
            _buildCoordinatesHeader(context),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
            Row(
              children: [
                Expanded(child: _buildAxisField(context, _Axis.x)),
                const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
                Expanded(child: _buildAxisField(context, _Axis.y)),
                const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
                Expanded(child: _buildAxisField(context, _Axis.z)),
              ],
            ),
            _buildUseCurrentPositionButton(context),
            if (coordinatesMissing)
              Padding(
                padding: const EdgeInsets.only(
                  top: WorkbenchLayoutConstants.spacingSize80,
                ),
                child: Text(
                  'Enter the machine coordinates for this destination.',
                  style: colors.smallText.copyWith(
                    color: colors.warningForeground,
                  ),
                ),
              ),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
            _buildLabelField(context, dest),
            if (onRemove != null) ...[
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onRemove,
                  icon: Icon(
                    Symbols.delete_rounded,
                    size: 16,
                    color: colors.errorForeground,
                  ),
                  label: Text(
                    'Remove',
                    style: colors.smallText.copyWith(
                      color: colors.errorForeground,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCoordinatesHeader(BuildContext context) {
    final colors = context.workbenchTheme;
    return Text(
      'Machine Coordinates',
      style: colors.smallText.copyWith(color: colors.descriptionForeground),
    );
  }

  /// Right-aligned affordance below the axis fields that copies the live
  /// machine position into the coordinate inputs. Rendered on its own row
  /// rather than beside the header: at the destinations panel width the
  /// label and button do not fit on one line. Collapses to nothing when no
  /// machine position is available (disconnected / unhomed).
  Widget _buildUseCurrentPositionButton(BuildContext context) {
    final colors = context.workbenchTheme;
    // The position changes with every status report, but the button renders
    // only whether one is known; it reads the position when pressed
    // (§spec:widget-rebuild-scope).
    return BlocSelector<MachineCoordinatesCubit, MachineCoordinatesState, bool>(
      selector: _hasMachinePosition,
      builder: (context, hasPosition) {
        if (!hasPosition) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(
            top: WorkbenchLayoutConstants.spacingSize80,
          ),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () {
                final coordState = context
                    .read<MachineCoordinatesCubit>()
                    .state;
                final mPos = coordState.machinePosition;
                if (mPos != null) onCoordinatesChanged(mPos);
              },
              icon: Icon(
                Symbols.my_location_rounded,
                size: 14,
                color: colors.focusBorder,
              ),
              label: Text(
                'Use Current Position',
                style: colors.smallText.copyWith(color: colors.focusBorder),
              ),
            ),
          ),
        );
      },
    );
  }

  static bool _hasMachinePosition(MachineCoordinatesState state) =>
      state.machinePosition != null;

  Widget _buildAxisField(BuildContext context, _Axis axis) {
    final coordinates = destination.coordinates;
    return OwnedTextField(
      value: _fmt(coordinates == null ? null : axis.of(coordinates)),
      commitOnBlur: false,
      onCommit: (text) {
        final parsed = double.tryParse(text);
        if (parsed == null) return false;
        if (coordinates != null && parsed == axis.of(coordinates)) return false;
        onCoordinatesChanged(
          axis.replace(coordinates ?? Point.xyz(0, 0, 0), parsed),
        );
        return true;
      },
      builder: (context, controller, focusNode, submit) => TextField(
        controller: controller,
        focusNode: focusNode,
        decoration: InputDecoration(
          labelText: axis.label,
          hintText: '0.000',
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: WorkbenchLayoutConstants.spacingSize80,
            vertical: WorkbenchLayoutConstants.spacingSize80,
          ),
        ),
        style: context.workbenchTheme.valueText,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onSubmitted: (_) => submit(),
      ),
    );
  }

  Widget _buildLabelField(BuildContext context, Destination dest) {
    final isWellKnown = dest is WellKnownDestination;
    return OwnedTextField(
      value: dest.label,
      onCommit: (text) {
        final label = text.trim();
        if (label.isEmpty || label == dest.label) return false;
        onLabelChanged(label);
        return true;
      },
      builder: (context, controller, focusNode, submit) => TextField(
        controller: controller,
        focusNode: focusNode,
        decoration: InputDecoration(
          labelText: isWellKnown ? 'Display Name' : 'Name',
          hintText: isWellKnown
              ? wellKnownDestinationDefaultLabels[dest.kind]
              : null,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: WorkbenchLayoutConstants.spacingSize80,
            vertical: WorkbenchLayoutConstants.spacingSize80,
          ),
        ),
        style: context.workbenchTheme.bodyText,
        onSubmitted: (_) => submit(),
      ),
    );
  }
}
