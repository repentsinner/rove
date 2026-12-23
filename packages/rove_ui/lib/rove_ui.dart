library;

// Workbench shell (layout chrome) — package export before relative exports.
// The chrome's own slot types are hidden: Rove owns its slot registry
// (§spec:extension-model), exported below from src/slots.
export 'package:workbench_shell/workbench_shell.dart';
// App
export 'src/app/app_integration_layer.dart';
export 'src/app/dialog_profile_document_saver.dart';
export 'src/app/journal_delivery.dart';
export 'src/app/window_attention.dart';
// Layouts
export 'src/layouts/main_view.dart';
export 'src/layouts/primary_sidebar.dart';
export 'src/layouts/status_bar.dart';
export 'src/layouts/vscode_layout.dart';
// Slots (Rove-owned UI extension model)
export 'src/slots/sidebar_slot.dart';
export 'src/slots/sidebar_zone.dart';
export 'src/slots/slot_id.dart';
export 'src/slots/slot_registry.dart';
// Theming
export 'src/theming/gcode_syntax_spans.dart';
export 'src/theming/layout_constants.dart';
export 'src/theming/rove_domain_theme.dart';
export 'src/theming/semantic_button_style.dart';
export 'src/theming/status_color_providers.dart';
// Views
export 'src/views/visualizer.dart';
// Widgets
export 'src/widgets/dro_display.dart';
export 'src/widgets/feed_hold_overlay.dart';
export 'src/widgets/gcode_overlay.dart';
export 'src/widgets/jog_controls/default_jog_controls.dart';
export 'src/widgets/jog_controls/jog_distance_selector.dart';
export 'src/widgets/jog_controls/jog_percent_selector.dart';
export 'src/widgets/jog_controls/xy_jog_pad.dart';
export 'src/widgets/jog_controls/z_jog_controls.dart';
export 'src/widgets/panels/console.dart';
export 'src/widgets/panels/history.dart';
export 'src/widgets/panels/log_output_panel.dart';
export 'src/widgets/panels/machine_state/hierarchical_machine_state_view.dart';
export 'src/widgets/panels/output.dart';
export 'src/widgets/panels/user_task_item.dart';
export 'src/widgets/panels/user_tasks.dart';
export 'src/widgets/panels/user_tasks_panel.dart';
export 'src/widgets/sidebars/app_settings.dart';
export 'src/widgets/sidebars/explorer.dart';
export 'src/widgets/sidebars/run_job.dart';
export 'src/widgets/sidebars/session_initialization.dart';
export 'src/widgets/sidebars/workpiece_setup.dart';
