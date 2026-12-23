import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../inlay_hint_settings/inlay_hint_settings_cubit.dart';

/// View-model cubit that projects [FileManagementBloc],
/// [ProgramExecutionBloc], and [InlayHintSettingsCubit] onto the fields the
/// G-code overlay renders: the lines, the active line, the modal snapshots,
/// and the hint settings.
///
/// The projection is what scopes the overlay's rebuilds
/// (§spec:widget-rebuild-scope). A running program emits on every
/// acknowledgement, but the overlay changes only when the active line
/// moves, so the cubit emits only when a projected field changes. Lines and
/// snapshots compare by identity, which stays O(1) however long the program
/// is.
class GCodeOverlayViewCubit extends Cubit<GCodeOverlayViewState> {
  final FileManagementBloc _fileManagementBloc;
  final ProgramExecutionBloc _programExecutionBloc;
  final InlayHintSettingsCubit _inlayHintSettingsCubit;

  late final StreamSubscription<FileManagementState> _fileSub;
  late final StreamSubscription<ProgramExecutionState> _executionSub;
  late final StreamSubscription<InlayHintSettings> _hintsSub;

  /// The selected file whose split lines and snapshots are cached below.
  /// A [GCodeFile]'s content is final, so its identity keys both.
  GCodeFile? _selectedFile;

  /// The line the operator asked to see, until the program changes or a
  /// run takes the overlay.
  int? _revealedLine;
  List<String> _selectedLines = const [];
  List<GCodeModalState> _selectedSnapshots = const [];

  GCodeOverlayViewCubit({
    required FileManagementBloc fileManagementBloc,
    required ProgramExecutionBloc programExecutionBloc,
    required InlayHintSettingsCubit inlayHintSettingsCubit,
  }) : _fileManagementBloc = fileManagementBloc,
       _programExecutionBloc = programExecutionBloc,
       _inlayHintSettingsCubit = inlayHintSettingsCubit,
       super(GCodeOverlayViewState.hidden) {
    _rebuild();
    _fileSub = _fileManagementBloc.stream.listen((_) => _rebuild());
    _executionSub = _programExecutionBloc.stream.listen((_) => _rebuild());
    _hintsSub = _inlayHintSettingsCubit.stream.listen((_) => _rebuild());
  }

  /// Refresh the cached split lines and snapshots when the selection moves.
  void _cacheSelection(FileManagementState fileState) {
    final file = fileState.selectedFile;
    if (identical(file, _selectedFile)) return;
    _selectedFile = file;
    _revealedLine = null;
    _selectedLines = file == null || file.content.isEmpty
        ? const []
        : List.unmodifiable(file.content.split('\n'));
    _selectedSnapshots = fileState.modalSnapshots;
  }

  /// Reveals [line] (0-based) of the selected program, at the operator's
  /// request (Show line, §spec:user-tasks). A run's own line takes the
  /// overlay while one holds it.
  void revealLine(int line) {
    _revealedLine = line;
    _rebuild();
  }

  void _rebuild() {
    final fileState = _fileManagementBloc.state;
    final executionState = _programExecutionBloc.state;
    _cacheSelection(fileState);

    final (program, lines, activeLineIndex) = _resolveLines(
      fileState,
      executionState,
    );
    // A run takes the overlay, so the line the operator asked to see goes.
    if (activeLineIndex != null) _revealedLine = null;
    final revealed = _revealedLine;
    // Cubit.emit drops a state equal to the current one.
    emit(
      GCodeOverlayViewState(
        program: program,
        lines: lines,
        activeLineIndex: activeLineIndex,
        revealedLineIndex: revealed != null && revealed < lines.length
            ? revealed
            : null,
        modalSnapshots: _selectedSnapshots,
        hintSettings: _inlayHintSettingsCubit.state,
      ),
    );
  }

  /// The program shown, its lines, and the active line among them; no
  /// lines hides the overlay.
  (GCodeFile?, List<String>, int?) _resolveLines(
    FileManagementState fileState,
    ProgramExecutionState executionState,
  ) {
    // During execution (Running/Paused/ToolChange/Aborting) the active line
    // comes from the shared [resolveExecutionCursor], the same merge point
    // the 3D scene reads, so the two cannot drift on the current line
    // (§spec:program-execution).
    final cursor = resolveExecutionCursor(executionState);
    if (cursor != null && cursor.programLines.isNotEmpty) {
      return (
        _runningProgram(executionState),
        cursor.programLines,
        cursor.activeLineIndex,
      );
    }
    if (!fileState.hasSelection) return (null, const [], null);
    return (_selectedFile, _selectedLines, null);
  }

  /// The program a state with an execution cursor is running.
  static GCodeFile? _runningProgram(ProgramExecutionState state) =>
      switch (state) {
        ProgramExecutionRunning(:final programFile) ||
        ProgramExecutionPaused(:final programFile) ||
        ProgramExecutionToolChange(:final programFile) ||
        ProgramExecutionAborting(:final programFile) => programFile,
        _ => null,
      };

  @override
  Future<void> close() {
    _fileSub.cancel();
    _executionSub.cancel();
    _hintsSub.cancel();
    return super.close();
  }
}

/// What the G-code overlay renders.
///
/// [lines] and [modalSnapshots] compare by identity: both are shared,
/// immutable lists, and a deep comparison would cost work that scales with
/// program size on every emit.
@immutable
class GCodeOverlayViewState {
  /// The overlay hidden: no file selected, or an empty one.
  static const hidden = GCodeOverlayViewState(
    program: null,
    lines: [],
    modalSnapshots: [],
    hintSettings: InlayHintSettings.defaults,
  );

  /// The program whose [lines] are shown, compared by identity. A
  /// validation report marks the lines only when it names this program.
  final GCodeFile? program;

  /// The program's lines, one entry per file line.
  final List<String> lines;

  /// Zero-based index of the executing line; null before a run.
  final int? activeLineIndex;

  /// Zero-based index of a line the operator asked to see (Show line),
  /// when no run holds the overlay; the UI's own state, not a run's.
  final int? revealedLineIndex;

  /// Modal state before each line, precomputed on file selection.
  final List<GCodeModalState> modalSnapshots;

  final InlayHintSettings hintSettings;

  const GCodeOverlayViewState({
    required this.program,
    required this.lines,
    required this.modalSnapshots,
    required this.hintSettings,
    this.activeLineIndex,
    this.revealedLineIndex,
  });

  bool get isVisible => lines.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is GCodeOverlayViewState &&
      identical(other.program, program) &&
      identical(other.lines, lines) &&
      other.activeLineIndex == activeLineIndex &&
      other.revealedLineIndex == revealedLineIndex &&
      identical(other.modalSnapshots, modalSnapshots) &&
      other.hintSettings == hintSettings;

  @override
  int get hashCode => Object.hash(
    identityHashCode(program),
    identityHashCode(lines),
    activeLineIndex,
    revealedLineIndex,
    identityHashCode(modalSnapshots),
    hintSettings,
  );
}
