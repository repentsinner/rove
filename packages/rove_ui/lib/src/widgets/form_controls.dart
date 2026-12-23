/// Rove-local form-control helpers.
///
/// These widgets are themed against [WorkbenchTheme] but are not part
/// of the `workbench_shell` public primitive surface. See SPEC §spec:workbench-shell-ui-primitives
/// "Form controls deliberately excluded" for rationale: single-consumer
/// in practice, no committed VS Code visual grammar, and carrying them
/// as publish-grade primitives would promise API stability Rove has
/// not made. They live here until the re-promotion gate is met.
library;

import 'package:material_ui/material_ui.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// Resolve a content-primitive border side from the theme's nullable
/// [WorkbenchTheme.borderColor]. When the theme suppresses the border,
/// fall through to [BorderSide.none] so the control draws without a
/// visible edge.
BorderSide _contentBorderSide(WorkbenchTheme theme) => theme.borderColor == null
    ? BorderSide.none
    : BorderSide(color: theme.borderColor!);

/// Label + text input with consistent decoration and optional helper
/// text. Controller-based to match the rest of the app's idiom.
class RoveTextField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? hintText;
  final String? helperText;
  final bool enabled;
  final bool obscureText;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;

  const RoveTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hintText,
    this.helperText,
    this.enabled = true,
    this.obscureText = false,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    final border = OutlineInputBorder(borderSide: _contentBorderSide(theme));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.bodyStyle),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          obscureText: obscureText,
          keyboardType: keyboardType,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          style: theme.bodyStyle,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: theme.inputBackground,
            hintText: hintText,
            hintStyle: theme.helperStyle,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: WorkbenchLayoutConstants.spacingSize80,
              vertical: WorkbenchLayoutConstants.spacingSize80,
            ),
            border: border,
            enabledBorder: border,
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: theme.focusBorderColor),
            ),
          ),
        ),
        if (helperText != null) ...[
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
          Text(helperText!, style: theme.helperStyle),
        ],
      ],
    );
  }
}

/// Entry for a [RoveDropdown].
class RoveDropdownItem<T> {
  final T value;
  final String label;
  const RoveDropdownItem({required this.value, required this.label});
}

/// Label + bordered dropdown with consistent decoration.
class RoveDropdown<T> extends StatelessWidget {
  final String label;
  final T? value;
  final List<RoveDropdownItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final String? helperText;

  const RoveDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.helperText,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    final border = OutlineInputBorder(borderSide: _contentBorderSide(theme));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.bodyStyle),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        DropdownButtonFormField<T>(
          initialValue: value,
          style: theme.bodyStyle,
          dropdownColor: theme.inputBackground,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: theme.inputBackground,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: WorkbenchLayoutConstants.spacingSize80,
              vertical: WorkbenchLayoutConstants.spacingSize80,
            ),
            border: border,
            enabledBorder: border,
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: theme.focusBorderColor),
            ),
          ),
          items: items
              .map(
                (item) => DropdownMenuItem<T>(
                  value: item.value,
                  child: Text(item.label, style: theme.bodyStyle),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
        if (helperText != null) ...[
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
          Text(helperText!, style: theme.helperStyle),
        ],
      ],
    );
  }
}

/// Label + optional description + switch row.
class RoveToggle extends StatelessWidget {
  final String label;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const RoveToggle({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.description,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.bodyStyle),
              if (description != null) ...[
                const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
                Text(description!, style: theme.helperStyle),
              ],
            ],
          ),
        ),
        const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
        SizedBox(
          width: 28,
          height: 16,
          child: FittedBox(
            child: Switch(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ],
    );
  }
}

/// Icon + label button with consistent border and padding.
class RoveActionButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback? onPressed;

  const RoveActionButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    return FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        shape: const RoundedRectangleBorder(
          borderRadius: WorkbenchLayoutConstants.controlsRadius,
        ),
        // Compact icon+label chip — used three-up in narrow sidebar rows
        // (New/Copy/Delete), so it overrides the chrome's wider default
        // horizontal padding to keep the label from clipping. Height is
        // left to the chrome (vertical zero → the shared button height).
        padding: const EdgeInsets.symmetric(
          horizontal: WorkbenchLayoutConstants.spacingSize80,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: WorkbenchLayoutConstants.iconMd),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize40),
          ],
          Text(label, style: theme.bodyStyle),
        ],
      ),
    );
  }
}
