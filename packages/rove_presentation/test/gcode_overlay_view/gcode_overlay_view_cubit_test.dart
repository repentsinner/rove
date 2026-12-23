import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

class MockFileManagementBloc
    extends MockBloc<FileManagementEvent, FileManagementState>
    implements FileManagementBloc {}

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

class MockInlayHintSettingsCubit extends MockCubit<InlayHintSettings>
    implements InlayHintSettingsCubit {}

GCodeFile _testFile({String? content}) => GCodeFile(
  filename: 'test.nc',
  content: content ?? 'G0 X0 Y0\nG1 X10 Y10 F1000\n',
  lineCount: 2,
);

FileManagementState _fileState(GCodeFile file) {
  final lines = file.content.split('\n');
  return FileManagementState(
    entries: const [ProgramDirectoryEntry(path: 'p.ngc', size: 0)],
    selectedFile: file,
    modalSnapshots: GCodeModalStateTracker.buildSnapshots(lines),
  );
}

ProgramExecutionRunning _running(GCodeFile file, {int? line}) =>
    ProgramExecutionRunning(
      programFile: file,
      totalCommands: 2,
      commandsSent: 1,
      commandsAcknowledged: 0,
      startTime: DateTime(2026),
      lastUpdate: DateTime(2026),
      currentLineIndex: line,
      programLines: file.content.split('\n'),
    );

/// A mock source the test drives: `state` follows the last emit.
class _Source<S> {
  _Source(this.current);

  S current;
  final StreamController<S> controller = StreamController<S>.broadcast();

  void stub(BlocBase<S> mock) {
    when(() => mock.state).thenAnswer((_) => current);
    when(() => mock.stream).thenAnswer((_) => controller.stream);
  }

  void emit(S next) {
    current = next;
    controller.add(next);
  }
}

void main() {
  late MockFileManagementBloc fileBloc;
  late MockProgramExecutionBloc executionBloc;
  late MockInlayHintSettingsCubit hintsCubit;
  late _Source<FileManagementState> files;
  late _Source<ProgramExecutionState> execution;
  late _Source<InlayHintSettings> hints;

  setUp(() {
    fileBloc = MockFileManagementBloc();
    executionBloc = MockProgramExecutionBloc();
    hintsCubit = MockInlayHintSettingsCubit();
    files = _Source(FileManagementState())..stub(fileBloc);
    execution = _Source<ProgramExecutionState>(const ProgramExecutionIdle())
      ..stub(executionBloc);
    hints = _Source(InlayHintSettings.defaults)..stub(hintsCubit);
  });

  tearDown(() async {
    await files.controller.close();
    await execution.controller.close();
    await hints.controller.close();
  });

  GCodeOverlayViewCubit buildCubit() => GCodeOverlayViewCubit(
    fileManagementBloc: fileBloc,
    programExecutionBloc: executionBloc,
    inlayHintSettingsCubit: hintsCubit,
  );

  /// Collect the cubit's emits while [act] runs.
  Future<List<GCodeOverlayViewState>> emitsDuring(
    GCodeOverlayViewCubit cubit,
    void Function() act,
  ) async {
    final emitted = <GCodeOverlayViewState>[];
    final sub = cubit.stream.listen(emitted.add);
    act();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    return emitted;
  }

  group('GCodeOverlayViewCubit projection', () {
    test('hides with no file selected', () async {
      final cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state.isVisible, isFalse);
      expect(cubit.state.lines, isEmpty);
    });

    test('shows the selected file without an active line', () async {
      final file = _testFile();
      files.current = _fileState(file);
      final cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state.lines, file.content.split('\n'));
      expect(cubit.state.activeLineIndex, isNull);
      expect(cubit.state.modalSnapshots, same(files.current.modalSnapshots));
    });

    test('hides an empty selected file', () async {
      files.current = _fileState(_testFile(content: ''));
      final cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state.isVisible, isFalse);
    });

    test('follows the execution cursor while running', () async {
      final file = _testFile();
      files.current = _fileState(file);
      final running = _running(file, line: 1);
      execution.current = running;
      final cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state.lines, same(running.programLines));
      expect(cubit.state.activeLineIndex, 1);
    });

    test('names the program whose lines it shows', () async {
      final selected = _testFile();
      final run = _testFile(content: 'G0 Z5\nG1 Z0 F100\n');
      files.current = _fileState(selected);
      final cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state.program, same(selected));

      final emitted = await emitsDuring(
        cubit,
        () => execution.emit(_running(run, line: 0)),
      );
      expect(emitted.single.program, same(run));
    });

    // @spec §spec:user-tasks — Show line reveals the line a task names. The
    // revealed line is the UI's own state: no run holds it, a run's line
    // takes the overlay, and a change of program lets it go.
    test('reveals a line the operator asks to see, with no run', () async {
      files.current = _fileState(_testFile());
      final cubit = buildCubit();
      addTearDown(cubit.close);

      cubit.revealLine(1);

      expect(cubit.state.revealedLineIndex, 1);
      expect(cubit.state.activeLineIndex, isNull);
    });

    test('a run shows its own line, not the revealed one', () async {
      final file = _testFile();
      files.current = _fileState(file);
      final cubit = buildCubit();
      addTearDown(cubit.close);
      cubit.revealLine(1);

      await emitsDuring(cubit, () => execution.emit(_running(file, line: 0)));

      expect(cubit.state.activeLineIndex, 0);
      expect(cubit.state.revealedLineIndex, isNull);
    });

    test('a change of program lets the revealed line go', () async {
      files.current = _fileState(_testFile());
      final cubit = buildCubit();
      addTearDown(cubit.close);
      cubit.revealLine(1);

      await emitsDuring(
        cubit,
        () => files.emit(_fileState(_testFile(content: 'G0 Z5\nG0 Z6'))),
      );

      expect(cubit.state.revealedLineIndex, isNull);
    });

    // @spec §spec:derived-state — the cursor projects the owner's program
    // counter, so an ended run shows no line; the outcome event names it.
    test('shows no line once a run has ended', () async {
      final file = _testFile();
      files.current = _fileState(file);
      execution.current = ProgramExecutionError(
        programFile: file,
        lineReached: 1,
        startTime: DateTime(2026),
      );
      final cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state.lines, file.content.split('\n'));
      expect(cubit.state.activeLineIndex, isNull);
    });
  });

  group('GCodeOverlayViewCubit rebuild scope', () {
    test('an acknowledgement on the same line emits nothing', () async {
      final file = _testFile();
      files.current = _fileState(file);
      final running = _running(file, line: 0);
      execution.current = running;
      final cubit = buildCubit();
      addTearDown(cubit.close);

      final emitted = await emitsDuring(
        cubit,
        () => execution.emit(
          running.copyWith(
            commandsSent: 2,
            commandsAcknowledged: 1,
            lastUpdate: DateTime(2026, 1, 1, 0, 0, 1),
          ),
        ),
      );

      expect(emitted, isEmpty);
    });

    test('an active-line change emits once', () async {
      final file = _testFile();
      files.current = _fileState(file);
      final running = _running(file, line: 0);
      execution.current = running;
      final cubit = buildCubit();
      addTearDown(cubit.close);

      final emitted = await emitsDuring(
        cubit,
        () => execution.emit(
          running.copyWith(
            currentLineIndex: 1,
            lastUpdate: DateTime(2026, 1, 1, 0, 0, 1),
          ),
        ),
      );

      expect(emitted, hasLength(1));
      expect(emitted.single.activeLineIndex, 1);
      expect(emitted.single.lines, same(running.programLines));
    });

    test('splits the selected file once', () async {
      final file = _testFile();
      files.current = _fileState(file);
      final cubit = buildCubit();
      addTearDown(cubit.close);
      final lines = cubit.state.lines;

      // A file-state change that leaves the selection alone, such as the
      // directory listing refreshing, keeps the split lines.
      final emitted = await emitsDuring(
        cubit,
        () => files.emit(files.current.copyWith(isLoading: true)),
      );

      expect(emitted, isEmpty);
      expect(cubit.state.lines, same(lines));
    });

    test('a hint-settings change emits', () async {
      files.current = _fileState(_testFile());
      final cubit = buildCubit();
      addTearDown(cubit.close);

      const natural = InlayHintSettings(
        annotationStyle: AnnotationStyle.naturalLanguage,
      );
      final emitted = await emitsDuring(cubit, () => hints.emit(natural));

      expect(emitted.single.hintSettings, natural);
    });

    test('cancels subscriptions on close', () async {
      final cubit = buildCubit();
      await cubit.close();

      expect(files.controller.hasListener, isFalse);
      expect(execution.controller.hasListener, isFalse);
      expect(hints.controller.hasListener, isFalse);
    });
  });
}
