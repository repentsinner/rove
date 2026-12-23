import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:test/test.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockAlarmErrorMetadataRepository extends Mock
    implements AlarmErrorMetadataRepository {}

class _MockGrblMessageParser extends Mock
    implements grblhal.GrblMessageParser {}

typedef _Parsed =
    grblhal.Result<grblhal.GrblMessageResult, grblhal.GrblMessageParsingError>;

const _notGrblHal =
    GrblHalInitializationTaskIds.machineInitializationNotGrblHalSystem;
const _unresponsive =
    GrblHalInitializationTaskIds.machineInitializationFirmwareUnresponsive;

/// A grblHAL start-up banner.
const _welcome = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

/// A banner from firmware that does not name grblHAL.
const _otherBanner = 'Grbl 1.1f';
const _idleStatus = '<Idle|MPos:0.000,0.000,0.000>';

/// The answer to the build info query, the last of the sequence.
const _buildInfo = '[VER:1.1f.20240101:]';

const _timeout = GrblHalInitializationTaskIds.machineInitializationTimeout;
const _portAdvisory = GrblHalInitializationTaskIds.nonstandardPortAdvisory;

/// The port the link is open on.
const _linkPort = 81;

/// A condition task is present exactly while its condition holds
/// (§spec:derived-state): the "not a grblHAL system" and "firmware
/// unresponsive" tasks leave on the open link once the controller shows
/// otherwise.
void main() {
  setUpAll(() {
    registerFallbackValue(const StatusRequestCommand());
  });

  late UserTasksRepositoryImpl tasks;
  late _MockCommunicationRepository communication;
  late _MockSettingsRepository settings;
  late _MockAlarmErrorMetadataRepository alarms;
  late _MockGrblMessageParser parser;
  late StreamController<ControllerMessage> messages;
  GrblHalInitialization? initialization;

  setUp(() {
    tasks = UserTasksRepositoryImpl();
    communication = _MockCommunicationRepository();
    settings = _MockSettingsRepository();
    alarms = _MockAlarmErrorMetadataRepository();
    parser = _MockGrblMessageParser();
    messages = StreamController<ControllerMessage>.broadcast(sync: true);
    when(() => communication.sendCommand(any())).thenAnswer((_) async => true);
    when(() => communication.messageStream).thenAnswer((_) => messages.stream);
    const done = Result<void, String>.success(null);
    when(settings.requestMetadata).thenAnswer((_) async => done);
    when(settings.requestGroups).thenAnswer((_) async => done);
    when(alarms.requestAlarmMetadata).thenAnswer((_) async => done);
    when(alarms.requestErrorMetadata).thenAnswer((_) async => done);
    when(() => parser.parseMessage(content: _welcome)).thenReturn(
      const _Parsed.success(
        grblhal.GrblHalDetectedResult(version: '1.1f', rawString: _welcome),
      ),
    );
    when(() => parser.parseMessage(content: _otherBanner)).thenReturn(
      const _Parsed.success(
        grblhal.FirmwareWelcomeWithVersion(
          welcomeMessage: _otherBanner,
          firmwareVersion: 'Grbl 1.1f',
          rawString: _otherBanner,
        ),
      ),
    );
    when(
      communication.getConnectionUrl,
    ).thenAnswer((_) async => 'ws://controller.test:$_linkPort');
    when(() => parser.parseMessage(content: _buildInfo)).thenReturn(
      const _Parsed.success(
        grblhal.SystemInfoUpdatedResult(
          systemInfo: {'VER': '1.1f.20240101'},
          rawString: _buildInfo,
        ),
      ),
    );
    when(() => parser.parseMessage(content: _idleStatus)).thenReturn(
      const _Parsed.success(
        grblhal.StatusUpdateResult(
          status: grblhal.MachineStatus.idle,
          rawString: _idleStatus,
        ),
      ),
    );
  });

  tearDown(() async {
    initialization?.dispose();
    initialization = null;
    tasks.dispose();
    await messages.close();
  });

  /// How far the clock the initialization reads lags the timers' time.
  var clockLag = Duration.zero;

  /// Starts an initialization that reads the time from [async], less
  /// [clockLag].
  void start(FakeAsync async) {
    clockLag = Duration.zero;
    final clock = async.getClock(DateTime.utc(2026));
    initialization = GrblHalInitialization(
      tasks,
      communication,
      settings,
      alarms,
      parser,
      clock: () => clock.now().subtract(clockLag),
    )..startInitializationProcess(initialStatus: .unknown);
  }

  /// A clock that reads short of a deadline when its timer fires, as a
  /// wall clock stepped back or a timer that fires early does.
  const shortOfDeadline = Duration(milliseconds: 1);

  Set<String> taskIds() => {
    for (final task in tasks.getCurrentUserTasks()) task.id,
  };

  void receive(String content) => messages.add(
    ControllerMessage(content: content, type: ControllerMessageType.other),
  );

  UserTask task(String id) =>
      tasks.getCurrentUserTasks().singleWhere((task) => task.id == id);

  /// The controller reports setting [number] as [value].
  void setting(int number, String value) {
    final raw = '\$$number=$value';
    when(() => parser.parseMessage(content: raw)).thenReturn(
      _Parsed.success(
        grblhal.ConfigurationSettingResult(
          settingNumber: number,
          value: value,
          rawString: raw,
        ),
      ),
    );
    receive(raw);
  }

  /// The controller answers the sequence, its WebSocket port among the
  /// settings when [webSocketPort] is given.
  void answerSequence({int? webSocketPort}) {
    setting(10, '${GrblHalInitialization.statusReportMask}');
    if (webSocketPort != null) setting(307, '$webSocketPort');
    receive(_buildInfo);
  }

  group('not a grblHAL system', () {
    test('is reported once detection is overdue', () {
      fakeAsync((async) {
        start(async);
        async.elapse(GrblHalInitialization.detectionTimeout);
        expect(taskIds(), contains(_notGrblHal));
      });
    });

    test('names the timeout the detection waited', () {
      fakeAsync((async) {
        start(async);
        async.elapse(GrblHalInitialization.detectionTimeout);
        expect(
          task(_notGrblHal).payload,
          InitializationTimeoutPayload(
            timeoutSeconds: GrblHalInitialization.detectionTimeout.inSeconds,
          ),
        );
      });
    });

    test('is reported once the clock reaches the deadline, though it read '
        'short of it when the timer fired', () {
      fakeAsync((async) {
        start(async);
        clockLag = shortOfDeadline;
        async.elapse(GrblHalInitialization.detectionTimeout);
        expect(taskIds(), isNot(contains(_notGrblHal)));

        async.elapse(shortOfDeadline);

        expect(taskIds(), contains(_notGrblHal));
      });
    });

    test('leaves when a status report shows grblHAL after it', () {
      fakeAsync((async) {
        start(async);
        async.elapse(GrblHalInitialization.detectionTimeout);

        receive(_idleStatus);

        expect(taskIds(), isNot(contains(_notGrblHal)));
      });
    });
  });

  group('firmware unresponsive', () {
    test('is reported when no status report follows the welcome', () {
      fakeAsync((async) {
        start(async);
        receive(_welcome);
        async.elapse(GrblHalInitialization.firmwareResponseTimeout);
        expect(taskIds(), contains(_unresponsive));
      });
    });

    test('is reported once the clock reaches the deadline, though it read '
        'short of it when the timer fired', () {
      fakeAsync((async) {
        start(async);
        receive(_welcome);
        clockLag = shortOfDeadline;
        async.elapse(GrblHalInitialization.firmwareResponseTimeout);
        expect(taskIds(), isNot(contains(_unresponsive)));

        async.elapse(shortOfDeadline);

        expect(taskIds(), contains(_unresponsive));
      });
    });

    test('is not reported before the timeout', () {
      fakeAsync((async) {
        start(async);
        receive(_welcome);
        async.elapse(
          GrblHalInitialization.firmwareResponseTimeout -
              const Duration(milliseconds: 1),
        );
        expect(taskIds(), isNot(contains(_unresponsive)));
      });
    });

    test('leaves when status reports arrive', () {
      fakeAsync((async) {
        start(async);
        receive(_welcome);
        async.elapse(GrblHalInitialization.firmwareResponseTimeout);

        receive(_idleStatus);

        expect(taskIds(), isNot(contains(_unresponsive)));
      });
    });

    // A controller that has not shown it runs grblHAL is the "not a
    // grblHAL system" task's, so the two do not stand together.
    test('is not reported for a banner that does not name grblHAL', () {
      fakeAsync((async) {
        start(async);
        receive(_otherBanner);
        async.elapse(GrblHalInitialization.firmwareResponseTimeout);
        expect(taskIds(), {_notGrblHal});
      });
    });

    test('is reported again when a restart is followed by no status '
        'report', () {
      fakeAsync((async) {
        start(async);
        receive(_welcome);
        receive(_idleStatus);

        receive(_welcome);
        async.elapse(GrblHalInitialization.firmwareResponseTimeout);

        expect(taskIds(), contains(_unresponsive));
      });
    });
  });

  group('initialization timeout', () {
    test('stands from the answer timeout through the next attempt', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        async.elapse(GrblHalInitialization.answerTimeout);
        expect(taskIds(), contains(_timeout));

        async.elapse(GrblHalInitialization.answerTimeout ~/ 2);

        expect(taskIds(), contains(_timeout));
      });
    });

    test('leaves when the controller answers the sequence', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        async.elapse(GrblHalInitialization.answerTimeout);

        answerSequence();
        async.flushMicrotasks();

        expect(initialization!.isComplete, isTrue);
        expect(taskIds(), isNot(contains(_timeout)));
      });
    });

    // An answered sequence ends the flight of queries, so no time that
    // passes after it shows them unanswered.
    test('is not reported after the controller answered the sequence, '
        'however long ago', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        answerSequence();
        async.flushMicrotasks();
        expect(initialization!.isComplete, isTrue);

        async.elapse(GrblHalInitialization.answerTimeout * 4);

        expect(taskIds(), isNot(contains(_timeout)));
      });
    });

    test('is not reported after an answer to a later attempt, however '
        'long ago', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        async.elapse(GrblHalInitialization.answerTimeout);
        answerSequence();
        async.flushMicrotasks();
        expect(initialization!.isComplete, isTrue);

        async.elapse(GrblHalInitialization.answerTimeout * 4);

        expect(taskIds(), isNot(contains(_timeout)));
      });
    });

    test('leaves no timer waiting once the controller answered the '
        'sequence', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        answerSequence();
        async.flushMicrotasks();

        expect(async.pendingTimers, isEmpty);
      });
    });

    // The reset the task's action sends ends the queries it describes,
    // and the controller is asked afresh.
    test('leaves when the controller restarts', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        async.elapse(GrblHalInitialization.answerTimeout);

        receive(_welcome);

        expect(taskIds(), isNot(contains(_timeout)));
      });
    });
  });

  group('WebSocket port advisory', () {
    test('stands while \$307 names another port than the link\'s', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        answerSequence(webSocketPort: _linkPort - 1);
        async.flushMicrotasks();

        expect(taskIds(), contains(_portAdvisory));
      });
    });

    test('leaves when \$307 is written to the link\'s port', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        answerSequence(webSocketPort: _linkPort - 1);
        async.flushMicrotasks();

        setting(307, '$_linkPort');
        async.flushMicrotasks();

        expect(taskIds(), isNot(contains(_portAdvisory)));
      });
    });

    test('shows when \$307 is written to another port after connect', () {
      fakeAsync((async) {
        start(async);
        receive(_idleStatus);
        answerSequence(webSocketPort: _linkPort);
        async.flushMicrotasks();
        expect(taskIds(), isNot(contains(_portAdvisory)));

        setting(307, '${_linkPort + 1}');
        async.flushMicrotasks();

        expect(taskIds(), contains(_portAdvisory));
      });
    });
  });

  test('the initialization timeout names the time the queries waited', () {
    fakeAsync((async) {
      start(async);
      receive(_idleStatus);
      async.elapse(GrblHalInitialization.answerTimeout);

      final timeout = task(
        GrblHalInitializationTaskIds.machineInitializationTimeout,
      );
      final seconds = GrblHalInitialization.answerTimeout.inSeconds;
      expect(
        (timeout.payload! as InitializationTimeoutPayload).timeoutSeconds,
        seconds,
      );
      expect(timeout.description, contains('within $seconds seconds'));
    });
  });
}
