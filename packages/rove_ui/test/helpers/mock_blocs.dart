import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

// BLoCs
class MockProfileManagementBloc
    extends MockBloc<ProfileManagementEvent, ProfileManagementState>
    implements ProfileManagementBloc {}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockHomingBloc extends MockBloc<HomingEvent, HomingState>
    implements HomingBloc {}

class MockJoggingBloc extends MockBloc<JoggingEvent, JoggingState>
    implements JoggingBloc {
  /// A jog is available unless a test says otherwise, so a widget that
  /// reads the rule renders as it does on an idle machine.
  MockJoggingBloc() {
    when(() => jogAvailable).thenReturn(true);
    when(() => jogAvailableChanges).thenAnswer((_) => const Stream.empty());
    when(() => isClosed).thenReturn(false);
  }
}

class MockFileManagementBloc
    extends MockBloc<FileManagementEvent, FileManagementState>
    implements FileManagementBloc {}

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

class MockMachineCoordinatesCubit extends MockCubit<MachineCoordinatesState>
    implements MachineCoordinatesCubit {}

class MockMachineConfigurationCubit extends MockCubit<MachineConfigurationState>
    implements MachineConfigurationCubit {}

class MockFixtureTableCubit extends MockCubit<FixtureTableState>
    implements FixtureTableCubit {}

class MockRouteManagementCubit extends MockCubit<RouteManagementState>
    implements RouteManagementCubit {}

class MockMachinePerformanceCubit extends MockCubit<MachinePerformanceState>
    implements MachinePerformanceCubit {}

class MockMachinePowerCubit extends MockCubit<MachinePowerState>
    implements MachinePowerCubit {}

class MockMachineSafetyCubit extends MockCubit<MachineSafetyState>
    implements MachineSafetyCubit {}

class MockPerformanceMonitoringBloc
    extends MockBloc<PerformanceMonitoringEvent, PerformanceMonitoringState>
    implements PerformanceMonitoringBloc {}

// Services
class MockCommunicationService extends Mock implements CommunicationService {}

class MockConsoleMessageService extends Mock implements ConsoleMessageService {}

class MockFileService extends Mock implements FileService {}

class MockOverrideService extends Mock implements OverrideService {}

class MockInlayHintSettingsCubit extends MockCubit<InlayHintSettings>
    implements InlayHintSettingsCubit {}

class MockPreRunValidationCubit extends MockCubit<PreRunValidationState>
    implements PreRunValidationCubit {}

// View-model cubits
class MockDROViewCubit extends MockCubit<DROViewState>
    implements DROViewCubit {}

class MockRunJobPanelCubit extends MockCubit<RunJobViewState>
    implements RunJobPanelCubit {}

class MockStatusBarViewCubit extends MockCubit<StatusBarViewState>
    implements StatusBarViewCubit {}

class MockMachineStatePanelCubit extends MockCubit<MachineStatePanelState>
    implements MachineStatePanelCubit {}

class MockGCodeOverlayViewCubit extends MockCubit<GCodeOverlayViewState>
    implements GCodeOverlayViewCubit {}
