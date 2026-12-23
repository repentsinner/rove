import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../layouts/vscode_layout.dart';
import '../slots/slot_registry.dart';
import '../views/visualizer.dart';
import 'journal_delivery.dart';
import 'window_attention.dart';

final GetIt _getIt = GetIt.instance;

final _log = Logger('AppIntegrationLayer');

/// App Integration Layer — thin provider shell.
///
/// Provides BLoC/service instances to the widget tree via
/// [MultiRepositoryProvider] and [MultiBlocProvider]. Lifecycle
/// orchestration (post-connect commands, fixture labels) is handled by
/// [SystemLifecycleCubit].
class AppIntegrationLayer extends StatefulWidget {
  const AppIntegrationLayer({required this.buildRendererView, super.key});

  /// Builds the bound renderer's view, which the [Visualizer] shows. The
  /// shell's composition root supplies it from its renderer implementation
  /// (§spec:renderer-interface).
  final ValueGetter<Widget> buildRendererView;

  @override
  State<AppIntegrationLayer> createState() => _AppIntegrationLayerState();
}

class _AppIntegrationLayerState extends State<AppIntegrationLayer> {
  // The layout hosts the 3D view as a leaf, so a Visualizer rebuild never
  // rebuilds the shell, and built once it is skipped on this state's own
  // rebuilds, as a const layout was (§spec:widget-rebuild-scope).
  late final _layout = VSCodeLayout(
    visualizerRenderer: Visualizer(buildView: widget.buildRendererView),
  );

  @override
  void initState() {
    super.initState();

    // Start init service lifecycle management via the cubit
    _startInitServiceLifecycle();

    // Trigger initial state analysis after the widget is built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _triggerInitialStateAnalysis();
    });
  }

  /// Initialize BLoC connections and trigger initial state analysis
  void _triggerInitialStateAnalysis() {
    // Initialize focused BLoCs (use GetIt — context.read cannot see
    // providers declared inside this widget's own build method).
    _getIt<AlarmErrorMetadataCubit>().initialize();
  }

  /// Start init service lifecycle management via SystemLifecycleCubit.
  void _startInitServiceLifecycle() {
    try {
      final lifecycleCubit = _getIt<SystemLifecycleCubit>();
      lifecycleCubit.startInitServiceLifecycle();
    } on Exception catch (error) {
      _log.severe('Failed to start init service lifecycle: $error');
    }
  }

  @override
  void dispose() {
    // Stop the init service lifecycle via cubit
    try {
      final lifecycleCubit = _getIt<SystemLifecycleCubit>();
      lifecycleCubit.stopInitServiceLifecycle();
    } on Exception catch (error) {
      _log.warning('Failed to stop init service lifecycle: $error');
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<NotificationService>.value(
      // Notification center (SPEC §spec:notification-center, workbench_shell §10) — the
      // service is a ChangeNotifier so `RepositoryProvider` would
      // assert. Hosted at the integration layer so every descendant
      // (sidebars, panels, dialogs) reads the same instance via
      // `context.read<NotificationService>()`.
      value: _getIt<NotificationService>(),
      child: MultiRepositoryProvider(
        providers: [
          RepositoryProvider.value(value: _getIt<CncSceneRendererBackend>()),
          RepositoryProvider.value(value: _getIt<CameraDirectorService>()),
          RepositoryProvider.value(value: _getIt<SceneManager>()),
          RepositoryProvider.value(value: _getIt<CommunicationService>()),
          RepositoryProvider.value(value: _getIt<FileService>()),
          RepositoryProvider.value(value: _getIt<ConsoleMessageService>()),
          RepositoryProvider<LogBuffer>.value(value: _getIt<LogBuffer>()),
          // The edition's slot registry, bound at the shell's composition
          // root (§spec:extension-model).
          RepositoryProvider<SlotRegistry>.value(value: _getIt<SlotRegistry>()),
          RepositoryProvider<ClearanceRouteExecutionUseCase>.value(
            value: _getIt<ClearanceRouteExecutionUseCase>(),
          ),
          RepositoryProvider.value(
            value: _getIt<ConfigurationManagementUseCase>(),
          ),
          RepositoryProvider<OverrideService>.value(
            value: _getIt<OverrideService>(),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            // Feature blocs (moved from app root to lowest common ancestor)
            BlocProvider.value(value: _getIt<FileManagementBloc>()),
            BlocProvider.value(value: _getIt<ProfileManagementBloc>()),
            BlocProvider.value(value: _getIt<UserTasksCubit>()),
            BlocProvider.value(value: _getIt<HistoryViewCubit>()),
            BlocProvider.value(value: _getIt<MachineCoordinatesCubit>()),
            BlocProvider.value(value: _getIt<MachinePerformanceCubit>()),
            BlocProvider.value(value: _getIt<MachinePowerCubit>()),
            BlocProvider.value(value: _getIt<JoggingBloc>()),
            BlocProvider.value(value: _getIt<ProgramExecutionBloc>()),
            BlocProvider.value(value: _getIt<RouteManagementCubit>()),
            BlocProvider.value(value: _getIt<SettingsManagementCubit>()),
            BlocProvider.value(value: _getIt<AlarmErrorMetadataCubit>()),
            BlocProvider.value(value: _getIt<FixtureTableCubit>()),
            BlocProvider.value(value: _getIt<GuidanceCubit>()),
            BlocProvider.value(value: _getIt<InlayHintSettingsCubit>()),
            BlocProvider.value(value: _getIt<PreRunValidationCubit>()),
            // View-model cubits
            BlocProvider.value(value: _getIt<DROViewCubit>()),
            BlocProvider.value(value: _getIt<RunJobPanelCubit>()),
            BlocProvider.value(value: _getIt<StatusBarViewCubit>()),
            // Existing providers
            BlocProvider.value(value: _getIt<PerformanceMonitoringBloc>()),
            BlocProvider.value(value: _getIt<SystemLifecycleCubit>()),
            // Focused cubits for DDD architecture
            BlocProvider.value(value: _getIt<MachineSystemInfoCubit>()),
            BlocProvider.value(value: _getIt<MachineSafetyCubit>()),
            BlocProvider.value(value: _getIt<MachineConfigurationCubit>()),
            BlocProvider.value(value: _getIt<HomingBloc>()),
            // View-model cubits
            BlocProvider.value(value: _getIt<MachineStatePanelCubit>()),
            BlocProvider.value(value: _getIt<PinnedStatusItemsCubit>()),
            BlocProvider.value(value: _getIt<PinnedSamplesCubit>()),
            BlocProvider.value(value: _getIt<GCodeOverlayViewCubit>()),
            // The single entry point for operator events (§spec:event-journal).
            BlocProvider.value(value: _getIt<EventJournal>()),
          ],
          child: JournalDelivery(
            attention: _getIt.isRegistered<WindowAttention>()
                ? _getIt<WindowAttention>()
                : const NoWindowAttention(),
            child: _layout,
          ),
        ),
      ),
    );
  }
}
