import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/recorded_sessions.dart';

/// A profile store that answers later than a scripted opening takes. The
/// store reads a file, so a loaded machine answers this late.
const Duration _slowProfileStore = Duration(milliseconds: 300);

/// @spec §spec:derived-state — the replay drives the composed application
/// as its operator does, so what a suite sees depends on the scripted link
/// alone and not on how fast the machine under it runs.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final session in recordedSessions) {
    group('the ${session.name} session', () {
      late Directory documents;
      late List<String> opening;

      setUpAll(() async {
        documents = Directory.systemTemp.createTempSync('rove-harness');
        final bench = await SessionBench.start(session, documents);
        try {
          opening = await bench.open();
          await bench.selectProgram();
        } finally {
          await bench.dispose();
        }
      });

      tearDownAll(() => documents.deleteSync(recursive: true));

      // The operator connects from the profile the app shows and picks a
      // program the Explorer lists. A program picked before the profile
      // loads is fetched for another program folder, and its result is
      // dropped when the folder arrives.
      test('opens and selects its program the same over a profile store '
          'slower than the opening', () async {
        final bench = await SessionBench.start(
          session,
          documents,
          profileStoreLatency: _slowProfileStore,
        );
        try {
          final shown = bench.app.getIt<ProfileRepository>().activeProfile;
          final slowOpening = await bench.open();
          await bench.selectProgram();

          expect(
            shown,
            isNotNull,
            reason: 'the app was handed over before it showed its profile',
          );
          expect(bench.app.files.state.selectedFile, isNotNull);
          expect(slowOpening, opening);
        } finally {
          await bench.dispose();
        }
      });

      // A test that times out is torn down while its body still waits. The
      // service locator is one per process, so the body's later steps would
      // reach the app of the test that follows.
      test('an app that was torn down leaves the next app alone', () async {
        final ended = await SessionBench.start(session, documents);
        await ended.dispose();
        final bench = await SessionBench.start(session, documents);

        await expectLater(ended.open(), throwsStateError);
        await ended.dispose();

        expect(await bench.open(), opening);
        await bench.selectProgram();
        expect(bench.app.files.state.selectedFile, isNotNull);
      });

      test('a start that outlives its test composes nothing over the next '
          'app', () async {
        final outlived = expectLater(
          SessionBench.start(
            session,
            documents,
            profileStoreLatency: _slowProfileStore,
          ),
          throwsStateError,
        );
        // The first start is waiting on its profile store when the next
        // test begins.
        await pumpEventQueue();
        final bench = await SessionBench.start(session, documents);
        await outlived;

        expect(await bench.open(), opening);
        await bench.selectProgram();
        expect(bench.app.files.state.selectedFile, isNotNull);
      });
    });
  }
}
