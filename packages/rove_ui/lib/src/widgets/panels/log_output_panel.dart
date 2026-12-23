import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_scroll_kit/fixed_line_view.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/layout_constants.dart';

/// Log output panel widget that displays real-time log messages.
///
/// Uses [StreamLineView] for virtualized rendering with auto-scroll to bottom.
class LogOutputPanel extends StatelessWidget {
  final double height;

  const LogOutputPanel({super.key, this.height = 200.0});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Column(
        children: [
          // Copy All action bar
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(
                right: WorkbenchLayoutConstants.spacingSize80,
                top: WorkbenchLayoutConstants.spacingSize20,
              ),
              child: SizedBox(
                height: 20.0,
                child: TextButton.icon(
                  onPressed: () => _copyAll(context),
                  icon: const Icon(
                    Symbols.content_copy_rounded,
                    size: WorkbenchLayoutConstants.iconXs,
                  ),
                  label: Text(
                    'Copy All',
                    style: context.workbenchTheme.smallText,
                  ),
                ),
              ),
            ),
          ),
          // Log messages
          Expanded(
            child: StreamLineView<LogMessage>(
              itemStream: context.read<LogBuffer>().stream,
              initialItems: context.read<LogBuffer>().history,
              itemExtent: RoveLayoutConstants.panelItemExtent,
              lineSnap: true,
              selectable: true,
              emptyBuilder: Center(
                child: Text(
                  'No log messages',
                  style: context.workbenchTheme.loglineMessage,
                ),
              ),
              itemBuilder: (context, message, index) {
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WorkbenchLayoutConstants.spacingSize80,
                  ),
                  child: Text(
                    '${message.formattedTime} ${message.name.padRight(8)} ${message.level.padRight(7)} ${message.message}\n',
                    style: context.workbenchTheme.panelLogStyle.copyWith(
                      color: context.workbenchTheme.foreground,
                    ),
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _copyAll(BuildContext context) {
    final history = context.read<LogBuffer>().history;
    final text = history
        .map(
          (m) =>
              '${m.formattedTime} ${m.name.padRight(8)} ${m.level.padRight(7)} ${m.message}',
        )
        .join('\n');
    Clipboard.setData(ClipboardData(text: text));
    context.read<EventJournal>().publish(
      OperatorEvent(
        subject: const EventSubject(EventKind.logCopy),
        source: .workbench,
        summary: 'Copied ${history.length} log lines',
        deliver: true,
      ),
    );
  }
}
