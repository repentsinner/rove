import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 3, 25, 12);
  final wcoSnapshot = Point.xyz(-100.0, -50.0, -25.0);

  JobSession makeSession({
    String? sessionId,
    String? controllerId,
    String? filePath,
    String? fileContentHash,
    int? lastAcknowledgedIndex,
    int? lastReportedLineNumber,
    WorkCoordinateSystem? activeCoordinateSystem,
    Point? wco,
    JobExecutionState? executionState,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return JobSession(
      sessionId: sessionId ?? 'sess-001',
      controllerId: controllerId ?? 'ctrl-abc123',
      filePath: filePath ?? '/path/to/file.nc',
      fileContentHash: fileContentHash ?? 'sha256-deadbeef',
      lastAcknowledgedIndex: lastAcknowledgedIndex ?? 42,
      lastReportedLineNumber: lastReportedLineNumber ?? 100,
      activeCoordinateSystem:
          activeCoordinateSystem ?? WorkCoordinateSystem.g54,
      wco: wco ?? wcoSnapshot,
      executionState: executionState ?? JobExecutionState.running,
      createdAt: createdAt ?? now,
      updatedAt: updatedAt ?? now,
    );
  }

  group('JobSession', () {
    test('constructs with all required fields', () {
      final session = makeSession();
      expect(session.sessionId, 'sess-001');
      expect(session.controllerId, 'ctrl-abc123');
      expect(session.filePath, '/path/to/file.nc');
      expect(session.fileContentHash, 'sha256-deadbeef');
      expect(session.lastAcknowledgedIndex, 42);
      expect(session.lastReportedLineNumber, 100);
      expect(session.activeCoordinateSystem, WorkCoordinateSystem.g54);
      expect(session.wco, wcoSnapshot);
      expect(session.executionState, JobExecutionState.running);
      expect(session.createdAt, now);
      expect(session.updatedAt, now);
    });

    test('throws on negative lastAcknowledgedIndex', () {
      expect(
        () => makeSession(lastAcknowledgedIndex: -1),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws on negative lastReportedLineNumber', () {
      expect(
        () => makeSession(lastReportedLineNumber: -1),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws on empty sessionId', () {
      expect(() => makeSession(sessionId: ''), throwsA(isA<ArgumentError>()));
    });

    test('throws on empty controllerId', () {
      expect(
        () => makeSession(controllerId: ''),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws on empty filePath', () {
      expect(() => makeSession(filePath: ''), throwsA(isA<ArgumentError>()));
    });

    test('throws on empty fileContentHash', () {
      expect(
        () => makeSession(fileContentHash: ''),
        throwsA(isA<ArgumentError>()),
      );
    });

    group('Equatable', () {
      test('equal sessions have same props', () {
        final a = makeSession();
        final b = makeSession();
        expect(a, equals(b));
      });

      test('different sessionId produces inequality', () {
        expect(makeSession(sessionId: 'a'), isNot(makeSession(sessionId: 'b')));
      });

      test('different executionState produces inequality', () {
        expect(
          makeSession(executionState: JobExecutionState.running),
          isNot(makeSession(executionState: JobExecutionState.paused)),
        );
      });
    });

    group('copyWith', () {
      test('returns identical when no overrides', () {
        final session = makeSession();
        expect(session.copyWith(), equals(session));
      });

      test('overrides lastAcknowledgedIndex', () {
        final session = makeSession();
        final updated = session.copyWith(lastAcknowledgedIndex: 99);
        expect(updated.lastAcknowledgedIndex, 99);
        expect(updated.sessionId, session.sessionId);
      });

      test('overrides executionState', () {
        final session = makeSession();
        final updated = session.copyWith(
          executionState: JobExecutionState.paused,
        );
        expect(updated.executionState, JobExecutionState.paused);
      });

      test('overrides updatedAt', () {
        final session = makeSession();
        final later = now.add(const Duration(seconds: 30));
        final updated = session.copyWith(updatedAt: later);
        expect(updated.updatedAt, later);
        expect(updated.createdAt, now);
      });
    });

    group('JSON serialization', () {
      test('round-trips through toJson/fromJson', () {
        final session = makeSession();
        final json = session.toJson();
        final restored = JobSession.fromJson(json);
        expect(restored, equals(session));
      });

      test('preserves all fields through JSON', () {
        final session = makeSession(
          executionState: JobExecutionState.paused,
          lastAcknowledgedIndex: 500,
          lastReportedLineNumber: 1023,
          activeCoordinateSystem: WorkCoordinateSystem.g55,
        );
        final json = session.toJson();
        final restored = JobSession.fromJson(json);

        expect(restored.sessionId, session.sessionId);
        expect(restored.controllerId, session.controllerId);
        expect(restored.filePath, session.filePath);
        expect(restored.fileContentHash, session.fileContentHash);
        expect(restored.lastAcknowledgedIndex, 500);
        expect(restored.lastReportedLineNumber, 1023);
        expect(restored.activeCoordinateSystem, WorkCoordinateSystem.g55);
        expect(restored.wco.x, session.wco.x);
        expect(restored.wco.y, session.wco.y);
        expect(restored.wco.z, session.wco.z);
        expect(restored.executionState, JobExecutionState.paused);
        expect(restored.createdAt, session.createdAt);
        expect(restored.updatedAt, session.updatedAt);
      });

      test('handles all execution states', () {
        for (final state in JobExecutionState.values) {
          final session = makeSession(executionState: state);
          final json = session.toJson();
          final restored = JobSession.fromJson(json);
          expect(restored.executionState, state);
        }
      });

      test('writes the active coordinate system as its G-code word', () {
        const g59point1 = WorkCoordinateSystem(systemNumber: 6);
        final json = makeSession(activeCoordinateSystem: g59point1).toJson();

        expect(json['activeCoordinateSystem'], 'G59.1');
      });

      test('round-trips every coordinate system, G54 to G59.3', () {
        for (var n = 0; n < WorkCoordinateSystem.systemCount; n++) {
          final wcs = WorkCoordinateSystem(systemNumber: n);
          final restored = JobSession.fromJson(
            makeSession(activeCoordinateSystem: wcs).toJson(),
          );
          expect(restored.activeCoordinateSystem, wcs, reason: wcs.gCodeName);
        }
      });

      test('rejects a coordinate system that names no system', () {
        for (final value in ['g54', 'G60', 'G59.4', '']) {
          final json = makeSession().toJson()
            ..['activeCoordinateSystem'] = value;
          expect(
            () => JobSession.fromJson(json),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                contains("'$value'"),
              ),
            ),
            reason: "'$value'",
          );
        }
      });

      test('rejects a coordinate system that is not a string', () {
        final json = makeSession().toJson()..['activeCoordinateSystem'] = 54;
        expect(
          () => JobSession.fromJson(json),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('54'),
            ),
          ),
        );
      });
    });
  });

  group('JobExecutionState', () {
    test('has expected values', () {
      expect(
        JobExecutionState.values,
        containsAll([
          JobExecutionState.running,
          JobExecutionState.paused,
          JobExecutionState.stopped,
          JobExecutionState.completed,
          JobExecutionState.alarm,
        ]),
      );
    });
  });
}
