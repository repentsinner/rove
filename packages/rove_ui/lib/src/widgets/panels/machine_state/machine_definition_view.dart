import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../../theming/layout_constants.dart';

/// The static **Configuration** panel (§spec:machine-definition-status-split): the machine's definition —
/// per-axis rates, travel, acceleration, and the rest — rendered from the
/// backend-neutral [MachineDefinition].
///
/// One renderer over neutral [DefinitionEntry] rows; completeness and
/// editability are per-entry flags, never `if (backend)` branches.
/// grblHAL entries are editable (a setting write takes effect and
/// persists) and route to [ConfigurationManagementUseCase]; LinuxCNC
/// entries are read-only with curated catalog labels.
class MachineDefinitionView extends StatelessWidget {
  const MachineDefinitionView({super.key});

  /// Edit affordance icon size.
  static const double _editIconSize = 16;

  /// Vertical padding above and below an entry row.
  static const double _entryPadding = WorkbenchLayoutConstants.spacingSize40;

  /// Height of a group heading: one panel line.
  static const double _headingExtent = RoveLayoutConstants.panelItemExtent;

  /// Gap above every group heading but the first.
  static const double _groupGap = WorkbenchLayoutConstants.spacingSize120;

  /// Height of one entry row. The edit affordance is the tallest element:
  /// its icon, or the minimum tap target where the theme pads one.
  static double _entryExtent(BuildContext context) {
    final padded =
        Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded;
    final affordance = padded ? kMinInteractiveDimension : _editIconSize;
    return affordance + 2 * _entryPadding;
  }

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    // The panel state re-emits with every status report; the definition
    // changes only when settings or configuration do (§spec:widget-rebuild-scope).
    return BlocSelector<
      MachineStatePanelCubit,
      MachineStatePanelState,
      MachineDefinition?
    >(
      selector: (panelState) => panelState.definition,
      builder: (context, definition) {
        // Editor (monospace) typography is applied panel-wide by the host
        // (BottomPanelTabIds.mono in vscode_layout); no per-panel wrapper.
        return Padding(
          padding: const EdgeInsets.all(
            WorkbenchLayoutConstants.spacingSize160,
          ),
          child: _body(context, ct, definition),
        );
      },
    );
  }

  Widget _body(
    BuildContext context,
    WorkbenchTheme ct,
    MachineDefinition? definition,
  ) {
    final entries = definition?.entries ?? const <DefinitionEntry>[];
    if (entries.isEmpty) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(
          'Connect to a machine to view its profile.',
          style: _labelStyle(ct),
        ),
      );
    }

    // Group entries by their group heading, preserving insertion order, then
    // flatten into heading and entry rows so the list builds only the rows
    // in view. A heading row carries its group's first entry.
    final groups = <String, List<DefinitionEntry>>{};
    for (final entry in entries) {
      groups.putIfAbsent(entry.group, () => []).add(entry);
    }
    final rows = <({DefinitionEntry entry, bool heading})>[
      for (final group in groups.values) ...[
        (entry: group.first, heading: true),
        for (final entry in group) (entry: entry, heading: false),
      ],
    ];

    final entryExtent = _entryExtent(context);
    return ListView.builder(
      itemCount: rows.length,
      itemExtentBuilder: (index, _) {
        if (!rows[index].heading) return entryExtent;
        return index == 0 ? _headingExtent : _groupGap + _headingExtent;
      },
      itemBuilder: (context, index) {
        final row = rows[index];
        if (!row.heading) return _row(context, ct, row.entry);
        return Align(
          alignment: Alignment.bottomLeft,
          child: Text(row.entry.group, style: _sectionStyle(ct)),
        );
      },
    );
  }

  Widget _row(BuildContext context, WorkbenchTheme ct, DefinitionEntry entry) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: _entryPadding),
      child: Row(
        children: [
          Expanded(flex: 3, child: Text(entry.label, style: _labelStyle(ct))),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          // Value and unit in separate columns: the number right-aligns so
          // the (fixed-decimal) values line up at the decimal point, and the
          // unit left-aligns in its own column — independent of unit width,
          // so differing units (`mm/min` vs `mm`) no longer snag the numbers.
          Expanded(
            flex: 2,
            child: Text(
              entry.value,
              style: _valueStyle(ct),
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          Expanded(
            child: Text(
              entry.unit ?? '',
              style: _unitStyle(ct),
              textAlign: TextAlign.start,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (entry.editable)
            IconButton(
              icon: const Icon(Icons.edit, size: _editIconSize),
              tooltip: 'Edit ${entry.label}',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => _editEntry(context, entry),
            )
          else
            const SizedBox(width: _editIconSize),
        ],
      ),
    );
  }

  /// Open an edit dialog for an editable entry and write a confirmed
  /// value through [ConfigurationManagementUseCase].
  Future<void> _editEntry(BuildContext context, DefinitionEntry entry) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final useCase = context.read<ConfigurationManagementUseCase>();

    final newValue = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _EditSettingDialog(
        entry: entry,
        initialValue: entry.value,
        refusal: (value) => useCase.valueRefusal(entry, value),
      ),
    );
    if (newValue == null) return;

    // The use case reads the machine's state when it writes, so a run
    // that started while the dialog was open refuses a setting that needs
    // an idle machine (§spec:machine-definition-status-split).
    final result = await useCase.updateSetting(entry: entry, value: newValue);

    if (messenger == null) return;
    switch (result) {
      case Success(:final value):
        messenger.showSnackBar(SnackBar(content: Text(value.description)));
      case Failure(:final error):
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  TextStyle _sectionStyle(WorkbenchTheme ct) =>
      ct.labelText.withPanelMetrics().copyWith(fontWeight: FontWeight.w600);

  TextStyle _labelStyle(WorkbenchTheme ct) => ct.labelText.withPanelMetrics();

  TextStyle _valueStyle(WorkbenchTheme ct) => ct.valueText.withPanelMetrics();

  /// Units are muted (label colour) so the number reads as primary.
  TextStyle _unitStyle(WorkbenchTheme ct) => ct.labelText.withPanelMetrics();
}

/// Inline editor for a single editable Configuration entry.
class _EditSettingDialog extends StatefulWidget {
  final DefinitionEntry entry;
  final String initialValue;

  /// Why a value cannot be written, or null when it can.
  final String? Function(String value) refusal;

  const _EditSettingDialog({
    required this.entry,
    required this.initialValue,
    required this.refusal,
  });

  @override
  State<_EditSettingDialog> createState() => _EditSettingDialogState();
}

class _EditSettingDialogState extends State<_EditSettingDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue)
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final refusal = widget.refusal(_controller.text);
    void apply() {
      if (refusal == null) Navigator.of(context).pop(_controller.text);
    }

    return AlertDialog(
      title: Text(widget.entry.label),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: widget.entry.path,
          suffixText: widget.entry.unit,
          errorText: refusal,
        ),
        onSubmitted: (_) => apply(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: refusal == null ? apply : null,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
