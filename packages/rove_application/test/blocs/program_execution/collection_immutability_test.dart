// program_execution_state.dart is a part file — import via the bloc
import 'package:rove_application/src/blocs/program_execution/program_execution_bloc.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final testFile = GCodeFile(filename: 'test.gcode', content: 'G0 X0');

  group('ProgramExecutionRunning collection immutability', () {
    test('streamingErrors list is unmodifiable', () {
      final errors = [
        const StreamingError(
          lineIndex: 0,
          errorCode: 22,
          commandText: 'G0 X10',
        ),
      ];
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 10,
        commandsSent: 5,
        commandsAcknowledged: 3,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        streamingErrors: errors,
      );

      errors.add(
        const StreamingError(lineIndex: 1, errorCode: 33, commandText: 'G1 Y5'),
      );
      expect(state.streamingErrors, hasLength(1));

      expect(
        () => state.streamingErrors.add(
          const StreamingError(lineIndex: 2, errorCode: 34, commandText: 'G2'),
        ),
        throwsUnsupportedError,
      );
    });

    test('nWordToLineIndex map is unmodifiable', () {
      final mapping = {1: 0, 2: 1, 3: 2};
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 10,
        commandsSent: 5,
        commandsAcknowledged: 3,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        nWordToLineIndex: mapping,
      );

      mapping[4] = 3;
      expect(state.nWordToLineIndex, hasLength(3));

      expect(() => state.nWordToLineIndex[4] = 3, throwsUnsupportedError);
    });

    test('programLines list is unmodifiable', () {
      final lines = ['G0 X0', 'G1 Y10', 'M30'];
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 2,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        programLines: lines,
      );

      lines.add('G0 X100');
      expect(state.programLines, hasLength(3));

      expect(() => state.programLines.add('G0 X100'), throwsUnsupportedError);
    });

    // The overlay keys its rebuild on the lines' identity
    // (§spec:widget-rebuild-scope), and copying the program on every
    // acknowledgement costs work that scales with program size.
    test('programLines keeps its identity across copyWith and pause', () {
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 0,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        programLines: ['G0 X0', 'G1 Y10', 'M30'],
      );

      final acked = state.copyWith(
        commandsAcknowledged: 1,
        lastUpdate: DateTime.now(),
      );
      expect(acked.programLines, same(state.programLines));

      final paused = ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime.now(),
        programLines: acked.programLines,
      );
      expect(paused.programLines, same(state.programLines));
    });

    // Every acknowledgement emits a new state. Copying the index maps on
    // each one costs work that scales with program size (§spec:frame-budget).
    test('index maps keep their identity across emits', () {
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 0,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        nWordToLineIndex: {10: 0, 20: 1},
        commandToMotionIndex: {0: 0, 1: 1},
      );

      final acked = state.copyWith(
        commandsAcknowledged: 1,
        lastUpdate: DateTime.now(),
      );
      expect(acked.nWordToLineIndex, same(state.nWordToLineIndex));
      expect(acked.commandToMotionIndex, same(state.commandToMotionIndex));

      final paused = ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime.now(),
        nWordToLineIndex: acked.nWordToLineIndex,
        commandToMotionIndex: acked.commandToMotionIndex,
      );
      expect(paused.nWordToLineIndex, same(state.nWordToLineIndex));
      expect(paused.commandToMotionIndex, same(state.commandToMotionIndex));

      final toolChange = ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime.now(),
        nWordToLineIndex: paused.nWordToLineIndex,
        commandToMotionIndex: paused.commandToMotionIndex,
      );
      expect(toolChange.nWordToLineIndex, same(state.nWordToLineIndex));
      expect(toolChange.commandToMotionIndex, same(state.commandToMotionIndex));

      final aborting = ProgramExecutionAborting(
        programFile: testFile,
        startTime: DateTime.now(),
        nWordToLineIndex: acked.nWordToLineIndex,
        commandToMotionIndex: acked.commandToMotionIndex,
      ).copyWith(currentLineIndex: 1);
      expect(aborting.nWordToLineIndex, same(state.nWordToLineIndex));
      expect(aborting.commandToMotionIndex, same(state.commandToMotionIndex));
    });

    test('streamingErrors keeps its identity across emits', () {
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 0,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        streamingErrors: const [
          StreamingError(lineIndex: 0, errorCode: 22, commandText: 'G0 X10'),
        ],
      );

      final advanced = state.copyWith(
        currentLineIndex: 1,
        lastUpdate: DateTime.now(),
      );
      expect(advanced.streamingErrors, same(state.streamingErrors));

      final paused = ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime.now(),
        streamingErrors: advanced.streamingErrors,
      );
      expect(paused.streamingErrors, same(state.streamingErrors));
    });

    test('a frozen index map is a copy of its source', () {
      final source = {0: 0};
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 1,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        commandToMotionIndex: source,
      );

      source[1] = 1;
      expect(state.commandToMotionIndex, {0: 0});
      expect(() => state.commandToMotionIndex[2] = 2, throwsUnsupportedError);
    });

    test('commandToMotionIndex map is unmodifiable', () {
      final indices = {0: 0, 1: 1, 2: 2};
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 2,
        startTime: DateTime.now(),
        lastUpdate: DateTime.now(),
        commandToMotionIndex: indices,
      );

      indices[3] = 3;
      expect(state.commandToMotionIndex, hasLength(3));

      expect(() => state.commandToMotionIndex[3] = 3, throwsUnsupportedError);
    });
  });

  group('ProgramExecutionCompleted collection immutability', () {
    test('streamingErrors list is unmodifiable', () {
      final errors = [
        const StreamingError(
          lineIndex: 0,
          errorCode: 22,
          commandText: 'G0 X10',
        ),
      ];
      final state = ProgramExecutionCompleted(
        programFile: testFile,
        totalCommands: 10,
        startTime: DateTime.now(),
        completionTime: DateTime.now(),
        executionDuration: const Duration(minutes: 5),
        streamingErrors: errors,
      );

      errors.add(
        const StreamingError(lineIndex: 1, errorCode: 33, commandText: 'G1 Y5'),
      );
      expect(state.streamingErrors, hasLength(1));

      expect(
        () => state.streamingErrors.add(
          const StreamingError(lineIndex: 2, errorCode: 34, commandText: 'G2'),
        ),
        throwsUnsupportedError,
      );
    });
  });
}
