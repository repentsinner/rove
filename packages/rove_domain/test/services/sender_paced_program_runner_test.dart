import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_domain/testing.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockCommandStreamingServiceFactory extends Mock
    implements CommandStreamingServiceFactory {}

class MockCommandStreamingService extends Mock
    implements CommandStreamingService {}

/// A check-mode service that keeps the lines it was asked to validate and
/// accepts every one.
class _RecordingCheckMode implements CheckModeValidationService {
  List<String>? validated;

  @override
  Future<CheckModeReport> validate(List<String> commands) async {
    validated = commands;
    return CheckModeReport(
      results: [
        for (var i = 0; i < commands.length; i++)
          CheckModeLineResult(lineIndex: i, ok: true),
      ],
    );
  }

  @override
  Future<void> cancel() async {}
}

typedef _BufferReport = ({int plannerBlocksAvailable, int rxBytesAvailable});

/// @spec §spec:program-execution — a sender-paced run sizes its flow
/// control from the controller's own buffer reports. The runner reads
/// them itself; nothing above the seam assembles sender telemetry.
void main() {
  late MockCommandStreamingServiceFactory factory;
  late MockCommandStreamingService streamingService;
  late StreamController<BufferStatusUpdate> bufferStatus;
  late FakeConnectionStateProvider link;
  late MockCommunicationRepository communication;
  late SenderPacedProgramRunner runner;

  final file = GCodeFile(
    filename: 'part.nc',
    content: 'G0 X1\nG1 X2',
    lineCount: 2,
    estimatedTime: Duration.zero,
    boundingBox: BoundingBox.fromCoordinates(
      minX: 0,
      maxX: 2,
      minY: 0,
      maxY: 0,
      minZ: 0,
      maxZ: 0,
    ),
    sizeBytes: 11,
    status: GCodeFileStatus.ready,
  );

  /// The arguments the runner created its streaming service with.
  ({int? plannerBlockCapacity, Stream<_BufferReport>? reports}) createdWith() {
    final captured = verify(
      () => factory.create(
        bufferStatusStream: captureAny(named: 'bufferStatusStream'),
        plannerBlockCapacity: captureAny(named: 'plannerBlockCapacity'),
      ),
    ).captured;
    return (
      reports: captured[0] as Stream<_BufferReport>?,
      plannerBlockCapacity: captured[1] as int?,
    );
  }

  setUpAll(() {
    registerFallbackValue(const SoftResetCommand());
    registerFallbackValue(MessageOrigin.system);
  });

  setUp(() {
    factory = MockCommandStreamingServiceFactory();
    streamingService = MockCommandStreamingService();
    when(() => streamingService.isFlowHeld).thenReturn(false);
    bufferStatus = StreamController<BufferStatusUpdate>.broadcast(sync: true);
    link = FakeConnectionStateProvider.opened();
    communication = MockCommunicationRepository();
    when(() => communication.controllerStartCount).thenReturn(0);
    when(
      () => factory.create(
        bufferStatusStream: any(named: 'bufferStatusStream'),
        plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
      ),
    ).thenReturn(streamingService);
    when(
      () => streamingService.streamProgram(
        any(),
        lineIndices: any(named: 'lineIndices'),
      ),
    ).thenAnswer((_) => const Stream<StreamingProgress>.empty());
    runner = SenderPacedProgramRunner(
      communicationRepository: communication,
      streamingServiceFactory: factory,
      bufferStatus: bufferStatus.stream,
      readLinkGeneration: () => link.openLinkGeneration,
      linkMotion: FakeLinkMotionRecord(),
      controllerRestarts: const Stream.empty(),
      transportStaleChanges: const Stream.empty(),
      readTransportStale: () => false,
      schedule: (delay, callback) => () {},
    );
  });

  tearDown(() async {
    runner.dispose();
    await bufferStatus.close();
    await link.close();
  });

  /// @spec §spec:backend-seam — the sender is an optional member of the
  /// open link's session, so the run handles its absence.
  group('with no sender to feed the program through', () {
    setUp(() {
      when(
        () => factory.create(
          bufferStatusStream: any(named: 'bufferStatusStream'),
          plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
        ),
      ).thenReturn(null);
    });

    test('refuses the start and says no controller is there to feed', () async {
      final started = await runner.start(file);

      expect(started.isFailure, isTrue);
      expect(started.error.type, ProgramErrorType.machineNotReady);
      expect(
        started.error.message,
        'No controller that is fed its program line by line is connected',
      );
    });

    test('starts no run', () async {
      final statuses = <RunStatus>[];
      final sub = runner.statusChanges.listen(statuses.add);

      await runner.start(file);

      expect(runner.status, isA<RunNotRunning>());
      expect(runner.excludesJog, isFalse);
      expect(statuses, isEmpty);
      await sub.cancel();
    });

    test('leaves the next start to run, once a sender is there', () async {
      await runner.start(file);
      when(
        () => factory.create(
          bufferStatusStream: any(named: 'bufferStatusStream'),
          plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
        ),
      ).thenReturn(streamingService);

      final started = await runner.start(file);

      expect(started.isSuccess, isTrue);
      expect(runner.status, isA<RunRunning>());
    });
  });

  test('sizes the planner from the latest report', () async {
    bufferStatus
      ..add(
        const BufferStatusUpdate(
          plannerBlocksAvailable: 30,
          rxBytesAvailable: 900,
        ),
      )
      ..add(
        const BufferStatusUpdate(
          plannerBlocksAvailable: 35,
          rxBytesAvailable: 1023,
        ),
      );

    await runner.start(file);

    expect(createdWith().plannerBlockCapacity, 35);
  });

  test('forgets a controller\'s planner size when the link closes', () async {
    bufferStatus.add(
      const BufferStatusUpdate(
        plannerBlocksAvailable: 35,
        rxBytesAvailable: 1023,
      ),
    );
    link
      ..emit(const CncDisconnected())
      ..emit(
        const CncConnected(
          url: FakeConnectionStateProvider.openedUrl,
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
    // Another controller, with a smaller planner.
    bufferStatus.add(
      const BufferStatusUpdate(
        plannerBlocksAvailable: 15,
        rxBytesAvailable: 127,
      ),
    );

    await runner.start(file);

    expect(createdWith().plannerBlockCapacity, 15);
  });

  test('with the link closed since the last report, infers nothing from '
      'the planner', () async {
    bufferStatus.add(
      const BufferStatusUpdate(
        plannerBlocksAvailable: 35,
        rxBytesAvailable: 1023,
      ),
    );
    link.emit(const CncDisconnected());

    await runner.start(file);

    expect(createdWith().plannerBlockCapacity, isNull);
  });

  test('feeds later buffer reports to the streaming service', () async {
    bufferStatus.add(
      const BufferStatusUpdate(
        plannerBlocksAvailable: 35,
        rxBytesAvailable: 1023,
      ),
    );
    await runner.start(file);
    final reports = <_BufferReport>[];
    final sub = createdWith().reports!.listen(reports.add);

    bufferStatus.add(
      const BufferStatusUpdate(
        plannerBlocksAvailable: 12,
        rxBytesAvailable: 400,
      ),
    );

    expect(reports, [(plannerBlocksAvailable: 12, rxBytesAvailable: 400)]);
    await sub.cancel();
  });

  test('stops following the buffer reports once disposed', () {
    expect(bufferStatus.hasListener, isTrue);

    runner.dispose();

    expect(bufferStatus.hasListener, isFalse);
  });

  /// @spec §spec:derived-state — the planner size is a fact of the link it
  /// was reported on, keyed by the link generation
  test('reads a planner size of the last link as unreported on the next, '
      'with no close seen', () async {
    bufferStatus.add(
      const BufferStatusUpdate(
        plannerBlocksAvailable: 35,
        rxBytesAvailable: 1023,
      ),
    );
    // The link is replaced while nothing listens to its states.
    final replaced = FakeConnectionStateProvider()
      ..emit(
        const CncConnected(
          url: FakeConnectionStateProvider.openedUrl,
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      )
      ..emit(const CncDisconnected())
      ..emit(
        const CncConnected(
          url: FakeConnectionStateProvider.openedUrl,
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
    link = replaced;

    await runner.start(file);

    expect(createdWith().plannerBlockCapacity, isNull);
  });

  test('with no buffer report yet, infers nothing from the planner', () async {
    await runner.start(file);

    final created = createdWith();
    expect(created.plannerBlockCapacity, isNull);
    expect(created.reports, isNull);
  });

  /// @spec §spec:pre-run-validation — the program check mode validated is
  /// the one that runs
  test('streams exactly the lines check-mode validation fed', () async {
    // Comments, blank lines, carriage returns and a character outside
    // ASCII inside a comment: everything the sender reshapes.
    final program = GCodeFile(
      filename: 'part.nc',
      content:
          '(Ø6 mm endmill)\r\nG21 G90\r\n\r\nG0 X1 ; rapid\r\n'
          'G1 X2 (25°) F100\r\nM30\r\n',
      lineCount: 6,
      estimatedTime: Duration.zero,
      boundingBox: file.boundingBox,
      sizeBytes: 0,
      status: GCodeFileStatus.ready,
    );
    final checkMode = _RecordingCheckMode();
    await CheckModeProgramValidator(checkMode).validate(program);

    await runner.start(program);

    final streamed = verify(
      () => streamingService.streamProgram(
        captureAny(),
        lineIndices: any(named: 'lineIndices'),
      ),
    ).captured.single;
    expect(checkMode.validated, isNotEmpty);
    expect(streamed, checkMode.validated);
  });

  /// @spec §spec:program-execution — a sender-paced run ends at the first
  /// line the controller refuses, and the controller is reset
  group('when the controller refuses a line of the run', () {
    late StreamController<StreamingProgress> feed;

    setUp(() {
      feed = StreamController<StreamingProgress>();
      when(
        () => streamingService.streamProgram(
          any(),
          lineIndices: any(named: 'lineIndices'),
        ),
      ).thenAnswer((_) => feed.stream);
      when(
        () => communication.sendCommand(any(), origin: any(named: 'origin')),
      ).thenAnswer((_) async => true);
    });

    // Not awaited: a feed no run listened to never delivers its close, and
    // a test whose start failed would wait on it forever.
    tearDown(() => unawaited(feed.close()));

    test('stops the feed, resets the controller, and passes the refusal '
        'on', () async {
      final plan = (await runner.start(file)).value;
      final errors = <Object>[];
      final sub = plan.progress.listen((_) {}, onError: errors.add);

      feed.addError(const ProgramLineRefused(lineIndex: 1, errorCode: 20));
      await Future<void>.delayed(Duration.zero);

      expect(errors, [const ProgramLineRefused(lineIndex: 1, errorCode: 20)]);
      verify(streamingService.stop).called(1);
      verify(
        () => communication.sendCommand(const SoftResetCommand()),
      ).called(1);
      await sub.cancel();
    });

    test('a line the link did not send resets nothing', () async {
      final plan = (await runner.start(file)).value;
      final errors = <Object>[];
      final sub = plan.progress.listen((_) {}, onError: errors.add);

      feed.addError(const ProgramLineNotSent(lineIndex: 1));
      await Future<void>.delayed(Duration.zero);

      expect(errors, [const ProgramLineNotSent(lineIndex: 1)]);
      verifyNever(streamingService.stop);
      verifyNever(
        () => communication.sendCommand(any(), origin: any(named: 'origin')),
      );
      await sub.cancel();
    });
  });
}
