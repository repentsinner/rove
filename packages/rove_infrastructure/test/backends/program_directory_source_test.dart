import 'dart:io';

import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/program_directory_source.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

class _MockProfileRepository extends Mock implements ProfileRepository {}

MachineProfile _profile({String? programDirectory}) => MachineProfile(
  id: 'p1',
  name: 'Test',
  controllerAddress: 'ws://localhost:81',
  programDirectory: programDirectory,
);

ProgramDirectoryEntry _entry(String path) =>
    ProgramDirectoryEntry(path: path, size: 1);

/// A program directory that holds one file.
class _ListsOne implements ProgramDirectorySource {
  _ListsOne(this._path);

  final String _path;

  @override
  Future<ProgramDirectoryListing> list() async =>
      ProgramDirectoryListing(root: '/', entries: [_entry(_path)]);

  @override
  Future<GCodeFile> fetch(ProgramDirectoryEntry entry) async =>
      GCodeFile.fromContent(filename: entry.filename, content: 'G0\n');
}

/// A program saved as Latin-1: `(25` then the degree sign as the single
/// byte 0xB0, which no UTF-8 sequence starts with.
const List<int> _notUtf8 = [0x28, 0x32, 0x35, 0xB0, 0x29, 0x0A];

String _notUtf8Message(String path) =>
    '$path is not UTF-8 text. Save it as UTF-8 and load it again.';

void main() {
  group('LocalProgramDirectorySource (grblHAL, §spec:program-library)', () {
    late Directory tempDir;
    late _MockProfileRepository profiles;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('rove_progdir_test');
      profiles = _MockProfileRepository();
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('unset listing when active profile has no programDirectory', () async {
      when(profiles.getActiveProfile).thenAnswer((_) async => _profile());
      final source = LocalProgramDirectorySource(profileRepository: profiles);

      final listing = await source.list();

      expect(listing.isUnset, isTrue);
      expect(listing.root, isNull);
      expect(listing.entries, isEmpty);
    });

    test('lists nested .nc/.gcode/.ngc files relative to root', () async {
      File('${tempDir.path}/top.nc').writeAsStringSync('G0 X0\n');
      Directory('${tempDir.path}/cam').createSync();
      File('${tempDir.path}/cam/part.ngc').writeAsStringSync('G1 Y1\n');
      File('${tempDir.path}/cam/out.gcode').writeAsStringSync('G2 Z2\n');
      // Non-gcode file is excluded.
      File('${tempDir.path}/notes.txt').writeAsStringSync('hello\n');

      when(
        profiles.getActiveProfile,
      ).thenAnswer((_) async => _profile(programDirectory: tempDir.path));
      final source = LocalProgramDirectorySource(profileRepository: profiles);

      final listing = await source.list();

      expect(listing.isUnset, isFalse);
      expect(listing.root, tempDir.path);
      final paths = listing.entries.map((e) => e.path).toSet();
      expect(paths, {'top.nc', 'cam/part.ngc', 'cam/out.gcode'});
      final top = listing.entries.firstWhere((e) => e.path == 'top.nc');
      expect(top.size, 6);
    });

    test('empty (set) listing when directory holds no gcode files', () async {
      File('${tempDir.path}/readme.md').writeAsStringSync('x\n');
      when(
        profiles.getActiveProfile,
      ).thenAnswer((_) async => _profile(programDirectory: tempDir.path));
      final source = LocalProgramDirectorySource(profileRepository: profiles);

      final listing = await source.list();

      expect(listing.isUnset, isFalse);
      expect(listing.entries, isEmpty);
    });

    test('fetch reads the file bytes into a GCodeFile', () async {
      File('${tempDir.path}/job.ngc').writeAsStringSync('G0 X1\nG1 Y2\n');
      when(
        profiles.getActiveProfile,
      ).thenAnswer((_) async => _profile(programDirectory: tempDir.path));
      final source = LocalProgramDirectorySource(profileRepository: profiles);

      final file = await source.fetch(
        const ProgramDirectoryEntry(path: 'job.ngc', size: 11),
      );

      expect(file.filename, 'job.ngc');
      expect(file.content, 'G0 X1\nG1 Y2\n');
      expect(file.path, '${tempDir.path}/job.ngc');
    });

    test(
      'fetch of a file that is not UTF-8 says so and how to fix it',
      () async {
        File('${tempDir.path}/latin.ngc').writeAsBytesSync(_notUtf8);
        when(
          profiles.getActiveProfile,
        ).thenAnswer((_) async => _profile(programDirectory: tempDir.path));
        final source = LocalProgramDirectorySource(profileRepository: profiles);

        expect(
          () => source.fetch(
            const ProgramDirectoryEntry(path: 'latin.ngc', size: 9),
          ),
          throwsA(
            isA<ProgramDirectoryException>().having(
              (error) => error.message,
              'message',
              _notUtf8Message('latin.ngc'),
            ),
          ),
        );
      },
    );

    test('fetch throws when root is unset', () async {
      when(profiles.getActiveProfile).thenAnswer((_) async => _profile());
      final source = LocalProgramDirectorySource(profileRepository: profiles);

      expect(
        () => source.fetch(const ProgramDirectoryEntry(path: 'x.nc', size: 1)),
        throwsA(isA<ProgramDirectoryException>()),
      );
    });
  });

  group('SessionProgramDirectorySource (§spec:backend-seam)', () {
    late FakeConnectionStateProvider link;
    late _MockProfileRepository profiles;
    late Directory tempDir;

    setUp(() {
      link = FakeConnectionStateProvider();
      profiles = _MockProfileRepository();
      tempDir = Directory.systemTemp.createTempSync('rove_route_test');
    });

    tearDown(() async {
      await link.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    void connectTo(ControllerBackend backend) => link.emit(
      CncConnected(
        url: 'ws://controller.test',
        machineStatus: MachineStatus.idle,
        backend: backend,
      ),
    );

    /// A source over sessions that each hold a program directory of their
    /// own.
    SessionProgramDirectorySource sourceOver({
      required ProgramDirectorySource grblHal,
      required ProgramDirectorySource linuxCnc,
    }) => SessionProgramDirectorySource(
      sessions: LinkFollowingSessionHolder(
        drivers: ControllerBackendDrivers([
          StubControllerBackendDriver(
            ControllerBackend.grblHal,
            programDirectory: grblHal,
          ),
          StubControllerBackendDriver(
            ControllerBackend.linuxCnc,
            programDirectory: linuxCnc,
          ),
        ]),
        link: () => link,
      ),
    );

    test('a backend whose session holds the local source lists the local '
        'folder', () async {
      File('${tempDir.path}/a.nc').writeAsStringSync('G0\n');
      when(
        profiles.getActiveProfile,
      ).thenAnswer((_) async => _profile(programDirectory: tempDir.path));
      final source = sourceOver(
        grblHal: LocalProgramDirectorySource(profileRepository: profiles),
        linuxCnc: _ListsOne('remote.ngc'),
      );
      connectTo(ControllerBackend.grblHal);

      final listing = await source.list();
      expect(listing.entries.single.path, 'a.nc');
    });

    test('gives each call to the connected link\'s session', () async {
      final source = sourceOver(
        grblHal: _ListsOne('local.nc'),
        linuxCnc: _ListsOne('remote.ngc'),
      );

      connectTo(ControllerBackend.linuxCnc);
      expect((await source.list()).entries.single.path, 'remote.ngc');
      expect((await source.fetch(_entry('remote.ngc'))).filename, 'remote.ngc');

      link.emit(const CncDisconnected());
      connectTo(ControllerBackend.grblHal);
      expect((await source.list()).entries.single.path, 'local.nc');
    });

    /// @spec §spec:backend-detection — with no session the source behaves
    /// as on a closed link.
    test('lists as awaiting connection while no link is connected', () async {
      final source = sourceOver(
        grblHal: _ListsOne('local.nc'),
        linuxCnc: _ListsOne('remote.ngc'),
      );

      final listing = await source.list();
      expect(listing.isAwaitingConnection, isTrue);
      expect(listing.isUnset, isFalse);
      expect(listing.entries, isEmpty);
    });

    test('refuses a fetch while no link is connected', () async {
      final source = sourceOver(
        grblHal: _ListsOne('local.nc'),
        linuxCnc: _ListsOne('remote.ngc'),
      );

      await expectLater(
        source.fetch(_entry('local.nc')),
        throwsA(isA<ProgramDirectoryException>()),
      );
    });
  });
}
