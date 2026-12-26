import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:rove_infrastructure/testing.dart';

// Mock classes using mocktail
class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

/// A connection bloc a test drives through its stubbed `state` and
/// `stream`. It reads as the link's owner from those stubs, so a holder
/// keyed by the link follows the states the test names.
class MockConnectionBloc extends MockBloc<ConnectionEvent, CncConnectionState>
    implements ConnectionBloc {
  bool _linkWasOpen = false;
  int _linkGeneration = 0;

  /// Counts a generation each time the state read here opens the link. A
  /// reader that follows the stream reads every state, so it sees a
  /// generation per link.
  @override
  CncConnectionState get connectionState {
    final current = state;
    if (current.linkOpen && !_linkWasOpen) _linkGeneration++;
    _linkWasOpen = current.linkOpen;
    return current;
  }

  @override
  Stream<CncConnectionState> get connectionStateStream => stream;

  @override
  int get linkGeneration => _linkGeneration;
}

/// A jogging bloc whose jog rule lets a jog start unless a test sets
/// [jogAvailable], so a drive is refused only by what the test sets up.
class JogAvailable extends Fake implements JoggingBloc {
  @override
  bool jogAvailable = true;

  @override
  Stream<bool> get jogAvailableChanges => const Stream.empty();
}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockFixtureTableCubit extends Mock implements FixtureTableCubit {}

class MockMachineInitializationService extends Mock
    implements MachineInitializationService {}

class MockProfileManagementBloc
    extends MockBloc<ProfileManagementEvent, ProfileManagementState>
    implements ProfileManagementBloc {}

class MockStatusPoller extends Mock implements StatusPoller {}

class MockMachinePerformanceCubit extends MockCubit<MachinePerformanceState>
    implements MachinePerformanceCubit {}

class MockPinsSignalsCubit extends MockCubit<PinsSignalsState>
    implements PinsSignalsCubit {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockFileRepository extends Mock implements FileRepository {}

class MockProgramUploadClient extends Mock implements ProgramUploadClient {}

class MockAlarmErrorMetadataCubit extends Mock
    implements AlarmErrorMetadataCubit {}

/// The time [stillClock] reads.
final DateTime _stillTime = DateTime(2026);

/// A clock that stands still, for a suite that runs on real time and does
/// not test staleness. The watchdog measures staleness by its clock, so on
/// this one no report goes stale however slowly the machine runs the suite.
DateTime stillClock() => _stillTime;

/// A status report watchdog on [stillClock], following [link]. Its wake-up
/// timer still fires, and finds every report fresh.
StatusReportWatchdog stillWatchdog(ConnectionStateProvider link) =>
    StatusReportWatchdog(
      readLinkGeneration: () => link.openLinkGeneration,
      clock: stillClock,
    );

/// The real connection stack: WebSocket transport, both backends' real
/// drivers, the holder of the link's probe and session, and the
/// connection bloc, publishing to a real event journal, so a suite can
/// assert on what was reported.
class RealConnectionStack {
  /// [webSocket] defaults to a plain WebSocket transport. A suite that
  /// records what reaches the wire passes a subclass.
  ///
  /// [communication], [settings] and [userTasks] are the shared services
  /// a session's parts are built from, for a suite that builds them over
  /// this stack. A part that needs one the suite left out throws when it
  /// is first read.
  RealConnectionStack({
    required Duration handshakeTimeout,
    WebSocketTransportService? webSocket,
    CommunicationRepository Function()? communication,
    SettingsRepository Function()? settings,
    UserTasksRepository Function()? userTasks,
  }) : transport = webSocket ?? WebSocketTransportService() {
    backends = TestBackends(
      link: () => bloc,
      transport: transport,
      communication: communication,
      settings: settings,
      userTasks: userTasks,
    );
    bloc = ConnectionBloc(
      transportService: transport,
      linkSessions: sessions,
      eventJournal: journal,
      handshakeTimeout: handshakeTimeout,
    );
  }

  final WebSocketTransportService transport;

  /// Both backends' drivers. grblHAL's holds the record of outbound lines
  /// its sessions' plane and handshake share.
  late final TestBackends backends;

  /// The holder the bloc opens and closes the link through. A suite
  /// builds its ports over it, so they reach the session the bloc opened.
  LinkSessionHolder get sessions => backends.linkSessions;

  late final SessionProtocolService protocol = SessionProtocolService(
    drivers: backends.drivers,
    sessions: sessions,
  );
  final EventJournal journal = EventJournal();
  late final ConnectionBloc bloc;

  /// The tasks the connection asked the operator to review, oldest first.
  List<UserTask> get reportedTasks => [
    for (final entry in journal.state.entries) ?entry.event.attention,
  ];

  /// Register the mocktail fallbacks the stack's mock needs. Call from
  /// `setUpAll`.
  static void registerFallbacks() {
    registerFallbackValue(UserTaskSource.cncCommunication);
    registerFallbackValue(
      UserTask(
        id: 'test',
        type: .error,
        source: .cncCommunication,
        title: 'test',
        description: 'test',
        defaultAction: dismissAction,
      ),
    );
  }

  Future<void> dispose() async {
    await bloc.close();
    await journal.close();
    protocol.dispose();
  }
}

class MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {}

class MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

class MockMessageDistributor extends Mock implements MessageDistributor {}

class MockProgramDirectorySource extends Mock
    implements ProgramDirectorySource {}

class MockFileManagementUseCase extends Mock implements FileManagementUseCase {
  GCodeFile? _held;
  final _changes = StreamController<GCodeFile?>.broadcast();

  /// The program the file repository holds selected, as the use case reads
  /// it out. A stub that selects or clears sets it, and the change is
  /// announced as the repository announces it.
  GCodeFile? get held => _held;
  set held(GCodeFile? file) {
    _held = file;
    _changes.add(file);
  }

  @override
  GCodeFile? get selectedProgram => _held;

  @override
  Stream<GCodeFile?> get selectedProgramChanges => _changes.stream;
}

class MockProfileRepository extends Mock implements ProfileRepository {}

class MockHomingUseCase extends Mock implements HomingUseCase {}

class FakeHomingRequest extends Fake implements HomingRequest {}

// Test data factories
class TestDataFactory {
  static Point createMachineCoordinates({
    double x = 0.0,
    double y = 0.0,
    double z = 0.0,
    DateTime? lastUpdated,
  }) {
    return Point.xyz(x, y, z);
  }

  static MachineCoordinatesUpdated createCoordinatesUpdatedState({
    Point? workPosition,
    required Point machinePosition,
    WorkCoordinateSystem? workCoordinateSystem,
    DateTime? timestamp,
  }) {
    return MachineCoordinatesUpdated(
      workPosition: workPosition,
      machinePosition: machinePosition,
      workCoordinateSystem: workCoordinateSystem,
    );
  }
}
