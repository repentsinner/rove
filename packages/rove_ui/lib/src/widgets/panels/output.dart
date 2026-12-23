// ignore_for_file: newline-before-return
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart' show LogBuffer;
import 'package:workbench_shell/workbench_shell.dart';

import 'log_output_panel.dart';

/// Output panel wrapper with controls bar and log display.
///
/// Uses [AutomaticKeepAliveClientMixin] so the [StreamLineView] inside
/// [LogOutputPanel] retains its scroll position and stream subscription
/// across tab switches in the parent [TabBarView].
class Output extends StatefulWidget {
  const Output({super.key});

  @override
  State<Output> createState() => _OutputState();
}

class _OutputState extends State<Output> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required by AutomaticKeepAliveClientMixin.

    return Column(
      children: [
        // Controls bar
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(
            horizontal: WorkbenchLayoutConstants.spacingSize80,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: context.workbenchTheme.panelBorderOrTransparent,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // Clear button
              IconButton(
                onPressed: context.read<LogBuffer>().clear,
                icon: const Icon(
                  Symbols.clear_all_rounded,
                  size: WorkbenchLayoutConstants.iconMd,
                ),
                color: context.workbenchTheme.descriptionForeground,
                tooltip: 'Clear history',
                padding: const EdgeInsets.all(
                  WorkbenchLayoutConstants.spacingSize40,
                ),
                constraints: const BoxConstraints(
                  minWidth: WorkbenchLayoutConstants.iconXl,
                  minHeight: WorkbenchLayoutConstants.iconXl,
                ),
              ),
            ],
          ),
        ),
        // Output panel content
        const Expanded(child: LogOutputPanel()),
      ],
    );
  }
}
