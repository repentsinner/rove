/// Test-only exports for rove_application internals.
///
/// Import this barrel in root-level integration tests that need access to
/// internal types not exposed through the main `rove_application.dart` barrel.
/// Package-internal tests should import `src/` paths directly.
///
/// It also carries the memo equivalence check, which tests in every package
/// above this one share (§spec:memoized-derivations).
library;

// Internal blocs (not part of UI-facing API)
export 'src/blocs/connection/connection_bloc.dart';
export 'src/blocs/machine_state_cubit.dart';

// Internal services (not part of UI-facing API)
export 'src/services/gcode_processor.dart';
export 'src/services/machine_initialization_service.dart';
export 'src/services/machine_message_distributor.dart';
export 'src/services/machine_status_service.dart';
export 'src/services/status_report_watchdog.dart';
export 'src/services/timer_factory.dart';

// Test support shared by the packages above this one
export 'src/testing/fake_report_freshness.dart';
export 'src/testing/link_at_rest.dart';
export 'src/testing/memo_equivalence.dart';
export 'src/testing/no_machine_position.dart';

// Use cases (internal to application layer, needed by DI integration tests)
export 'src/use_cases/clearance_route_execution_use_case.dart';
export 'src/use_cases/configuration_management_use_case.dart';
export 'src/use_cases/continuous_jog_use_case.dart';
export 'src/use_cases/cutting_test_use_case.dart';
export 'src/use_cases/discrete_jog_use_case.dart';
export 'src/use_cases/file_management_use_case.dart';
export 'src/use_cases/homing_use_case.dart';
export 'src/use_cases/manage_alarm_error_metadata_use_case.dart';
export 'src/use_cases/manage_settings_use_case.dart';
export 'src/use_cases/motion_plan_error.dart';
export 'src/use_cases/probe_approach_use_case.dart';
export 'src/use_cases/profile_management_use_case.dart';
export 'src/use_cases/program_execution_use_case.dart';
export 'src/use_cases/rapid_test_use_case.dart';
export 'src/use_cases/use_cases.dart';
