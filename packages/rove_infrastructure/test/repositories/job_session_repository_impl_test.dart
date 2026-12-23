import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/job_session_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferencesJobSessionRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = SharedPreferencesJobSessionRepository();
  });

  JobSession createSession({String id = 'test-session'}) {
    return JobSession(
      sessionId: id,
      controllerId: 'ctrl-1',
      filePath: '/tmp/test.gcode',
      fileContentHash: 'abc123',
      lastAcknowledgedIndex: 42,
      lastReportedLineNumber: 100,
      activeCoordinateSystem: WorkCoordinateSystem.g54,
      wco: Point.xyz(10.0, 20.0, -30.0),
      executionState: JobExecutionState.running,
      createdAt: DateTime(2026, 3, 27, 12),
      updatedAt: DateTime(2026, 3, 27, 12, 5),
    );
  }

  group('SharedPreferencesJobSessionRepository', () {
    test('load returns null when no session saved', () async {
      expect(await repo.load(), isNull);
    });

    test('save then load round-trips session', () async {
      final session = createSession();
      await repo.save(session);

      final loaded = await repo.load();
      expect(loaded, isNotNull);
      expect(loaded!.sessionId, session.sessionId);
      expect(loaded.controllerId, session.controllerId);
      expect(loaded.filePath, session.filePath);
      expect(loaded.fileContentHash, session.fileContentHash);
      expect(loaded.lastAcknowledgedIndex, session.lastAcknowledgedIndex);
      expect(loaded.lastReportedLineNumber, session.lastReportedLineNumber);
      expect(loaded.activeCoordinateSystem, session.activeCoordinateSystem);
      expect(loaded.wco.x, session.wco.x);
      expect(loaded.wco.y, session.wco.y);
      expect(loaded.wco.z, session.wco.z);
      expect(loaded.executionState, session.executionState);
      expect(loaded.createdAt, session.createdAt);
      expect(loaded.updatedAt, session.updatedAt);
    });

    test('save overwrites previous session', () async {
      await repo.save(createSession(id: 'first'));
      await repo.save(createSession(id: 'second'));

      final loaded = await repo.load();
      expect(loaded!.sessionId, 'second');
    });

    test('clear removes persisted session', () async {
      await repo.save(createSession());
      await repo.clear();

      expect(await repo.load(), isNull);
    });

    test('load handles corrupt JSON gracefully', () async {
      // Write corrupt data directly.
      SharedPreferences.setMockInitialValues({
        'rove.activeJobSession': 'not-valid-json',
      });
      repo = SharedPreferencesJobSessionRepository();

      final loaded = await repo.load();
      expect(loaded, isNull);

      // Corrupt data should be cleared.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('rove.activeJobSession'), isNull);
    });

    test(
      'load logs, clears and skips a session naming no coordinate system',
      () async {
        final stored = createSession().toJson()
          ..['activeCoordinateSystem'] = 'g54';
        SharedPreferences.setMockInitialValues({
          'rove.activeJobSession': jsonEncode(stored),
        });
        repo = SharedPreferencesJobSessionRepository();
        final records = <LogRecord>[];
        final subscription = Logger.root.onRecord.listen(records.add);
        addTearDown(subscription.cancel);

        final loaded = await repo.load();

        expect(loaded, isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('rove.activeJobSession'), isNull);
        expect(
          records.map((r) => r.error),
          contains(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains("'g54'"),
            ),
          ),
        );
      },
    );

    test('every coordinate system round-trips', () async {
      for (var n = 0; n < WorkCoordinateSystem.systemCount; n++) {
        final wcs = WorkCoordinateSystem(systemNumber: n);
        await repo.save(createSession().copyWith(activeCoordinateSystem: wcs));
        final loaded = await repo.load();
        expect(loaded!.activeCoordinateSystem, wcs, reason: wcs.gCodeName);
      }
    });

    test('all execution states round-trip', () async {
      for (final state in JobExecutionState.values) {
        final session = createSession().copyWith(executionState: state);
        await repo.save(session);
        final loaded = await repo.load();
        expect(
          loaded!.executionState,
          state,
          reason: 'Failed for ${state.name}',
        );
      }
    });
  });
}
