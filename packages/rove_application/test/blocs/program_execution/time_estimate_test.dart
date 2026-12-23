import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final file = GCodeFile(
    filename: 'test.gcode',
    content: 'G1 X10 F100\n',
    lineCount: 1,
  );

  ProgramExecutionRunning running({
    required int totalCommands,
    int? currentLineIndex,
  }) => ProgramExecutionRunning(
    programFile: file,
    totalCommands: totalCommands,
    commandsSent: 0,
    commandsAcknowledged: 0,
    startTime: DateTime(2026),
    lastUpdate: DateTime(2026),
    currentLineIndex: currentLineIndex,
  );

  const profileTotal = Duration(seconds: 100);

  group('ProgramExecutionRunning time estimates', () {
    test('remaining scales the total by remaining progress', () {
      // currentLineIndex 4 of 10 → progress 0.5 → 50s remaining.
      final state = running(totalCommands: 10, currentLineIndex: 4);
      expect(state.progress, closeTo(0.5, 0.001));
      expect(
        state.estimatedTimeRemaining(profileTotal: profileTotal),
        const Duration(seconds: 50),
      );
    });

    test('remaining is the full total at the start', () {
      expect(
        running(
          totalCommands: 10,
        ).estimatedTimeRemaining(profileTotal: profileTotal),
        const Duration(seconds: 100),
      );
    });

    test('remaining reaches zero at the last line', () {
      // currentLineIndex 9 of 10 → progress 1.0 → 0s remaining.
      expect(
        running(
          totalCommands: 10,
          currentLineIndex: 9,
        ).estimatedTimeRemaining(profileTotal: profileTotal),
        Duration.zero,
      );
    });

    test('no profile falls back to null when no commands have been sent', () {
      final state = running(totalCommands: 10);
      expect(state.estimatedTimeRemaining(profileTotal: null), isNull);
    });
  });
}
