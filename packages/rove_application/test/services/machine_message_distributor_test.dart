import 'dart:async';

import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/blocs/performance_monitoring/performance_monitoring_bloc.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_domain/rove_domain.dart' hide Result, MachineConfiguration;
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockPerformanceMonitoringBloc extends Mock
    implements PerformanceMonitoringBloc {}

/// Backend parser stub: the distributor must route whatever updates
/// the registered parser emits, with no grblHAL knowledge of its own.
class StubBackendParser implements BackendMessageParser {
  List<MachineUpdate> updates = const [];
  final List<ControllerMessage> received = [];

  @override
  List<MachineUpdate> parse(ControllerMessage message) {
    received.add(message);
    return updates;
  }

  @override
  Stream<ConsoleMessage> get consoleMessages => const Stream.empty();
}

/// @spec §spec:backend-seam — the distributor is backend-neutral: it routes whatever
/// updates the registered backend parser emits.
void main() {
  late MockCommunicationRepository mockRepository;
  late MockPerformanceMonitoringBloc mockPerformanceBloc;
  late StubBackendParser stubParser;
  late StreamController<ControllerMessage> messageController;
  late MachineMessageDistributor distributor;

  setUpAll(() {
    registerFallbackValue(const CommunicationSource());
  });

  setUp(() {
    mockRepository = MockCommunicationRepository();
    mockPerformanceBloc = MockPerformanceMonitoringBloc();
    stubParser = StubBackendParser();
    messageController = StreamController<ControllerMessage>.broadcast();

    when(
      () => mockRepository.messageStream,
    ).thenAnswer((_) => messageController.stream);
    when(() => mockPerformanceBloc.registerSource(any())).thenReturn(null);
    when(() => mockPerformanceBloc.recordEvent(any())).thenReturn(null);

    distributor = MachineMessageDistributor(
      stubParser,
      mockRepository,
      mockPerformanceBloc,
    );
  });

  tearDown(() {
    distributor.dispose();
    messageController.close();
  });

  group('per-backend parser registration (§spec:backend-seam)', () {
    test('routes parser updates to typed streams', () async {
      const statusUpdate = StatusUpdate(
        status: MachineStatus.idle,
        safetyState: SafetyOk(),
        activityState: ActivityIdle(),
      );
      const alarmUpdate = AlarmUpdate(
        alarmCode: 1,
        name: 'Hard limit',
        description: 'Hard limit triggered',
      );
      stubParser.updates = const [statusUpdate, alarmUpdate];

      final statuses = <StatusUpdate>[];
      final alarms = <AlarmUpdate>[];
      distributor.statusUpdates.listen(statuses.add);
      distributor.alarmUpdates.listen(alarms.add);

      distributor.processRawMessage(
        const ControllerMessage(
          content: '<Idle|MPos:0,0,0>',
          type: ControllerMessageType.status,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(statuses, [statusUpdate]);
      expect(alarms, [alarmUpdate]);
    });

    // An answer says every line of it has arrived (§spec:derived-state), so
    // a listener that reads the offsets on the answer finds them all, though
    // one message carries the offsets and the answer together.
    test('delivers an answer after the updates its message carried', () async {
      const offsets = 11;
      stubParser.updates = [
        for (var i = 0; i < offsets; i++)
          FixtureOffsetUpdate(
            gCodeNumber: 54,
            offset: Point.xyz(i.toDouble(), 0, 0),
          ),
        const QueryAnsweredUpdate(ControllerQuery.offsets),
      ];
      var received = 0;
      int? receivedAtAnswer;
      distributor.fixtureOffsetUpdates.listen((_) => received++);
      distributor.queryAnsweredUpdates.listen(
        (_) => receivedAtAnswer = received,
      );

      distributor.processRawMessage(
        const ControllerMessage(
          content: '{"type":"parameters"}',
          type: ControllerMessageType.other,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(receivedAtAnswer, offsets);
    });

    test('routes LineNumberUpdate onto the line stream', () async {
      stubParser.updates = const [LineNumberUpdate(lineNumber: 7, held: true)];

      final lines = <LineNumberUpdate>[];
      distributor.lineNumberUpdates.listen(lines.add);

      distributor.processRawMessage(
        const ControllerMessage(
          content: '<Run|Ln:7>',
          type: ControllerMessageType.status,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(lines, const [LineNumberUpdate(lineNumber: 7, held: true)]);
    });

    test(
      'unwraps InterpreterReadLineUpdate onto the read-frontier stream',
      () async {
        stubParser.updates = const [InterpreterReadLineUpdate(readLine: 131)];

        final frontier = <int?>[];
        distributor.interpreterReadLineUpdates.listen(frontier.add);

        distributor.processRawMessage(
          const ControllerMessage(
            content: '<Run|read_line:131>',
            type: ControllerMessageType.status,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(frontier, [131]);
      },
    );

    test('routes LoadedProgramUpdate onto the loaded-program stream', () async {
      stubParser.updates = const [
        LoadedProgramUpdate(
          path: '/home/cnc/nc_files/panel.ngc',
          activity: ActivityIdle(),
        ),
      ];

      final loaded = <LoadedProgramUpdate>[];
      distributor.loadedProgramUpdates.listen(loaded.add);

      distributor.processRawMessage(
        const ControllerMessage(
          content: '{"stat":{"file":"/home/cnc/nc_files/panel.ngc"}}',
          type: ControllerMessageType.status,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(loaded, const [
        LoadedProgramUpdate(
          path: '/home/cnc/nc_files/panel.ngc',
          activity: ActivityIdle(),
        ),
      ]);
    });

    test(
      'forwards every repository message to the registered parser',
      () async {
        messageController.add(
          const ControllerMessage(
            content: 'ok',
            type: ControllerMessageType.acknowledgment,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(stubParser.received, hasLength(1));
        expect(stubParser.received.single.content, 'ok');
      },
    );

    test('tracks status-bearing messages for performance monitoring', () {
      // Derived from the parsed updates, not the raw message type —
      // LinuxCNC snapshots arrive as untyped JSON frames.
      stubParser.updates = const [
        StatusUpdate(
          status: MachineStatus.idle,
          safetyState: SafetyOk(),
          activityState: ActivityIdle(),
        ),
      ];

      distributor.processRawMessage(
        const ControllerMessage(
          content: '{"type":"status"}',
          type: ControllerMessageType.other,
        ),
      );

      verify(() => mockPerformanceBloc.recordEvent(any())).called(1);
    });

    test('messages without a StatusUpdate are not tracked', () {
      stubParser.updates = const [];

      distributor.processRawMessage(
        const ControllerMessage(
          content: 'ok',
          type: ControllerMessageType.acknowledgment,
        ),
      );

      verifyNever(() => mockPerformanceBloc.recordEvent(any()));
    });
  });

  /// @spec §spec:seam-correctness-testing — a message the backend parser
  /// does not recognize is recorded with its content, not dropped.
  group('unrecognized messages', () {
    late List<LogRecord> records;
    late StreamSubscription<LogRecord> subscription;
    late Level previousLevel;

    setUp(() {
      previousLevel = Logger.root.level;
      Logger.root.level = Level.ALL;
      records = [];
      subscription = Logger.root.onRecord.listen(records.add);
    });

    tearDown(() async {
      await subscription.cancel();
      Logger.root.level = previousLevel;
    });

    test('are logged with the content the controller sent', () {
      const content = '<Idle|MPos:0.000,0.0';
      stubParser.updates = const [UnrecognizedMessageUpdate(content: content)];

      distributor.processRawMessage(
        const ControllerMessage(
          content: content,
          type: ControllerMessageType.other,
        ),
      );

      expect(records.map((record) => record.message), [
        'Unrecognized controller message: $content',
      ]);
    });
  });
}
