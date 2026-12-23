import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// Verifies the [JobSessionRepository] contract with an in-memory implementation.
class InMemoryJobSessionRepository implements JobSessionRepository {
  JobSession? _session;

  @override
  Future<JobSession?> load() async => _session;

  @override
  Future<void> save(JobSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}

void main() {
  late InMemoryJobSessionRepository repo;

  setUp(() {
    repo = InMemoryJobSessionRepository();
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

  group('JobSessionRepository contract', () {
    test('load returns null when no session saved', () async {
      expect(await repo.load(), isNull);
    });

    test('save then load returns same session', () async {
      final session = createSession();
      await repo.save(session);

      final loaded = await repo.load();
      expect(loaded, equals(session));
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

    test('clear is idempotent on empty repo', () async {
      await repo.clear();
      expect(await repo.load(), isNull);
    });
  });
}
