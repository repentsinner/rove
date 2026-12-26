import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:program-library — what every program directory source
/// shares: the file name an entry shows, and reading a program as UTF-8.
void main() {
  group('ProgramDirectoryEntry.filename', () {
    test('is the last segment of a nested path', () {
      const entry = ProgramDirectoryEntry(path: 'rove/jobs/part.ngc', size: 1);

      expect(entry.filename, 'part.ngc');
    });

    test('is the whole path of a file at the root', () {
      const entry = ProgramDirectoryEntry(path: 'part.ngc', size: 1);

      expect(entry.filename, 'part.ngc');
    });
  });

  group('ProgramDirectoryEntry equality', () {
    test('holds for the same path and size only', () {
      const entry = ProgramDirectoryEntry(path: 'part.ngc', size: 1);

      expect(entry, const ProgramDirectoryEntry(path: 'part.ngc', size: 1));
      expect(
        entry.hashCode,
        const ProgramDirectoryEntry(path: 'part.ngc', size: 1).hashCode,
      );
      expect(entry, isNot(const ProgramDirectoryEntry(path: 'a.ngc', size: 1)));
      expect(
        entry,
        isNot(const ProgramDirectoryEntry(path: 'part.ngc', size: 2)),
      );
      expect(entry, isNot('part.ngc'));
    });
  });

  group('ProgramDirectoryListing.isUnset', () {
    test('holds only when no directory is configured', () {
      expect(const ProgramDirectoryListing.unset().isUnset, isTrue);
      expect(
        const ProgramDirectoryListing.awaitingConnection().isUnset,
        isFalse,
      );
      expect(const ProgramDirectoryListing(root: '/jobs').isUnset, isFalse);
    });
  });

  group('decodeProgramText', () {
    test('decodes UTF-8 bytes', () {
      expect(
        decodeProgramText(utf8.encode('G0 X1 (µm)\n'), 'a.nc'),
        'G0 X1 (µm)\n',
      );
    });

    test('names the file and the remedy when the bytes are not UTF-8', () {
      // 0xB0 is the degree sign in a legacy code page and no UTF-8 sequence.
      expect(
        () => decodeProgramText(const [0x47, 0x30, 0xB0], 'jobs/a.nc'),
        throwsA(
          isA<ProgramDirectoryException>().having(
            (e) => e.message,
            'message',
            'jobs/a.nc is not UTF-8 text. Save it as UTF-8 and load it again.',
          ),
        ),
      );
    });
  });
}
