// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// coverage:ignore-file

// ignore_for_file: no_leading_underscores_for_library_prefixes

import 'dart:async' as _i687;

import 'package:cnc_machine_domain/cnc_machine_domain.dart' as _i2;
import 'package:injectable/injectable.dart' as _i526;
import 'package:rove_application/rove_application.dart' as _i727;
import 'package:rove_presentation/src/di/presentation_module.dart' as _i890;
import 'package:rove_presentation/src/dro_view/dro_view_cubit.dart' as _i777;
import 'package:rove_presentation/src/gcode_overlay_view/gcode_overlay_view_cubit.dart'
    as _i1042;
import 'package:rove_presentation/src/history/history_view_cubit.dart' as _i189;
import 'package:rove_presentation/src/inlay_hint_settings/inlay_hint_settings_cubit.dart'
    as _i330;
import 'package:rove_presentation/src/machine_state_panel/machine_state_panel_cubit.dart'
    as _i637;
import 'package:rove_presentation/src/pinned_samples/pinned_samples_cubit.dart'
    as _i815;
import 'package:rove_presentation/src/run_job_view/run_job_view_cubit.dart'
    as _i232;
import 'package:rove_presentation/src/status_bar_view/status_bar_view_cubit.dart'
    as _i68;
import 'package:rove_presentation/src/user_tasks/user_tasks_cubit.dart'
    as _i377;

class RovePresentationPackageModule extends _i526.MicroPackageModule {
  // initializes the registration of main-scope dependencies inside of GetIt
  @override
  _i687.FutureOr<void> init(_i526.GetItHelper gh) {
    final presentationModule = _$PresentationModule();
    gh.lazySingleton<_i330.InlayHintSettingsCubit>(
      () => presentationModule.inlayHintSettingsCubit(),
    );
    gh.lazySingleton<_i637.MachineStatePanelCubit>(
      () => presentationModule.machineStatePanelCubit(
        gh<_i727.SystemLifecycleCubit>(),
        gh<_i727.MachineCoordinatesCubit>(),
        gh<_i727.MachinePerformanceCubit>(),
        gh<_i727.MachineSafetyCubit>(),
        gh<_i727.SettingsManagementCubit>(),
        gh<_i727.MachineConfigurationCubit>(),
        gh<_i727.MachineSystemInfoCubit>(),
        gh<_i727.PinsSignalsCubit>(),
        gh<_i727.ReportFreshness>(),
      ),
    );
    gh.lazySingleton<_i815.PinnedSamplesCubit>(
      () => _i815.PinnedSamplesCubit(
        gh<_i2.MessageDistributor>(),
        gh<_i2.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i377.UserTasksCubit>(
      () => presentationModule.userTasksCubit(
        gh<_i2.UserTasksRepository>(),
        gh<_i727.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i189.HistoryViewCubit>(
      () => presentationModule.historyViewCubit(gh<_i727.EventJournal>()),
    );
    gh.lazySingleton<_i232.RunJobPanelCubit>(
      () => presentationModule.runJobPanelCubit(
        gh<_i727.FileManagementBloc>(),
        gh<_i727.ProgramExecutionBloc>(),
        gh<_i727.SystemLifecycleCubit>(),
        gh<_i727.MachineConfigurationCubit>(),
        gh<_i727.SceneManager>(),
      ),
    );
    gh.lazySingleton<_i1042.GCodeOverlayViewCubit>(
      () => presentationModule.gCodeOverlayViewCubit(
        gh<_i727.FileManagementBloc>(),
        gh<_i727.ProgramExecutionBloc>(),
        gh<_i330.InlayHintSettingsCubit>(),
      ),
    );
    gh.lazySingleton<_i777.DROViewCubit>(
      () => presentationModule.droViewCubit(
        gh<_i727.MachineCoordinatesCubit>(),
        gh<_i727.MachinePerformanceCubit>(),
        gh<_i727.SystemLifecycleCubit>(),
        gh<_i727.FixtureTableCubit>(),
        gh<_i727.ReportFreshness>(),
      ),
    );
    gh.lazySingleton<_i68.StatusBarViewCubit>(
      () => presentationModule.statusBarViewCubit(
        gh<_i727.SystemLifecycleCubit>(),
        gh<_i727.PerformanceMonitoringBloc>(),
        gh<_i727.MachinePerformanceCubit>(),
        gh<_i727.MachineSystemInfoCubit>(),
      ),
    );
  }
}

class _$PresentationModule extends _i890.PresentationModule {}
