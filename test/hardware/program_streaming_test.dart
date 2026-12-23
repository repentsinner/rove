@Tags(['hardware'])
library;

import 'dart:async';
import 'dart:io';

import 'package:gcode_core/gcode_core.dart' show BoundingBox, Point;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_infrastructure/src/backends/session_optional_members.dart';
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:test/test.dart';

import '../utils/empty_alarm_error_metadata.dart';
import '../utils/session_trace.dart';
import 'controller_test_fixture.dart';
import '../utils/test_backends.dart';

/// Records the planner size the runner gave the feed, then delegates.
class _RecordingStreamingFactory implements CommandStreamingServiceFactory {
  _RecordingStreamingFactory(this._delegate);

  final CommandStreamingServiceFactory _delegate;
  int? plannerBlockCapacity;

  @override
  CommandStreamingService? create({
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) {
    this.plannerBlockCapacity = plannerBlockCapacity;
    return _delegate.create(
      bufferStatusStream: bufferStatusStream,
      plannerBlockCapacity: plannerBlockCapacity,
    );
  }
}

/// How far the test square travels from its start, per axis. The machine
/// starts at its post-homing pull-off just inside the positive end of
/// travel, so negative moves of this size stay inside any envelope.
const int _squareSideMm = 5;

/// A small square in relative moves that ends where it started.
const String _program =
    'G21\n'
    'G91\n'
    '(square)\n'
    'G1 X-$_squareSideMm F600\n'
    'G1 Y-$_squareSideMm\n'
    'G1 X$_squareSideMm\n'
    'G1 Y$_squareSideMm\n'
    'G90\n';

/// @spec §spec:program-execution — a sender-paced run on a live grblHAL
/// controller: the real connection, command seam, parser, and
/// character-counting sender stream a program to completion, and the
/// runner sizes flow control from the controller's own buffer reports.
void main() {
  setUpAll(() {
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
  });

  test('streams a program to completion and returns to its start', () async {
    // Reset, unlock, and home through a raw connection, then release the
    // controller's single WebSocket for the real stack.
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
      return;
    }
    await fixture.disconnect();

    final journal = EventJournal();

    final transport = WebSocketTransportService();
    late final ConnectionBloc bloc;
    // The session's sender and check-mode validation are built over the
    // repository, which is built over the session holder.
    late final CommunicationRepositoryImpl repository;
    final backends = TestBackends(
      link: () => bloc,
      transport: transport,
      communication: () => repository,
    );
    final sessions = backends.linkSessions;
    final protocol = SessionProtocolService(
      drivers: backends.drivers,
      sessions: sessions,
    );
    final coordination = CommunicationCoordinationService(
      transportService: transport,
      protocolService: protocol,
    );
    bloc = ConnectionBloc(
      transportService: transport,
      linkSessions: sessions,
      eventJournal: journal,
      handshakeTimeout: const Duration(seconds: 5),
    );
    repository = CommunicationRepositoryImpl(
      coordinationService: coordination,
      connectionStateProvider: bloc,
      messagePlane: SessionMessagePlane(sessions: sessions),
      sessions: sessions,
    );

    // Parse everything the controller sends into domain updates, as the
    // message distributor does in the app.
    final parser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      EmptyAlarmErrorMetadata(),
      link: bloc,
      pendantMode: () => null,
    );
    final updates = StreamController<MachineUpdate>.broadcast();
    final parseSub = repository.messageStream.listen(
      (message) => parser.parse(message).forEach(updates.add),
    );

    // The sender and the record of motion are the open link's session's,
    // reached as the app reaches them.
    final streamingFactory = _RecordingStreamingFactory(
      SessionCommandStreamingServiceFactory(sessions),
    );
    final runner = SenderPacedProgramRunner(
      communicationRepository: repository,
      streamingServiceFactory: streamingFactory,
      bufferStatus: updates.stream
          .where((update) => update is BufferStatusUpdate)
          .cast<BufferStatusUpdate>(),
      readLinkGeneration: () => bloc.openLinkGeneration,
      linkMotion: SessionLinkMotionRecord(sessions),
      controllerRestarts: updates.stream.where(
        (update) => update is FirmwareWelcomeUpdate,
      ),
      transportStaleChanges: const Stream.empty(),
      readTransportStale: () => false,
      schedule: (delay, callback) => Timer(delay, callback).cancel,
    );

    // Poll status as the app does: buffer reports arrive only in status
    // reports.
    Timer? poll;

    // Records what the controller sends during the run, for the replay
    // test. Recording starts before the run, so the trace holds the
    // position the machine started from.
    final recorder = SessionTraceRecorder(
      backend: ControllerBackend.grblHal.name,
      program: _program,
    );
    StreamSubscription<String>? traceSub;

    Future<Point> machinePositionWhenIdle() async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      Point? position;
      MachineStatus? status;
      final sub = updates.stream.listen((update) {
        if (update is CoordinateUpdate && update.machinePosition != null) {
          position = update.machinePosition;
        }
        if (update is StatusUpdate) status = update.status;
      });
      try {
        while (status != MachineStatus.idle || position == null) {
          if (DateTime.now().isAfter(deadline)) {
            fail('Controller did not report Idle with a position');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        return position!;
      } finally {
        await sub.cancel();
      }
    }

    try {
      bloc.add(ConnectRequested(controllerUrl));
      await bloc.stream
          .firstWhere((state) => state is CncConnected)
          .timeout(const Duration(seconds: 10));

      poll = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => repository.sendCommand(const StatusRequestCommand()),
      );
      // The first wait drains the tail of the connection handshake, which
      // names the board and its network addresses. The trace starts after
      // it, and the second wait puts the starting position in the trace.
      await machinePositionWhenIdle();
      traceSub = coordination.messageStream.listen(recorder.message);
      final start = await machinePositionWhenIdle();

      final file = GCodeFile(
        filename: 'square.nc',
        content: _program,
        lineCount: _program.split('\n').length,
        estimatedTime: Duration.zero,
        boundingBox: BoundingBox.fromCoordinates(
          minX: -_squareSideMm.toDouble(),
          maxX: 0,
          minY: -_squareSideMm.toDouble(),
          maxY: 0,
          minZ: 0,
          maxZ: 0,
        ),
        sizeBytes: _program.length,
        status: GCodeFileStatus.ready,
      );

      final started = await runner.start(file);
      expect(started.isSuccess, isTrue);
      final plan = started.value;
      recorder.mark(runStartMark, {'totalCommands': plan.totalCommands});

      final last = await plan.progress.last.timeout(
        const Duration(seconds: 60),
      );

      // Every executable line was sent and acknowledged; the comment line
      // was never sent.
      expect(last.isComplete, isTrue);
      expect(last.errors, isEmpty);
      expect(plan.totalCommands, 7);
      expect(last.commandsAcknowledged, plan.totalCommands);

      // The planner was sized from the controller's buffer report.
      expect(streamingFactory.plannerBlockCapacity, greaterThan(0));

      // The square closes: the machine ends where it started.
      final end = await machinePositionWhenIdle();
      expect(end.x, closeTo(start.x, 0.01));
      expect(end.y, closeTo(start.y, 0.01));
      expect(end.z, closeTo(start.z, 0.01));

      recorder
        ..mark(runEndMark)
        ..writeIfRequested('grblhal_square');
    } finally {
      poll?.cancel();
      await traceSub?.cancel();
      runner.dispose();
      await parseSub.cancel();
      await updates.close();
      parser.dispose();
      if (bloc.state is CncConnected) {
        bloc.add(const DisconnectRequested());
        await bloc.stream
            .firstWhere((state) => state is CncDisconnected)
            .timeout(const Duration(seconds: 3));
      }
      await bloc.close();
      protocol.dispose();
      transport.dispose();
    }
  });
}
