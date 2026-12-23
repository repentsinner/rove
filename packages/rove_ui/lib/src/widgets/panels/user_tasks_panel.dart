import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../section_content.dart';
import 'user_task_item.dart';

/// User Tasks Panel with two modes:
/// - Task list (sorted by type priority: error > warning > guidance)
/// - Centered empty-state pane (when no tasks)
class UserTasksPanel extends StatelessWidget {
  final void Function(UserTask task, UserTaskAction action)? onActionTap;
  final VoidCallback? onUserTaskTap;

  /// Whether an action's button is enabled. Null enables every action.
  final bool Function(UserTaskAction action)? isActionEnabled;

  // ignore: unnecessary-nullable
  const UserTasksPanel({
    super.key,
    this.onActionTap,
    this.onUserTaskTap,
    this.isActionEnabled,
  });

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<UserTasksCubit, List<UserTask>>(
      builder: (context, userTasks) {
        return BlocBuilder<GuidanceCubit, GuidanceState>(
          builder: (context, readiness) {
            if (userTasks.isEmpty) {
              if (readiness is GuidanceActiveJob) {
                return _buildActiveJobMessage(context);
              }
              return _buildEmptyState(context);
            }

            // Sort tasks: error > warning > guidance > info
            final sorted = List<UserTask>.from(userTasks)
              ..sort((a, b) => a.type.index.compareTo(b.type.index));

            return SingleChildScrollView(
              padding: const EdgeInsets.all(
                WorkbenchLayoutConstants.spacingSize120,
              ),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: .start,
                  children: sorted
                      .map(
                        (userTask) => UserTaskItem(
                          userTask: userTask,
                          onTap: onUserTaskTap,
                          onActionTap: onActionTap,
                          isActionEnabled: isActionEnabled,
                        ),
                      )
                      .toList(),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Build the "job running" message for [GuidanceActiveJob].
  Widget _buildActiveJobMessage(BuildContext context) {
    final ct = context.workbenchTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize240),
        child: Column(
          mainAxisSize: .min,
          children: [
            Icon(
              Symbols.play_circle_rounded,
              color: ct.successForeground,
              size: 48,
            ),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
            Text(
              'Job in progress',
              style: ct.labelText.copyWith(
                color: ct.successForeground,
                fontWeight: .w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Build the centered empty-state pane
  Widget _buildEmptyState(BuildContext context) {
    return const RoveEmptyState(
      icon: Symbols.self_improvement_rounded,
      title: 'All caught up!',
      subtitle: 'Take a deep breath, and start cutting!',
    );
  }
}
