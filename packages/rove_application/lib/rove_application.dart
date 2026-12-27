/// Rove application layer — BLoCs, cubits, states, and UI-facing services.
library;

// The camera pose each frame draws with, from the camera package.
export 'package:camera_rig/camera_rig.dart' show CameraPose;

// BLoCs
export 'src/blocs/alarm_error_metadata/alarm_error_metadata_cubit.dart';
export 'src/blocs/alarm_error_metadata/alarm_error_metadata_state.dart';
export 'src/blocs/app_preferences_cubit.dart';
export 'src/blocs/connection/connection_bloc.dart';
export 'src/blocs/event_journal/attention_tasks.dart';
export 'src/blocs/event_journal/event_journal.dart';
export 'src/blocs/file_management/file_management_bloc.dart';
export 'src/blocs/file_management/file_management_event.dart';
export 'src/blocs/file_management/file_management_state.dart';
export 'src/blocs/fixture_table_cubit.dart';
export 'src/blocs/guidance/guidance_cubit.dart';
export 'src/blocs/guidance/guidance_rung.dart';
export 'src/blocs/guidance/guidance_state.dart';
export 'src/blocs/homing/homing_bloc.dart';
export 'src/blocs/jogging/jogging_bloc.dart';
// jogging_event.dart and jogging_state.dart are part files of jogging_bloc.dart
export 'src/blocs/link_keyed.dart';
export 'src/blocs/machine_configuration_cubit.dart';
export 'src/blocs/machine_coordinates_cubit.dart';
export 'src/blocs/machine_performance_cubit.dart';
export 'src/blocs/machine_power/machine_power_cubit.dart';
export 'src/blocs/machine_power/machine_power_state.dart';
export 'src/blocs/machine_safety_cubit.dart';
export 'src/blocs/machine_system_info_cubit.dart';
export 'src/blocs/performance_monitoring/performance_monitoring_bloc.dart';
export 'src/blocs/performance_monitoring/performance_monitoring_event.dart';
export 'src/blocs/performance_monitoring/performance_monitoring_state.dart';
export 'src/blocs/pinned_status_items_cubit.dart';
export 'src/blocs/pins_signals_cubit.dart';
export 'src/blocs/pre_run_validation/pre_run_validation_cubit.dart';
export 'src/blocs/pre_run_validation/pre_run_validation_state.dart';
export 'src/blocs/profile_management/profile_management_bloc.dart';
export 'src/blocs/profile_management/profile_management_event.dart';
export 'src/blocs/profile_management/profile_management_state.dart';
export 'src/blocs/program_execution/execution_cursor.dart';
export 'src/blocs/program_execution/program_execution_bloc.dart';
export 'src/blocs/program_execution/run_outcome.dart';
export 'src/blocs/program_execution/run_state_transition.dart';
// program_execution_event.dart and program_execution_state.dart are part files of program_execution_bloc.dart
export 'src/blocs/route_management/route_management_cubit.dart';
export 'src/blocs/route_management/route_management_state.dart';
export 'src/blocs/settings_management/settings_management_cubit.dart';
export 'src/blocs/settings_management/settings_management_state.dart';
export 'src/blocs/system_lifecycle/system_lifecycle_cubit.dart';
export 'src/blocs/system_lifecycle/system_lifecycle_state.dart';
export 'src/blocs/z_reference_chain_cubit.dart';
// Cubits
// DI module (referenced by the composition root's @InjectableInit)
export 'src/di/injection.module.dart';
// Models
export 'src/models/pinned_item_key.dart';
// UI-facing services
export 'src/services/camera_director_service.dart';
export 'src/services/communication_service.dart';
export 'src/services/console_message_service.dart';
export 'src/services/controller_fact_cache.dart';
export 'src/services/controller_fact_refresh.dart';
export 'src/services/controller_state_comparison.dart';
export 'src/services/file_service.dart';
export 'src/services/g92_program_lint.dart';
export 'src/services/implicit_state_validation.dart';
export 'src/services/jog_activity.dart';
export 'src/services/machine_setup_task_reporter.dart';
export 'src/services/pre_run_validation_gate.dart';
export 'src/services/profile_document_saver.dart';
export 'src/services/scene_input_contributors.dart';
export 'src/services/scene_inputs.dart';
export 'src/services/scene_manager.dart';
export 'src/services/spindle_arc_motion.dart' show SpindleActivity;
export 'src/services/subject_lookahead.dart';
export 'src/services/timed_path_ahead.dart';
export 'src/services/toolpath_progress.dart' hide activeMotionIndexOf;
// Use cases (consumed by rove_ui at runtime)
export 'src/use_cases/clearance_route_execution_use_case.dart';
export 'src/use_cases/configuration_management_use_case.dart';
export 'src/use_cases/cutting_test_use_case.dart';
export 'src/use_cases/discrete_jog_use_case.dart';
export 'src/use_cases/hold_jog_use_case.dart';
export 'src/use_cases/motion_plan_error.dart';
export 'src/use_cases/probe_approach_use_case.dart';
export 'src/use_cases/rapid_test_use_case.dart';
