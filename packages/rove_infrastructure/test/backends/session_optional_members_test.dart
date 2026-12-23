import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_optional_members.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

/// A link record a test sets and writes on.
class _Record implements LinkMotionRecord {
  // The test's tear-down closes them.
  // ignore: close_sinks
  final jogChanges = StreamController<bool>.broadcast(sync: true);
  // ignore: close_sinks
  final answered = StreamController<void>.broadcast(sync: true);
  // ignore: close_sinks
  final rests = StreamController<void>.broadcast(sync: true);

  @override
  bool jogInMotion = false;

  @override
  int unansweredRunLines = 0;

  @override
  bool restConfirmed = false;

  @override
  Stream<bool> get jogInMotionChanges => jogChanges.stream;

  @override
  Stream<void> get runLinesAnswered => answered.stream;

  @override
  Stream<void> get restConfirmations => rests.stream;

  Future<void> close() async {
    await jogChanges.close();
    await answered.close();
    await rests.close();
  }
}

class _MockTables extends Mock implements AlarmErrorMetadataRepository {}

class _MockSender extends Mock implements CommandStreamingServiceFactory {}

class _MockFeed extends Mock implements CommandStreamingService {}

class _MockCheckMode extends Mock implements CheckModeValidationService {}

class _MockInterpreter extends Mock implements InterpreterValidationService {}

class _MockUpload extends Mock implements ProgramUploadClient {}

/// @spec §spec:backend-seam — a seam some backends do not implement is an
/// optional member of the session. The port the app holds for it asks the
/// open link's session, and handles its absence: the session of a backend
/// without the seam, and no session at all.
void main() {
  late _Record record;
  late _MockTables tables;
  late _MockSender sender;
  late _MockCheckMode checkMode;
  late _MockInterpreter interpreter;
  late _MockUpload upload;
  late LinkSessionHolder sessions;

  /// The backend whose sessions have the members a sender-paced
  /// controller supplies, and the one whose sessions have the members a
  /// controller-paced controller supplies.
  const senderPaced = ControllerBackend.grblHal;
  const controllerPaced = ControllerBackend.linuxCnc;

  setUp(() {
    record = _Record();
    tables = _MockTables();
    sender = _MockSender();
    checkMode = _MockCheckMode();
    interpreter = _MockInterpreter();
    upload = _MockUpload();
    when(
      () => tables.alarmMetadataStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => tables.errorMetadataStream,
    ).thenAnswer((_) => const Stream.empty());
    sessions = LinkSessionHolder(
      drivers: ControllerBackendDrivers([
        StubControllerBackendDriver(
          senderPaced,
          linkMotionRecord: record,
          alarmErrorMetadata: tables,
          commandStreaming: sender,
          checkModeValidation: checkMode,
        ),
        StubControllerBackendDriver(
          controllerPaced,
          interpreterValidation: interpreter,
          programUpload: upload,
        ),
      ]),
      transport: const AbsentTransport(),
    );
  });

  tearDown(() => record.close());

  /// Runs [body] with no link open, and again on a link whose session
  /// lacks the member under test.
  void whenAbsent(
    String what,
    ControllerBackend without,
    FutureOr<void> Function() body,
  ) {
    test('$what with no link open', body);
    test('$what on a link whose session lacks it', () {
      sessions.adopt(without);
      return body();
    });
  }

  group('the link motion record', () {
    late SessionLinkMotionRecord port;

    setUp(() => port = SessionLinkMotionRecord(sessions));

    test('reads the record of the open link\'s session', () {
      sessions.adopt(senderPaced);
      record
        ..jogInMotion = true
        ..unansweredRunLines = 3
        ..restConfirmed = true;

      expect(port.jogInMotion, isTrue);
      expect(port.unansweredRunLines, 3);
      expect(port.restConfirmed, isTrue);
    });

    whenAbsent(
      'reads as a link that carries no line and shows no rest',
      controllerPaced,
      () {
        record
          ..jogInMotion = true
          ..unansweredRunLines = 3
          ..restConfirmed = true;

        expect(port.jogInMotion, isFalse);
        expect(port.unansweredRunLines, 0);
        expect(port.restConfirmed, isFalse);
      },
    );

    test('carries what the open link\'s record writes, in the turn it '
        'writes it', () {
      final heard = <String>[];
      port.jogInMotionChanges.listen((moving) => heard.add('jog $moving'));
      port.runLinesAnswered.listen((_) => heard.add('answered'));
      port.restConfirmations.listen((_) => heard.add('rest'));
      sessions.adopt(senderPaced);

      record.jogChanges.add(true);
      record.answered.add(null);
      record.rests.add(null);

      expect(heard, ['jog true', 'answered', 'rest']);
    });

    /// A session that ends discards its lines, which its record writes
    /// as it goes. A consumer that waits on that hears it.
    test('carries what a record writes as its session closes', () {
      final heard = <String>[];
      port.runLinesAnswered.listen((_) => heard.add('answered'));
      sessions
        ..adopt(senderPaced)
        ..onClosing((_) => record.answered.add(null))
        ..close();

      expect(heard, ['answered']);
    });

    test('carries nothing a record writes after its session closed', () async {
      final heard = <String>[];
      port.runLinesAnswered.listen((_) => heard.add('answered'));
      sessions
        ..adopt(senderPaced)
        ..close();
      await pumpEventQueue();

      record.answered.add(null);

      expect(heard, isEmpty);
    });

    test('carries each event once on a link after the first', () async {
      final heard = <String>[];
      port.runLinesAnswered.listen((_) => heard.add('answered'));
      sessions
        ..adopt(senderPaced)
        ..close()
        ..adopt(senderPaced);
      await pumpEventQueue();

      record.answered.add(null);

      expect(heard, ['answered']);
    });
  });

  group('the alarm and error metadata', () {
    late SessionAlarmErrorMetadataRepository port;
    final alarms = {
      1: MachineAlarm(code: 1, name: 'Hard limit', detectedAt: DateTime(2026)),
    };

    setUp(() => port = SessionAlarmErrorMetadataRepository(sessions));

    test('reads the tables of the open link\'s session', () {
      sessions.adopt(senderPaced);
      when(() => tables.alarmMetadata).thenReturn(alarms);
      when(() => tables.isAlarmMetadataLoaded).thenReturn(true);
      when(() => tables.errorMessage).thenReturn('refused');

      expect(port.alarmMetadata, alarms);
      expect(port.isAlarmMetadataLoaded, isTrue);
      expect(port.errorMessage, 'refused');
    });

    test('asks the open link\'s session for the tables', () async {
      sessions.adopt(senderPaced);
      when(
        tables.requestAlarmMetadata,
      ).thenAnswer((_) async => const Result.failure('not now'));
      when(
        tables.requestErrorMetadata,
      ).thenAnswer((_) async => const Result.success(null));

      expect((await port.requestAlarmMetadata()).isFailure, isTrue);
      expect((await port.requestErrorMetadata()).isSuccess, isTrue);
      verify(tables.requestAlarmMetadata).called(1);
      verify(tables.requestErrorMetadata).called(1);
    });

    whenAbsent(
      'reads empty tables that are not loaded, and asks no one for them',
      controllerPaced,
      () async {
        expect(port.alarmMetadata, isEmpty);
        expect(port.errorMetadata, isEmpty);
        expect(port.isAlarmMetadataLoaded, isFalse);
        expect(port.isErrorMetadataLoaded, isFalse);
        expect(port.errorMessage, isNull);
        expect((await port.requestAlarmMetadata()).isSuccess, isTrue);
        expect((await port.requestErrorMetadata()).isSuccess, isTrue);
        verifyNever(tables.requestAlarmMetadata);
        verifyNever(tables.requestErrorMetadata);
      },
    );

    test('carries the tables the open link\'s controller reports', () async {
      final reported = StreamController<Map<int, MachineAlarm>>.broadcast(
        sync: true,
      );
      addTearDown(reported.close);
      when(() => tables.alarmMetadataStream).thenAnswer((_) => reported.stream);
      final heard = <Map<int, MachineAlarm>>[];
      port.alarmMetadataStream.listen(heard.add);
      sessions.adopt(senderPaced);

      reported.add(alarms);

      expect(heard, [alarms]);
    });
  });

  group('the sender', () {
    late SessionCommandStreamingServiceFactory port;

    setUp(() => port = SessionCommandStreamingServiceFactory(sessions));

    test('builds a run\'s feed from the open link\'s session, with what '
        'the run gave', () {
      sessions.adopt(senderPaced);
      final feed = _MockFeed();
      const reports =
          Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>.empty();
      when(
        () => sender.create(
          bufferStatusStream: reports,
          plannerBlockCapacity: 30,
        ),
      ).thenReturn(feed);

      expect(
        port.create(bufferStatusStream: reports, plannerBlockCapacity: 30),
        same(feed),
      );
    });

    whenAbsent('builds no feed', controllerPaced, () {
      expect(port.create(), isNull);
      verifyNever(
        () => sender.create(
          bufferStatusStream: any(named: 'bufferStatusStream'),
          plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
        ),
      );
    });
  });

  group('check-mode validation', () {
    late SessionCheckModeValidationService port;
    final report = CheckModeReport(results: const []);

    setUp(() => port = SessionCheckModeValidationService(sessions));

    test('validates and cancels through the open link\'s session', () async {
      sessions.adopt(senderPaced);
      when(() => checkMode.validate(['G0 X1'])).thenAnswer((_) async => report);
      when(checkMode.cancel).thenAnswer((_) async {});

      expect(await port.validate(['G0 X1']), same(report));
      await port.cancel();

      verify(checkMode.cancel).called(1);
    });

    whenAbsent(
      'abandons a validation at once, and cancels nothing',
      controllerPaced,
      () async {
        await expectLater(
          port.validate(['G0 X1']),
          throwsA(isA<CheckModeValidationAbandoned>()),
        );
        await port.cancel();

        verifyNever(() => checkMode.validate(any()));
        verifyNever(checkMode.cancel);
      },
    );
  });

  group('interpreter validation', () {
    late SessionInterpreterValidationService port;

    setUp(() => port = SessionInterpreterValidationService(sessions));

    test('validates through the open link\'s session', () async {
      sessions.adopt(controllerPaced);
      when(
        () => interpreter.validate('job.ngc', contentSha256: 'abc'),
      ).thenAnswer((_) async => InterpreterValidationResult.valid);

      expect(
        await port.validate('job.ngc', contentSha256: 'abc'),
        InterpreterValidationResult.valid,
      );
    });

    whenAbsent(
      'says the validation could not be performed',
      senderPaced,
      () async {
        await expectLater(
          port.validate('job.ngc', contentSha256: null),
          throwsA(isA<InterpreterValidationException>()),
        );
        verifyNever(
          () => interpreter.validate(
            any(),
            contentSha256: any(named: 'contentSha256'),
          ),
        );
      },
    );
  });

  group('program upload', () {
    late SessionProgramUploadClient port;
    const stored = UploadedProgram(
      controllerPath: '/nc/job.ngc',
      sha256: 'abc',
      size: 3,
    );

    setUp(() => port = SessionProgramUploadClient(sessions));

    test('uploads through the open link\'s session', () async {
      sessions.adopt(controllerPaced);
      when(
        () => upload.upload('job.ngc', [1, 2, 3]),
      ).thenAnswer((_) async => stored);

      expect(await port.upload('job.ngc', [1, 2, 3]), same(stored));
    });

    whenAbsent('fails the upload', senderPaced, () async {
      await expectLater(
        port.upload('job.ngc', [1, 2, 3]),
        throwsA(isA<ProgramUploadException>()),
      );
      verifyNever(() => upload.upload(any(), any()));
    });
  });

  test('a port built after its link opened carries that link\'s '
      'events', () {
    sessions.adopt(senderPaced);
    final port = SessionLinkMotionRecord(sessions);
    final heard = <String>[];
    port.runLinesAnswered.listen((_) => heard.add('answered'));

    record.answered.add(null);

    expect(heard, ['answered']);
  });

  /// A member belongs to the session of the link it was read on. The
  /// next link's session has its own, or none.
  test('a port reads the next link\'s session, not the last one\'s', () {
    final port = SessionLinkMotionRecord(sessions);
    sessions.adopt(senderPaced);
    record.unansweredRunLines = 3;
    expect(port.unansweredRunLines, 3);

    sessions
      ..close()
      ..adopt(controllerPaced);

    expect(port.unansweredRunLines, 0);
  });
}
