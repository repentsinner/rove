import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final file = GCodeFile(filename: 'p.nc', content: 'G0 X0\nG1 X1\nM6 T2\n');
  final lines = file.content.split('\n');
  const commandToMotionIndex = {0: 0, 1: 1};
  const totalMotionCommands = 2;

  group('resolveExecutionCursor (§spec:program-execution)', () {
    // The single merge point: every active-program state must yield the same
    // cursor shape so the 3D scene and the gcode overlay cannot drift.
    test('all active states yield the cursor at the same line', () {
      final running = ProgramExecutionRunning(
        programFile: file,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: 1,
        programLines: lines,
        commandToMotionIndex: commandToMotionIndex,
        totalMotionCommands: totalMotionCommands,
      );
      final paused = ProgramExecutionPaused(
        programFile: file,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        currentLineIndex: 1,
        programLines: lines,
        commandToMotionIndex: commandToMotionIndex,
        totalMotionCommands: totalMotionCommands,
      );
      final toolChange = ProgramExecutionToolChange(
        programFile: file,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        currentLineIndex: 1,
        programLines: lines,
        commandToMotionIndex: commandToMotionIndex,
        totalMotionCommands: totalMotionCommands,
      );
      final aborting = ProgramExecutionAborting(
        programFile: file,
        startTime: DateTime(2026),
        currentLineIndex: 1,
        programLines: lines,
        commandToMotionIndex: commandToMotionIndex,
        totalMotionCommands: totalMotionCommands,
        controllerMessage: 'tool 2 not found',
      );

      final cursors = [
        running,
        paused,
        toolChange,
        aborting,
      ].map(resolveExecutionCursor).toList();

      for (final c in cursors) {
        expect(c, isNotNull);
        expect(c!.activeLineIndex, 1);
        expect(c.programLines, lines);
        expect(c.commandToMotionIndex, commandToMotionIndex);
        expect(c.totalMotionCommands, totalMotionCommands);
      }
      // Identical cursor across every active state — the lockstep guarantee.
      expect(cursors.toSet(), hasLength(1));
    });

    test('idle and terminal states yield no cursor', () {
      for (final exec in <ProgramExecutionState>[
        const ProgramExecutionInitial(),
        const ProgramExecutionIdle(),
        ProgramExecutionStarting(programFile: file, startTime: DateTime(2026)),
        ProgramExecutionError(programFile: file, startTime: DateTime(2026)),
        ProgramExecutionCompleted(
          programFile: file,
          totalCommands: 3,
          startTime: DateTime(2026),
          completionTime: DateTime(2026),
          executionDuration: Duration.zero,
        ),
      ]) {
        expect(
          resolveExecutionCursor(exec),
          isNull,
          reason: '${exec.runtimeType} should not yield a cursor',
        );
      }
    });
  });
}
