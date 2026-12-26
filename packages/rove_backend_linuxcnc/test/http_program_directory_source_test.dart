import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_linuxcnc/src/http_program_directory_source.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

/// ProtoJSON file_listing body. int64 `size` rides the wire as a string,
/// mirroring the bridge serializer; `is_directory` is the proto field name.
String _listingBody(
  List<Map<String, Object>> entries, {
  String root = '/home/cnc/nc_files',
}) => jsonEncode({'type': 'file_listing', 'root': root, 'entries': entries});

/// A program saved as Latin-1: `(25` then the degree sign as the single
/// byte 0xB0, which no UTF-8 sequence starts with.
const List<int> _notUtf8 = [0x28, 0x32, 0x35, 0xB0, 0x29, 0x0A];

String _notUtf8Message(String path) =>
    '$path is not UTF-8 text. Save it as UTF-8 and load it again.';

void main() {
  group(
    'HttpProgramDirectorySource (LinuxCNC bridge, §spec:program-library)',
    () {
      late _MockCommunicationRepository comms;

      setUp(() {
        comms = _MockCommunicationRepository();
      });

      HttpProgramDirectorySource sourceWith({required HttpGet httpGet}) =>
          HttpProgramDirectorySource(
            communicationRepository: comms,
            httpGet: httpGet,
          );

      test('list GETs /files and parses entries', () async {
        when(
          comms.getConnectionUrl,
        ).thenAnswer((_) async => 'ws://10.0.0.5:8000');
        late Uri seen;
        final source = sourceWith(
          httpGet: (url) async {
            seen = url;
            return HttpGetResponse(
              statusCode: 200,
              headers: const {},
              body: utf8.encode(
                _listingBody([
                  {'path': 'part.ngc', 'size': '512', 'is_directory': false},
                  {
                    'path': 'rove/job.ngc',
                    'size': '2048',
                    'is_directory': false,
                  },
                ]),
              ),
            );
          },
        );

        final listing = await source.list();

        expect(seen, Uri.parse('http://10.0.0.5:8000/files'));
        expect(listing.isUnset, isFalse);
        // The bridge reports PROGRAM_PREFIX as the root; the Explorer labels
        // itself with its basename (§spec:program-library).
        expect(listing.root, '/home/cnc/nc_files');
        expect(listing.entries.length, 2);
        expect(listing.entries[0].path, 'part.ngc');
        expect(listing.entries[0].size, 512);
        expect(listing.entries[1].path, 'rove/job.ngc');
        expect(listing.entries[1].size, 2048);
      });

      test(
        'fetch GETs /files/{path}, verifies checksum, builds file',
        () async {
          when(
            comms.getConnectionUrl,
          ).thenAnswer((_) async => 'ws://10.0.0.5:8000');
          final bytes = utf8.encode('G0 X0\nG1 Y1\n');
          final digest = sha256.convert(bytes).toString();
          late Uri seen;
          final source = sourceWith(
            httpGet: (url) async {
              seen = url;
              return HttpGetResponse(
                statusCode: 200,
                headers: {'x-rove-sha256': digest},
                body: bytes,
              );
            },
          );

          final file = await source.fetch(
            const ProgramDirectoryEntry(path: 'rove/job.ngc', size: 12),
          );

          expect(seen, Uri.parse('http://10.0.0.5:8000/files/rove/job.ngc'));
          expect(file.filename, 'job.ngc');
          expect(file.content, 'G0 X0\nG1 Y1\n');
        },
      );

      test('fetch of a file that is not UTF-8 says so and how to fix '
          'it', () async {
        when(
          comms.getConnectionUrl,
        ).thenAnswer((_) async => 'ws://controller.test:8000');
        final source = sourceWith(
          httpGet: (url) async => HttpGetResponse(
            statusCode: 200,
            headers: {'x-rove-sha256': sha256.convert(_notUtf8).toString()},
            body: _notUtf8,
          ),
        );

        expect(
          () => source.fetch(
            const ProgramDirectoryEntry(path: 'rove/latin.ngc', size: 9),
          ),
          throwsA(
            isA<ProgramDirectoryException>().having(
              (error) => error.message,
              'message',
              _notUtf8Message('rove/latin.ngc'),
            ),
          ),
        );
      });

      test('fetch rejects on checksum mismatch', () async {
        when(
          comms.getConnectionUrl,
        ).thenAnswer((_) async => 'ws://10.0.0.5:8000');
        final bytes = utf8.encode('G0 X0\n');
        final source = sourceWith(
          httpGet: (url) async => HttpGetResponse(
            statusCode: 200,
            headers: const {'x-rove-sha256': 'deadbeef'},
            body: bytes,
          ),
        );

        expect(
          () => source.fetch(
            const ProgramDirectoryEntry(path: 'job.ngc', size: 6),
          ),
          throwsA(isA<ProgramDirectoryException>()),
        );
      });

      test('fetch rejects when the checksum header is absent', () async {
        when(
          comms.getConnectionUrl,
        ).thenAnswer((_) async => 'ws://10.0.0.5:8000');
        // The bridge always sets X-Rove-Sha256; an absent header means the
        // fetched-equals-stored proof cannot be made, so the bytes are
        // refused rather than accepted unverified.
        final source = sourceWith(
          httpGet: (url) async => HttpGetResponse(
            statusCode: 200,
            headers: const {},
            body: utf8.encode('G0 X0\n'),
          ),
        );

        expect(
          () => source.fetch(
            const ProgramDirectoryEntry(path: 'job.ngc', size: 6),
          ),
          throwsA(isA<ProgramDirectoryException>()),
        );
      });

      test('list throws when no active connection', () async {
        when(comms.getConnectionUrl).thenAnswer((_) async => null);
        final source = sourceWith(
          httpGet: (url) async =>
              const HttpGetResponse(statusCode: 200, headers: {}, body: []),
        );

        expect(source.list, throwsA(isA<ProgramDirectoryException>()));
      });
    },
  );
}
