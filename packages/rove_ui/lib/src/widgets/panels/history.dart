import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../clock_time.dart';
import '../section_content.dart';

/// The History panel: what happened this session, newest first, in the
/// operator's words (§spec:event-journal). The Tasks panel shows what needs
/// the operator now; History keeps every event, including those whose task
/// the operator acknowledged.
class History extends StatelessWidget {
  const History({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HistoryViewCubit, HistoryViewState>(
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Filters(filter: state.filter),
          Expanded(
            child: state.rows.isEmpty
                ? const RoveEmptyState(
                    icon: Symbols.history_rounded,
                    title: 'Nothing has happened yet',
                    subtitle:
                        'Connections, runs and failures appear here as they '
                        'happen.',
                  )
                : ListView.builder(
                    itemCount: state.rows.length,
                    itemBuilder: (context, index) =>
                        _HistoryRowView(row: state.rows[index]),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({required this.filter});

  final Set<HistoryCategory> filter;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize80),
      child: Wrap(
        spacing: WorkbenchLayoutConstants.spacingSize80,
        children: [
          for (final category in HistoryCategory.values)
            FilterChip(
              label: Text(category.label),
              selected: filter.contains(category),
              onSelected: (_) =>
                  context.read<HistoryViewCubit>().toggle(category),
            ),
        ],
      ),
    );
  }
}

class _HistoryRowView extends StatelessWidget {
  const _HistoryRowView({required this.row});

  final HistoryRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WorkbenchLayoutConstants.spacingSize80,
        vertical: WorkbenchLayoutConstants.spacingSize40,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(clockTime(row.time), style: muted),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          Icon(
            row.askedForAttention
                ? Symbols.error_rounded
                : Symbols.check_circle_rounded,
            size: WorkbenchLayoutConstants.iconSm,
          ),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          Expanded(child: Text(row.summary)),
          // History offers the next steps that move nothing, so an
          // acknowledged event can still show its line.
          for (final action in row.actions)
            if (action.applicationActionId == ApplicationActionId.showLine)
              TextButton(
                onPressed: () => context
                    .read<GCodeOverlayViewCubit>()
                    .revealLine(action.programLine!),
                child: Text(action.label),
              ),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          Text(row.source.displayName, style: muted),
        ],
      ),
    );
  }
}
