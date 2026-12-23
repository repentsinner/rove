import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:rove_backend_linuxcnc/src/bridge_interpreter_validation_service.dart';
import 'package:test/test.dart';

/// A bridge `validation_result` frame, as the daemon serializes it.
String _resultFrame({
  required bool ok,
  required String requestId,
  String errorText = '',
  String lineText = '',
  int lineNumber = 0,
  String sha256 = '',
}) {
  final result = ValidationResult(
    type: 'validation_result',
    ok: ok,
    errorText: errorText,
    lineText: lineText,
    lineNumber: lineNumber,
    requestId: requestId,
    sha256: sha256,
  );
  return jsonEncode(result.toProto3Json());
}

/// A bridge `error` frame as the daemon serializes it: the request key
/// is always printed, empty on an error that answers another frame.
String _errorFrame({
  String requestId = '',
  String detail = 'program not found',
}) => jsonEncode({
  'type': 'error',
  'error': 'invalid_command_args',
  'detail': detail,
  'protocol_versions': <int>[],
  'request_id': requestId,
});

/// An `error` frame from a bridge that predates the request key, which
/// prints no such field.
String _oldBridgeErrorFrame({String detail = 'program not found'}) =>
    jsonEncode({
      'type': 'error',
      'error': 'invalid_command_args',
      'detail': detail,
      'protocol_versions': <int>[],
    });

CncConnected get _reopened => const CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.linuxCnc,
);

/// The checksums of two programs that differ.
const _fetchedChecksum = 'aa11';
const _changedChecksum = 'bb22';

final _throwsValidationException = throwsA(
  isA<InterpreterValidationException>(),
);

void main() {
  group('BridgeInterpreterValidationService', () {
    late StreamController<String> incoming;
    late List<String> sent;
    late FakeConnectionStateProvider link;
    late BridgeInterpreterValidationService service;

    /// The request key of the [index]th validate frame sent.
    String requestIdOf(int index) =>
        (jsonDecode(sent[index]) as Map<String, dynamic>)['request_id']
            as String;

    setUp(() {
      incoming = StreamController<String>.broadcast(sync: true);
      sent = [];
      link = FakeConnectionStateProvider.opened();
      service = BridgeInterpreterValidationService(
        send: sent.add,
        incomingFrames: incoming.stream,
        link: link,
        timeout: const Duration(seconds: 2),
      );
    });

    tearDown(() async {
      await incoming.close();
      await link.close();
    });

    test('sends a validate frame for the controller path with a key', () async {
      final future = service.validate('rove/job.ngc', contentSha256: null);

      expect(sent, hasLength(1));
      final frame = jsonDecode(sent.single) as Map<String, dynamic>;
      expect(frame['type'], 'validate');
      expect(frame['path'], 'rove/job.ngc');
      expect(frame['request_id'], isNotEmpty);

      incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));
      await future;
    });

    test('a clean result is ok', () async {
      final future = service.validate('job.ngc', contentSha256: null);
      incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));

      final result = await future;

      expect(result.ok, isTrue);
      expect(result, InterpreterValidationResult.valid);
    });

    test('a fault carries the interpreter line citation', () async {
      final future = service.validate('job.ngc', contentSha256: null);
      incoming.add(
        _resultFrame(
          ok: false,
          requestId: requestIdOf(0),
          errorText: 'Tool 5 not in tool table',
          lineText: 'T5 M6',
          lineNumber: 2,
        ),
      );

      final result = await future;

      expect(result.ok, isFalse);
      expect(result.errorText, 'Tool 5 not in tool table');
      expect(result.lineText, 'T5 M6');
      expect(result.lineNumber, 2);
    });

    test('ignores interleaved status frames before the result', () async {
      final future = service.validate('job.ngc', contentSha256: null);
      // Status snapshots interleave on the same stream; they must not be
      // mistaken for the validate reply.
      incoming.add('{"type":"status","stat":{}}');
      incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));

      final result = await future;
      expect(result.ok, isTrue);
    });

    test('throws when the bridge does not answer within the timeout', () {
      expect(
        () => service.validate('job.ngc', contentSha256: null),
        _throwsValidationException,
      );
    });

    group('reply key (§spec:memoized-derivations)', () {
      test('each request carries a key of its own', () {
        unawaited(
          service
              .validate('a.ngc', contentSha256: null)
              .catchError((_) => _valid),
        );
        unawaited(
          service
              .validate('b.ngc', contentSha256: null)
              .catchError((_) => _valid),
        );

        expect(requestIdOf(0), isNot(requestIdOf(1)));
      });

      test('a late reply to an earlier request is not taken as the verdict on '
          'the next', () async {
        final impatient = BridgeInterpreterValidationService(
          send: sent.add,
          incomingFrames: incoming.stream,
          link: link,
          timeout: const Duration(milliseconds: 20),
        );
        await expectLater(
          impatient.validate('a.ngc', contentSha256: null),
          _throwsValidationException,
        );

        final second = impatient.validate('b.ngc', contentSha256: null);
        // The interpreter accepted the first program, and its answer
        // arrives after the first request was given up.
        incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));
        incoming.add(
          _resultFrame(
            ok: false,
            requestId: requestIdOf(1),
            errorText: 'Unknown word',
          ),
        );

        final result = await second;
        expect(result.ok, isFalse);
        expect(result.errorText, 'Unknown word');
      });

      test('two requests in flight each take their own reply', () async {
        final first = service.validate('a.ngc', contentSha256: null);
        final second = service.validate('b.ngc', contentSha256: null);

        // Answered out of order, so arrival order alone would cross them.
        incoming.add(
          _resultFrame(
            ok: false,
            requestId: requestIdOf(1),
            errorText: 'fault in b',
          ),
        );
        incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));

        expect((await first).ok, isTrue);
        expect((await second).errorText, 'fault in b');
      });

      test('a reply with no key fails the validation at once', () async {
        // A bridge that predates the key answers without one, and nothing
        // says which request such a reply answers.
        final future = service.validate('job.ngc', contentSha256: null);
        incoming.add(_resultFrame(ok: true, requestId: ''));

        await expectLater(
          future,
          throwsA(isA<InterpreterValidationOutdatedException>()),
        );
      });

      test('an error that answers another frame does not fail the one '
          'request in flight', () async {
        final future = service.validate('job.ngc', contentSha256: null);

        // A bridge that knows the key prints it empty on such an error.
        incoming.add(_errorFrame());
        incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));

        expect((await future).ok, isTrue);
      });

      group('an error from a bridge that predates the key', () {
        test('fails the one request in flight with its reason', () async {
          final future = service.validate('gone.ngc', contentSha256: null);
          incoming.add(_oldBridgeErrorFrame(detail: 'program not found: x'));

          await expectLater(
            future,
            throwsA(
              isA<InterpreterValidationException>().having(
                (e) => e.message,
                'message',
                contains('program not found: x'),
              ),
            ),
          );
        });

        test('fails neither of two requests in flight', () async {
          final first = service.validate('a.ngc', contentSha256: null);
          final second = service.validate('b.ngc', contentSha256: null);

          // Nothing says which of the two it answers.
          incoming.add(_oldBridgeErrorFrame());
          incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));
          incoming.add(_resultFrame(ok: true, requestId: requestIdOf(1)));

          expect((await first).ok, isTrue);
          expect((await second).ok, isTrue);
        });
      });

      test("the bridge's refusal of this request fails it with the "
          'detail', () async {
        final future = service.validate('gone.ngc', contentSha256: null);
        incoming.add(
          _errorFrame(
            requestId: requestIdOf(0),
            detail: "program not found: 'gone.ngc'",
          ),
        );

        await expectLater(
          future,
          throwsA(
            isA<InterpreterValidationException>().having(
              (e) => e.message,
              'message',
              contains("program not found: 'gone.ngc'"),
            ),
          ),
        );
      });

      test('an error that answers another frame is ignored', () async {
        final first = service.validate('a.ngc', contentSha256: null);
        final second = service.validate('b.ngc', contentSha256: null);

        incoming.add(_errorFrame());
        incoming.add(_errorFrame(requestId: requestIdOf(0)));
        incoming.add(_resultFrame(ok: true, requestId: requestIdOf(1)));

        await expectLater(first, _throwsValidationException);
        expect((await second).ok, isTrue);
      });
    });

    group('link (§spec:derived-state)', () {
      test('a validation in flight fails when the link closes', () async {
        final future = service.validate('job.ngc', contentSha256: null);
        final failed = expectLater(future, _throwsValidationException);

        link.emit(const CncDisconnected());

        // Well inside the timeout: the close ends the wait.
        await failed.timeout(const Duration(milliseconds: 500));
      });

      test('a reply on the next link does not answer a request of the '
          'previous one', () async {
        final future = service.validate('job.ngc', contentSha256: null);
        final failed = expectLater(future, _throwsValidationException);

        link.emit(const CncDisconnected());
        link.emit(_reopened);
        incoming.add(_resultFrame(ok: true, requestId: requestIdOf(0)));

        await failed;
      });

      test('a reconnect sends the keys a first connection sends', () async {
        unawaited(
          service
              .validate('job.ngc', contentSha256: null)
              .catchError((_) => _valid),
        );
        link.emit(const CncDisconnected());
        link.emit(_reopened);
        unawaited(
          service
              .validate('job.ngc', contentSha256: null)
              .catchError((_) => _valid),
        );

        expect(requestIdOf(1), requestIdOf(0));
      });

      test('sends nothing and throws with no link open', () async {
        link.emit(const CncDisconnected());

        await expectLater(
          service.validate('job.ngc', contentSha256: null),
          _throwsValidationException,
        );
        expect(sent, isEmpty);
      });
    });

    group('program checksum (§spec:controller-interpreter-validation)', () {
      test('a verdict on the bytes the app holds stands', () async {
        final future = service.validate(
          'job.ngc',
          contentSha256: _fetchedChecksum,
        );
        incoming.add(
          _resultFrame(
            ok: true,
            requestId: requestIdOf(0),
            sha256: _fetchedChecksum,
          ),
        );

        expect((await future).ok, isTrue);
      });

      test('a verdict on a file changed since the fetch is no verdict on the '
          'program held', () async {
        final future = service.validate(
          'job.ngc',
          contentSha256: _fetchedChecksum,
        );
        incoming.add(
          _resultFrame(
            ok: true,
            requestId: requestIdOf(0),
            sha256: _changedChecksum,
          ),
        );

        await expectLater(future, _throwsValidationException);
      });

      test('compares the checksums whatever the case of their hex '
          'digits', () async {
        final future = service.validate(
          'job.ngc',
          contentSha256: _fetchedChecksum.toUpperCase(),
        );
        incoming.add(
          _resultFrame(
            ok: true,
            requestId: requestIdOf(0),
            sha256: _fetchedChecksum,
          ),
        );

        expect((await future).ok, isTrue);
      });

      test('a program held with no checksum takes the verdict', () async {
        final future = service.validate('job.ngc', contentSha256: null);
        incoming.add(
          _resultFrame(
            ok: true,
            requestId: requestIdOf(0),
            sha256: _changedChecksum,
          ),
        );

        expect((await future).ok, isTrue);
      });
    });
  });
}

const _valid = InterpreterValidationResult.valid;
