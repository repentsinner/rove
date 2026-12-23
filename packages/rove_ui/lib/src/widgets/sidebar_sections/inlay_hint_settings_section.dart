import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../form_controls.dart';
import '../section_content.dart';

/// Settings section for G-code inlay hint annotation preferences.
///
/// Exposes annotation style (pseudocode / natural language) and
/// visibility threshold (all / moderate+ / rare only / off) as
/// dropdown selectors, reading and writing to [InlayHintSettingsCubit].
class InlayHintSettingsSection extends StatelessWidget {
  const InlayHintSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<InlayHintSettingsCubit, InlayHintSettings>(
      builder: (context, settings) {
        return RoveSubsection(
          title: 'G-Code Annotations',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RoveDropdown<AnnotationStyle>(
                label: 'Annotation Style',
                value: settings.annotationStyle,
                items: AnnotationStyle.values
                    .map(
                      (s) => RoveDropdownItem<AnnotationStyle>(
                        value: s,
                        label: s.displayName,
                      ),
                    )
                    .toList(),
                onChanged: (style) {
                  if (style != null) {
                    context.read<InlayHintSettingsCubit>().setAnnotationStyle(
                      style,
                    );
                  }
                },
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
              RoveDropdown<VisibilityThreshold>(
                label: 'Visibility',
                value: settings.visibilityThreshold,
                items: VisibilityThreshold.values
                    .map(
                      (t) => RoveDropdownItem<VisibilityThreshold>(
                        value: t,
                        label: t.displayName,
                      ),
                    )
                    .toList(),
                onChanged: (threshold) {
                  if (threshold != null) {
                    context
                        .read<InlayHintSettingsCubit>()
                        .setVisibilityThreshold(threshold);
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
