import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_alarm_error_metadata_repository.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

const _alarmQuery = r'$EA';
const _errorQuery = r'$EE';

ControllerMessage _line(String content) =>
    ControllerMessage(content: content, type: ControllerMessageType.other);

/// The `ok` that ends the controller's reply to [query].
ControllerMessage _answered(String query) => ControllerMessage(
  content: 'ok',
  type: ControllerMessageType.acknowledgment,
  answeredLine: query,
);

/// The error with which the controller refuses [query].
ControllerMessage _refused(String query) => ControllerMessage(
  content: 'error:3',
  type: ControllerMessageType.error,
  answeredLine: query,
);

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

void main() {
  late StreamController<ControllerMessage> messages;
  late FakeConnectionStateProvider link;
  late GrblHalAlarmErrorMetadataRepository repository;

  setUp(() {
    final communication = MockCommunicationRepository();
    messages = StreamController<ControllerMessage>.broadcast(sync: true);
    when(() => communication.messageStream).thenAnswer((_) => messages.stream);
    link = FakeConnectionStateProvider.opened();
    repository = GrblHalAlarmErrorMetadataRepository(communication, link: link);
  });

  tearDown(() async {
    await repository.dispose();
    await messages.close();
    await link.close();
  });

  /// @spec §spec:derived-state — a table is delimited by the reply to its
  /// query, so its lines may arrive any time apart
  group('a table', () {
    test('is not taken until its query is answered', () {
      messages.add(_line('[ALARMCODE:1||Hard limit triggered]'));

      expect(repository.alarmMetadata, isEmpty);
      expect(repository.isAlarmMetadataLoaded, isFalse);
    });

    test('holds every line that arrived before the answer', () async {
      messages.add(_line('[ALARMCODE:1||Hard limit triggered]'));
      // Longer than any window a timer would have waited.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      messages
        ..add(_line('[ALARMCODE:2||Soft limit triggered]'))
        ..add(_answered(_alarmQuery));

      expect(repository.alarmMetadata.keys, [1, 2]);
      expect(repository.alarmMetadata[1]!.description, 'Hard limit triggered');
      expect(repository.isAlarmMetadataLoaded, isTrue);
    });

    test('is replaced whole by the next reply', () {
      messages
        ..add(_line('[ERRORCODE:1||Expected command letter]'))
        ..add(_line('[ERRORCODE:2||Bad number format]'))
        ..add(_answered(_errorQuery))
        ..add(_line('[ERRORCODE:2||Bad number format]'))
        ..add(_answered(_errorQuery));

      expect(repository.errorMetadata.keys, [2]);
    });

    test('is delivered to its stream when it is taken', () {
      final delivered = <Map<int, MachineAlarm>>[];
      repository.alarmMetadataStream.listen(delivered.add);
      messages
        ..add(_line('[ALARMCODE:1||Hard limit triggered]'))
        ..add(_answered(_alarmQuery));

      return pumpEventQueue().then((_) {
        expect(delivered.single.keys, [1]);
      });
    });

    test('keeps the alarm and error lines apart', () {
      messages
        ..add(_line('[ERRORCODE:20||Unsupported command]'))
        ..add(_line('[ALARMCODE:1||Hard limit triggered]'))
        ..add(_answered(_alarmQuery));

      expect(repository.alarmMetadata.keys, [1]);
      expect(repository.errorMetadata, isEmpty);

      messages.add(_answered(_errorQuery));
      expect(repository.errorMetadata.keys, [20]);
    });

    test('is not taken from a refused query, whose message is kept', () {
      messages
        ..add(_line('[ALARMCODE:1||Hard limit triggered]'))
        ..add(_refused(_alarmQuery));

      expect(repository.alarmMetadata, isEmpty);
      expect(repository.isAlarmMetadataLoaded, isFalse);
      expect(repository.errorMessage, 'error:3');
    });

    test('is taken when the reply to its query was lost', () {
      messages
        ..add(_line('[ALARMCODE:1||Hard limit triggered]'))
        ..add(
          const ControllerMessage(
            content: '[GC:G0 G54]',
            type: ControllerMessageType.other,
            lostLines: [RecordedLine(_alarmQuery, MessageOrigin.system)],
          ),
        );

      expect(repository.alarmMetadata.keys, [1]);
    });

    test('ignores the answer to another line', () {
      messages
        ..add(_line('[ALARMCODE:1||Hard limit triggered]'))
        ..add(_answered(r'$G'));

      expect(repository.alarmMetadata, isEmpty);
    });
  });

  group('a line embedded in a response that echoes its query', () {
    test('is read as a table line', () {
      messages
        ..add(_line(r'unknown command $EA[ALARMCODE:1||Hard limit triggered]'))
        ..add(_line(r'unknown $EA [ALARMCODE:2||Soft limit triggered]'))
        ..add(_answered(_alarmQuery))
        ..add(_line(r'invalid command $EE[ERRORCODE:20||Unsupported G-code]'))
        ..add(_answered(_errorQuery));

      expect(repository.alarmMetadata.keys, [1, 2]);
      expect(repository.errorMetadata[20]!.description, 'Unsupported G-code');
    });

    test('is ignored when the response carries no bracketed line', () {
      messages
        ..add(_line(r'unknown command $EA'))
        ..add(_answered(_alarmQuery));

      expect(repository.alarmMetadata, isEmpty);
    });

    test('is ignored when its bracket never closes', () {
      messages
        ..add(_line(r'unknown $EA[ALARMCODE:1||Hard limit'))
        ..add(_answered(_alarmQuery));

      expect(repository.alarmMetadata, isEmpty);
    });
  });

  /// @spec §spec:derived-state — the tables are keyed by the link
  /// generation
  group('on the link boundary', () {
    setUp(() {
      messages
        ..add(_line('[ALARMCODE:1||Hard limit triggered]'))
        ..add(_answered(_alarmQuery))
        ..add(_line('[ERRORCODE:20||Unsupported command]'))
        ..add(_answered(_errorQuery));
    });

    test('a closed link reads empty tables', () {
      link.emit(const CncDisconnected());

      expect(repository.alarmMetadata, isEmpty);
      expect(repository.errorMetadata, isEmpty);
      expect(repository.isAlarmMetadataLoaded, isFalse);
      expect(repository.isErrorMetadataLoaded, isFalse);
    });

    test('the next link reads empty tables until its own arrive', () {
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);
      expect(repository.errorMetadata, isEmpty);

      messages
        ..add(_line('[ERRORCODE:21||Another controller]'))
        ..add(_answered(_errorQuery));
      expect(repository.errorMetadata.keys, [21]);
      expect(repository.alarmMetadata, isEmpty);
    });

    test('lines that arrive on a closed link are dropped', () {
      link.emit(const CncDisconnected());
      messages
        ..add(_line('[ALARMCODE:2||Soft limit triggered]'))
        ..add(_answered(_alarmQuery));
      link.emit(_reconnected);

      expect(repository.alarmMetadata, isEmpty);
    });

    test('a table half arrived on one link is not finished on the '
        'next', () {
      messages.add(_line('[ALARMCODE:2||Soft limit triggered]'));
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);
      messages
        ..add(_line('[ALARMCODE:3||Abort during cycle]'))
        ..add(_answered(_alarmQuery));

      expect(repository.alarmMetadata.keys, [3]);
    });
  });
}
