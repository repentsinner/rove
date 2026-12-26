/// Rove domain layer — re-exports cnc_machine_domain wholesale
/// plus rove-specific services and value objects.
library;

// cnc_machine_domain (all entities, services, repositories, value objects)
// Result type reaches consumers via cnc_machine_domain's re-export.
export 'package:cnc_machine_domain/cnc_machine_domain.dart';

// Rove-specific services
export 'src/services/app_preferences_repository.dart';
export 'src/services/controller_paced_program_runner.dart';
export 'src/services/controller_program_validator.dart';
export 'src/services/execution_time_estimator.dart';
export 'src/services/framing_target.dart';
export 'src/services/homing_policy.dart';
export 'src/services/job_session_repository.dart';
export 'src/services/jog_policy.dart';
export 'src/services/log_buffer.dart';
export 'src/services/machine_halt_watch.dart';
export 'src/services/model_bounds_reader.dart';
export 'src/services/override_service.dart';
export 'src/services/performance_repository.dart';
export 'src/services/pre_run_validation_policy.dart';
export 'src/services/program_execution_policy.dart';
export 'src/services/program_library_policy.dart';
export 'src/services/program_motion_index.dart';
export 'src/services/program_runner.dart';
export 'src/services/refused_character_findings.dart';
export 'src/services/route_drive_policy.dart';
export 'src/services/sender_paced_program_runner.dart';

// Rove-specific value objects
export 'src/value_objects/app_preferences.dart';
export 'src/value_objects/calculated_performance_metrics.dart';
export 'src/value_objects/job_session.dart';
export 'src/value_objects/jog_direction.dart';
export 'src/value_objects/link_quality.dart';
export 'src/value_objects/performance_metrics.dart';
export 'src/value_objects/performance_source.dart';
