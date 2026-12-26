import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_linuxcnc/src/http_program_upload_client.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

/// Builds a ProtoJSON file_upload_result body. int64 `size` rides the
/// wire as a string, mirroring the bridge serializer.
String _resultBody({
  required String path,
  required String sha256Hex,
  required int size,
}) => jsonEncode({
  'type': 'file_upload_result',
  'path': path,
  'sha256': sha256Hex,
  'size': '$size',
});

void main() {
  late _MockCommunicationRepository comms;

  setUp(() {
    comms = _MockCommunicationRepository();
  });

  HttpProgramUploadClient clientWith(HttpPut httpPut) =>
      HttpProgramUploadClient(communicationRepository: comms, httpPut: httpPut);

  group(
    'HttpProgramUploadClient URL derivation (§spec:linuxcnc-program-execution)',
    () {
      test(
        'ws:// control URL becomes http:// on the same host and port',
        () async {
          when(
            comms.getConnectionUrl,
          ).thenAnswer((_) async => 'ws://10.0.0.5:8000');
          final bytes = utf8.encode('G0 X0\n');
          late Uri seen;

          final client = clientWith((url, body) async {
            seen = url;
            return HttpPutResponse(
              statusCode: 200,
              body: _resultBody(
                path: '/p/rove/job.ngc',
                sha256Hex: sha256.convert(bytes).toString(),
                size: bytes.length,
              ),
            );
          });

          await client.upload('job.ngc', bytes);

          expect(seen.scheme, 'http');
          expect(seen.host, '10.0.0.5');
          expect(seen.port, 8000);
          expect(seen.pathSegments, ['files', 'job.ngc']);
        },
      );

      test('wss:// control URL becomes https://', () async {
        when(
          comms.getConnectionUrl,
        ).thenAnswer((_) async => 'wss://cnc.local:81');
        final bytes = utf8.encode('M2\n');
        late Uri seen;

        final client = clientWith((url, body) async {
          seen = url;
          return HttpPutResponse(
            statusCode: 200,
            body: _resultBody(
              path: '/rove/x.ngc',
              sha256Hex: sha256.convert(bytes).toString(),
              size: bytes.length,
            ),
          );
        });

        await client.upload('x.ngc', bytes);

        expect(seen.scheme, 'https');
        expect(seen.host, 'cnc.local');
        expect(seen.port, 81);
      });
    },
  );

  group(
    'HttpProgramUploadClient result handling (§spec:linuxcnc-program-execution)',
    () {
      test(
        'parses the result and returns the controller path and size',
        () async {
          when(
            comms.getConnectionUrl,
          ).thenAnswer((_) async => 'ws://host:8000');
          final bytes = utf8.encode('G1 X10 Y10\n');
          final digest = sha256.convert(bytes).toString();

          final client = clientWith(
            (url, body) async => HttpPutResponse(
              statusCode: 200,
              body: _resultBody(
                path: '/var/lib/linuxcnc/rove/panel.ngc',
                sha256Hex: digest,
                size: bytes.length,
              ),
            ),
          );

          final result = await client.upload('panel.ngc', bytes);

          expect(result.controllerPath, '/var/lib/linuxcnc/rove/panel.ngc');
          expect(result.sha256, digest);
          expect(result.size, bytes.length);
        },
      );

      test('the uploaded bytes reach the transport intact', () async {
        when(comms.getConnectionUrl).thenAnswer((_) async => 'ws://host:8000');
        final bytes = utf8.encode('G0 X1 Y2 Z3\nM2\n');
        late List<int> sent;

        final client = clientWith((url, body) async {
          sent = body;
          return HttpPutResponse(
            statusCode: 200,
            body: _resultBody(
              path: '/rove/p.ngc',
              sha256Hex: sha256.convert(bytes).toString(),
              size: bytes.length,
            ),
          );
        });

        await client.upload('p.ngc', bytes);

        expect(sent, bytes);
      });

      test('a checksum mismatch is a sync failure', () async {
        when(comms.getConnectionUrl).thenAnswer((_) async => 'ws://host:8000');
        final bytes = utf8.encode('G0 X0\n');

        final client = clientWith(
          (url, body) async => HttpPutResponse(
            statusCode: 200,
            body: _resultBody(
              path: '/rove/p.ngc',
              sha256Hex: 'deadbeef', // wrong digest
              size: bytes.length,
            ),
          ),
        );

        await expectLater(
          client.upload('p.ngc', bytes),
          throwsA(
            isA<ProgramUploadException>().having(
              (e) => e.message,
              'message',
              contains('checksum mismatch'),
            ),
          ),
        );
      });

      test('a non-200 status is reported as a rejection', () async {
        when(comms.getConnectionUrl).thenAnswer((_) async => 'ws://host:8000');

        final client = clientWith(
          (url, body) async =>
              const HttpPutResponse(statusCode: 400, body: '{"error":"bad"}'),
        );

        await expectLater(
          client.upload('p.ngc', utf8.encode('x')),
          throwsA(
            isA<ProgramUploadException>().having(
              (e) => e.message,
              'message',
              contains('HTTP 400'),
            ),
          ),
        );
      });

      test('no active connection fails before any transport call', () async {
        when(comms.getConnectionUrl).thenAnswer((_) async => null);
        var called = false;

        final client = clientWith((url, body) async {
          called = true;
          return const HttpPutResponse(statusCode: 200, body: '{}');
        });

        await expectLater(
          client.upload('p.ngc', utf8.encode('x')),
          throwsA(isA<ProgramUploadException>()),
        );
        expect(called, isFalse);
      });
    },
  );
}
