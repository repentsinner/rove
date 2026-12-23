import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:test/test.dart';

/// @spec §road:expose-read-line-queue — the interpreter read frontier
/// (`stat.read_line`) and trajectory-planner depth (`queue`/`queue_full`)
/// surface verbatim; `interpreterReadLine` names the read frontier.
void main() {
  group('stat.interpreterReadLine', () {
    test('reads the interpreter read frontier verbatim', () {
      final stat = LinuxCncScenarios.running().stat;
      expect(stat.interpreterReadLine, stat.readLine);
      expect(stat.interpreterReadLine, 131);
    });

    test('leads the executing and motion lines (interpreter reads ahead)', () {
      final stat = LinuxCncScenarios.running().stat;
      expect(stat.interpreterReadLine, greaterThan(stat.currentLine));
      expect(stat.interpreterReadLine, greaterThan(stat.motionLine));
    });

    test('idle stat carries a zero read frontier', () {
      expect(LinuxCncScenarios.idle().stat.interpreterReadLine, 0);
    });
  });

  group('stat trajectory-planner depth', () {
    test('queue and queue_full transcribe as typed scalars', () {
      final stat = LinuxCncScenarios.running().stat;
      expect(stat.queue, 47);
      expect(stat.queueFull, isFalse);
    });
  });
}
