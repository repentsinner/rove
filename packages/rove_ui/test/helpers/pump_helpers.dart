import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/src/app/journal_delivery.dart';
import 'package:rove_ui/src/slots/slot_registry.dart';
import 'package:rove_ui/src/theming/rove_domain_theme.dart';
import 'package:workbench_shell/workbench_shell.dart';

import 'mock_blocs.dart';

/// Default [WorkbenchTheme] for test harnesses.
final defaultTestWorkbenchTheme = WorkbenchTheme.fromVscodeColorMap(
  const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
);

/// Fixed-state stand-ins for the overlay cubit's sources. Fakes rather
/// than mocks, so [projectOverlayView] can run inside a `thenReturn`.
class _FixedFileBloc extends Fake implements FileManagementBloc {
  _FixedFileBloc(this.state);

  @override
  final FileManagementState state;

  @override
  Stream<FileManagementState> get stream => const Stream.empty();
}

class _FixedExecutionBloc extends Fake implements ProgramExecutionBloc {
  _FixedExecutionBloc(this.state);

  @override
  final ProgramExecutionState state;

  @override
  Stream<ProgramExecutionState> get stream => const Stream.empty();
}

class _FixedHintsCubit extends Fake implements InlayHintSettingsCubit {
  _FixedHintsCubit(this.state);

  @override
  final InlayHintSettings state;

  @override
  Stream<InlayHintSettings> get stream => const Stream.empty();
}

/// The overlay view the production [GCodeOverlayViewCubit] projects from
/// these source states, so widget tests render what the app would.
GCodeOverlayViewState projectOverlayView({
  FileManagementState? fileState,
  ProgramExecutionState? executionState,
  InlayHintSettings? hintSettings,
  int? revealLine,
}) {
  final cubit = GCodeOverlayViewCubit(
    fileManagementBloc: _FixedFileBloc(fileState ?? FileManagementState()),
    programExecutionBloc: _FixedExecutionBloc(
      executionState ?? const ProgramExecutionIdle(),
    ),
    inlayHintSettingsCubit: _FixedHintsCubit(
      hintSettings ?? InlayHintSettings.defaults,
    ),
  );
  if (revealLine != null) cubit.revealLine(revealLine);
  final state = cubit.state;
  unawaited(cubit.close());
  return state;
}

/// Default lifecycle states for convenience.
SystemLifecycleState disconnectedState() =>
    SystemLifecycleState(SystemLifecycle.disconnected());

SystemLifecycleState connectingState() =>
    SystemLifecycleState(SystemLifecycle.connecting());

SystemLifecycleState initializingState() =>
    SystemLifecycleState(SystemLifecycle.initializing());

SystemLifecycleState operationalIdle({bool? isHomed}) => SystemLifecycleState(
  isHomed: isHomed,
  SystemLifecycle.operational(
    capabilities: const {
      MachineCapability.canJog,
      MachineCapability.canRunProgram,
      MachineCapability.canMdi,
      MachineCapability.canSetWorkOffset,
      MachineCapability.canHome,
      MachineCapability.canOverrideFeed,
      MachineCapability.canOverrideRapid,
      MachineCapability.canOverrideSpindle,
    },
  ),
);

/// An idle machine on a backend that carries the manual spindle, coolant
/// and limit-override commands, as LinuxCNC does.
SystemLifecycleState operationalWithManualControls() => SystemLifecycleState(
  SystemLifecycle.operational(
    capabilities: const {
      MachineCapability.canJog,
      MachineCapability.canManualSpindle,
      MachineCapability.canManualCoolant,
      MachineCapability.canOverrideLimits,
    },
  ),
);

SystemLifecycleState operationalAlarm({int? alarmCode}) => SystemLifecycleState(
  SystemLifecycle.operational(
    safetyState: SafetyAlarm(code: alarmCode),
    capabilities: const {
      MachineCapability.canClearAlarm,
      MachineCapability.canHome,
    },
  ),
);

/// A machine running a program, offering what a controller offers then:
/// the pause, the abort and the overrides.
SystemLifecycleState operationalRunning() => SystemLifecycleState(
  SystemLifecycle.operational(
    activityState: const ActivityExecuting(context: ExecutionContext.program),
    capabilities: const {
      MachineCapability.canPause,
      MachineCapability.canAbort,
      MachineCapability.canOverrideFeed,
      MachineCapability.canOverrideRapid,
      MachineCapability.canOverrideSpindle,
    },
  ),
);

SystemLifecycleState operationalJogging() => SystemLifecycleState(
  SystemLifecycle.operational(activityState: const ActivityJogging()),
);

/// Default JogSettings for tests.
JogSettings defaultJogSettings() => JogSettings(
  selectedDistance: Distance.mm(1.0),
  selectedZDistance: Distance.mm(1.0),
  selectedRatePercent: 1.0,
  mode: .discrete,
);

/// Pumps [child] inside a MaterialApp with all required BlocProviders
/// and service mocks for the session_initialization and run_job widgets.
///
/// Returns the mocks for test assertions/overrides.
Future<WidgetTestHarness> pumpWithProviders(
  WidgetTester tester,
  Widget child, {
  MockSystemLifecycleCubit? lifecycleCubit,
  MockProfileManagementBloc? profileBloc,
  MockHomingBloc? homingBloc,
  MockJoggingBloc? joggingBloc,
  MockMachineCoordinatesCubit? coordinatesCubit,
  MockMachineConfigurationCubit? configurationCubit,
  MockFixtureTableCubit? fixtureTableCubit,
  MockRouteManagementCubit? routeManagementCubit,
  MockFileManagementBloc? fileManagementBloc,
  MockProgramExecutionBloc? programExecutionBloc,
  MockMachinePerformanceCubit? machinePerformanceCubit,
  MockMachinePowerCubit? machinePowerCubit,
  MockMachineSafetyCubit? machineSafetyCubit,
  MockCommunicationService? communicationService,
  MockFileService? fileService,
  MockOverrideService? overrideService,
  MockInlayHintSettingsCubit? inlayHintSettingsCubit,
  MockPreRunValidationCubit? preRunValidationCubit,
  MockRunJobPanelCubit? runJobPanelCubit,
  MockMachineStatePanelCubit? machineStatePanelCubit,
  MockGCodeOverlayViewCubit? gCodeOverlayViewCubit,
  SlotRegistry? slotRegistry,
  ClearanceRouteExecutionUseCase? clearanceRouteExecutionUseCase,
  WorkbenchTheme? workbenchTheme,
  NotificationService? notificationService,
  EventJournal? eventJournal,
}) async {
  final lc = lifecycleCubit ?? MockSystemLifecycleCubit();
  final profile = profileBloc ?? MockProfileManagementBloc();
  final homing = homingBloc ?? MockHomingBloc();
  final jogging = joggingBloc ?? MockJoggingBloc();
  final coords = coordinatesCubit ?? MockMachineCoordinatesCubit();
  final config = configurationCubit ?? MockMachineConfigurationCubit();
  final fixtures = fixtureTableCubit ?? MockFixtureTableCubit();
  final routes = routeManagementCubit ?? MockRouteManagementCubit();
  final files = fileManagementBloc ?? MockFileManagementBloc();
  final execution = programExecutionBloc ?? MockProgramExecutionBloc();
  final perf = machinePerformanceCubit ?? MockMachinePerformanceCubit();
  final power = machinePowerCubit ?? MockMachinePowerCubit();
  final safety = machineSafetyCubit ?? MockMachineSafetyCubit();
  final commDirect = communicationService ?? MockCommunicationService();
  final fileSvc = fileService ?? MockFileService();
  final overrideSvc = overrideService ?? MockOverrideService();
  final inlayHints = inlayHintSettingsCubit ?? MockInlayHintSettingsCubit();
  final validation = preRunValidationCubit ?? MockPreRunValidationCubit();
  final runJob = runJobPanelCubit ?? MockRunJobPanelCubit();
  final machineStatePanel =
      machineStatePanelCubit ?? MockMachineStatePanelCubit();
  final gCodeOverlayView = gCodeOverlayViewCubit ?? MockGCodeOverlayViewCubit();

  // Default states if not pre-configured
  if (lifecycleCubit == null) {
    when(() => lc.state).thenReturn(disconnectedState());
    when(() => lc.stream).thenAnswer((_) => const Stream.empty());
  }
  if (profileBloc == null) {
    when(() => profile.state).thenReturn(const ProfileManagementInitial());
    when(() => profile.stream).thenAnswer((_) => const Stream.empty());
  }
  if (homingBloc == null) {
    when(() => homing.state).thenReturn(const HomingIdle());
    when(() => homing.stream).thenAnswer((_) => const Stream.empty());
  }
  if (joggingBloc == null) {
    when(
      () => jogging.state,
    ).thenReturn(JoggingReady(settings: JogSettings.defaultSettings));
    when(() => jogging.stream).thenAnswer((_) => const Stream.empty());
  }
  if (coordinatesCubit == null) {
    when(() => coords.state).thenReturn(const MachineCoordinatesInitial());
    when(() => coords.stream).thenAnswer((_) => const Stream.empty());
  }
  if (configurationCubit == null) {
    when(() => config.state).thenReturn(const MachineConfigurationInitial());
    when(() => config.stream).thenAnswer((_) => const Stream.empty());
  }
  if (fixtureTableCubit == null) {
    when(() => fixtures.state).thenReturn(FixtureTableState());
    when(() => fixtures.stream).thenAnswer((_) => const Stream.empty());
  }
  if (routeManagementCubit == null) {
    when(() => routes.state).thenReturn(const RouteManagementInitial());
    when(() => routes.stream).thenAnswer((_) => const Stream.empty());
  }
  if (fileManagementBloc == null) {
    when(() => files.state).thenReturn(FileManagementState());
    when(() => files.stream).thenAnswer((_) => const Stream.empty());
  }
  if (programExecutionBloc == null) {
    when(() => execution.state).thenReturn(const ProgramExecutionIdle());
    when(() => execution.stream).thenAnswer((_) => const Stream.empty());
  }
  if (machinePerformanceCubit == null) {
    when(() => perf.state).thenReturn(const MachinePerformanceInitial());
    when(() => perf.stream).thenAnswer((_) => const Stream.empty());
  }
  if (machinePowerCubit == null) {
    when(() => power.state).thenReturn(const MachinePowerUnavailable());
    when(() => power.stream).thenAnswer((_) => const Stream.empty());
  }
  if (machineSafetyCubit == null) {
    when(() => safety.state).thenReturn(const MachineSafetyInitial());
    when(() => safety.stream).thenAnswer((_) => const Stream.empty());
  }
  if (inlayHintSettingsCubit == null) {
    when(() => inlayHints.state).thenReturn(InlayHintSettings.defaults);
    when(() => inlayHints.stream).thenAnswer((_) => const Stream.empty());
  }
  if (preRunValidationCubit == null) {
    when(() => validation.state).thenReturn(const PreRunValidationIdle());
    when(() => validation.stream).thenAnswer((_) => const Stream.empty());
  }
  // Derive RunJobPanelCubit default state from the individual mocks, with
  // the start verdict the execution bloc's policy gives for them.
  if (runJobPanelCubit == null) {
    final lcState = lc.state;
    final lifecycle = lcState.lifecycle;
    when(() => runJob.state).thenReturn(
      RunJobViewState(
        selectedFile: files.state.selectedFile,
        programExecutionState: execution.state,
        capabilities: lifecycle.capabilities,
        startRefusal: ProgramExecutionPolicy.refuseStart(
          phase: runPhaseOf(execution.state),
          configurationOwed: lcState.initializationOwed,
          reportInches: switch (config.state) {
            MachineConfigurationUpdated(:final configuration) =>
              configuration.reportInches ?? false,
            _ => false,
          },
          canRunProgram:
              (lifecycle is SystemLifecycleOperational &&
                  lifecycle.capabilities.contains(
                    MachineCapability.canRunProgram,
                  )) ||
              lcState.withheldCapabilities.contains(
                MachineCapability.canRunProgram,
              ),
          jogActive: false,
          selectedProgram: null,
          validatedProgram: null,
          validationBlocksStart: validation.state.startBlocked,
        ),
      ),
    );
    when(() => runJob.stream).thenAnswer((_) => const Stream.empty());
  }
  if (machineStatePanelCubit == null) {
    when(() => machineStatePanel.state).thenReturn(
      MachineStatePanelState(
        lifecycle: lc.state,
        coordinates: coords.state,
        performance: perf.state,
        safety: const MachineSafetyInitial(),
        settings: const SettingsManagementInitial(),
        configuration: const MachineConfigurationInitial(),
        systemInfo: const MachineSystemInfoInitial(),
      ),
    );
    when(
      () => machineStatePanel.stream,
    ).thenAnswer((_) => const Stream.empty());
  }
  if (gCodeOverlayViewCubit == null) {
    when(() => gCodeOverlayView.state).thenReturn(
      projectOverlayView(
        fileState: files.state,
        executionState: execution.state,
        hintSettings: inlayHints.state,
      ),
    );
    when(() => gCodeOverlayView.stream).thenAnswer((_) => const Stream.empty());
  }
  // Stub CommunicationService.connectionStateStream (used by widgets
  // that haven't yet been migrated to SystemLifecycleCubit).
  if (communicationService == null) {
    when(() => commDirect.connectionStateStream).thenAnswer(
      (_) => Stream<CncConnectionState>.value(const CncDisconnected()),
    );
  }

  final registryToUse = slotRegistry ?? const SlotRegistry.empty();

  final effectiveTheme = workbenchTheme ?? defaultTestWorkbenchTheme;
  final notifications = notificationService ?? NotificationService();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        extensions: <ThemeExtension>[
          effectiveTheme,
          RoveDomainTheme.defaults(),
        ],
      ),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<SystemLifecycleCubit>.value(value: lc),
          BlocProvider<ProfileManagementBloc>.value(value: profile),
          BlocProvider<HomingBloc>.value(value: homing),
          BlocProvider<JoggingBloc>.value(value: jogging),
          BlocProvider<MachineCoordinatesCubit>.value(value: coords),
          BlocProvider<MachineConfigurationCubit>.value(value: config),
          BlocProvider<FixtureTableCubit>.value(value: fixtures),
          BlocProvider<RouteManagementCubit>.value(value: routes),
          BlocProvider<FileManagementBloc>.value(value: files),
          BlocProvider<ProgramExecutionBloc>.value(value: execution),
          BlocProvider<MachinePerformanceCubit>.value(value: perf),
          BlocProvider<MachinePowerCubit>.value(value: power),
          BlocProvider<InlayHintSettingsCubit>.value(value: inlayHints),
          BlocProvider<PreRunValidationCubit>.value(value: validation),
          BlocProvider<RunJobPanelCubit>.value(value: runJob),
          BlocProvider<MachineStatePanelCubit>.value(value: machineStatePanel),
          BlocProvider<GCodeOverlayViewCubit>.value(value: gCodeOverlayView),
          BlocProvider<MachineSafetyCubit>.value(value: safety),
          BlocProvider<EventJournal>.value(
            value: eventJournal ?? EventJournal(),
          ),
        ],
        child: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<CommunicationService>.value(value: commDirect),
            RepositoryProvider<FileService>.value(value: fileSvc),
            RepositoryProvider<OverrideService>.value(value: overrideSvc),
            RepositoryProvider<SlotRegistry>.value(value: registryToUse),
            if (clearanceRouteExecutionUseCase != null)
              RepositoryProvider<ClearanceRouteExecutionUseCase>.value(
                value: clearanceRouteExecutionUseCase,
              ),
          ],
          // NotificationService is a ChangeNotifier so it needs
          // ChangeNotifierProvider rather than RepositoryProvider.
          child: ChangeNotifierProvider<NotificationService>.value(
            value: notifications,
            child: Scaffold(body: JournalDelivery(child: child)),
          ),
        ),
      ),
    ),
  );

  return WidgetTestHarness(
    lifecycleCubit: lc,
    profileBloc: profile,
    homingBloc: homing,
    joggingBloc: jogging,
    coordinatesCubit: coords,
    fixtureTableCubit: fixtures,
    routeManagementCubit: routes,
    fileManagementBloc: files,
    programExecutionBloc: execution,
    machinePerformanceCubit: perf,
    machineSafetyCubit: safety,
    communicationService: commDirect,
    fileService: fileSvc,
    overrideService: overrideSvc,
    inlayHintSettingsCubit: inlayHints,
    preRunValidationCubit: validation,
    machineStatePanelCubit: machineStatePanel,
    gCodeOverlayViewCubit: gCodeOverlayView,
  );
}

/// The [TextButton] a [SegmentedButton] renders for the segment whose
/// label is [label]. A segment's enabled state is its button's
/// `onPressed`; tap the label text to select it.
TextButton segmentByLabel(WidgetTester tester, String label) {
  return tester.widget<TextButton>(
    find.ancestor(of: find.text(label), matching: find.byType(TextButton)),
  );
}

class WidgetTestHarness {
  final MockSystemLifecycleCubit lifecycleCubit;
  final MockProfileManagementBloc profileBloc;
  final MockHomingBloc homingBloc;
  final MockJoggingBloc joggingBloc;
  final MockMachineCoordinatesCubit coordinatesCubit;
  final MockFixtureTableCubit fixtureTableCubit;
  final MockRouteManagementCubit routeManagementCubit;
  final MockFileManagementBloc fileManagementBloc;
  final MockProgramExecutionBloc programExecutionBloc;
  final MockMachinePerformanceCubit machinePerformanceCubit;
  final MockMachineSafetyCubit machineSafetyCubit;
  final MockCommunicationService communicationService;
  final MockFileService fileService;
  final MockOverrideService overrideService;
  final MockInlayHintSettingsCubit inlayHintSettingsCubit;
  final MockPreRunValidationCubit preRunValidationCubit;
  final MockMachineStatePanelCubit machineStatePanelCubit;
  final MockGCodeOverlayViewCubit gCodeOverlayViewCubit;

  const WidgetTestHarness({
    required this.lifecycleCubit,
    required this.profileBloc,
    required this.homingBloc,
    required this.joggingBloc,
    required this.coordinatesCubit,
    required this.fixtureTableCubit,
    required this.routeManagementCubit,
    required this.fileManagementBloc,
    required this.programExecutionBloc,
    required this.machinePerformanceCubit,
    required this.machineSafetyCubit,
    required this.communicationService,
    required this.fileService,
    required this.overrideService,
    required this.inlayHintSettingsCubit,
    required this.preRunValidationCubit,
    required this.machineStatePanelCubit,
    required this.gCodeOverlayViewCubit,
  });
}
