import 'package:equatable/equatable.dart';

import 'program_execution_bloc.dart';

/// The execution cursor — the single derivation of "where in the program we
/// are right now," consumed by every execution surface (the 3D scene and the
/// gcode overlay) so they cannot drift on the current line
/// (§spec:program-execution).
///
/// Non-null exactly while a program is actively loaded into the machine —
/// Running, Paused, ToolChange, and the interpreter-abort drain (Aborting,
/// §spec:linuxcnc-program-execution) — all of which carry the same cursor
/// fields. Null for idle, transient, and terminal states (surfaces handle
/// those themselves, e.g. the overlay's Error resume-point display).
class ExecutionCursor extends Equatable {
  final List<String> programLines;
  final int? activeLineIndex;
  final Map<int, int> commandToMotionIndex;
  final int totalMotionCommands;

  const ExecutionCursor({
    required this.programLines,
    required this.activeLineIndex,
    required this.commandToMotionIndex,
    required this.totalMotionCommands,
  });

  @override
  List<Object?> get props => [
    programLines,
    activeLineIndex,
    commandToMotionIndex,
    totalMotionCommands,
  ];
}

/// Resolve the execution cursor from the program FSM. The single merge point
/// both the gcode overlay and the 3D scene read, so adding a new execution
/// state updates both surfaces at once instead of one drifting behind the
/// other (the bug where the overlay froze through the abort drain while the
/// scene kept tracking).
ExecutionCursor? resolveExecutionCursor(ProgramExecutionState exec) =>
    switch (exec) {
      ProgramExecutionRunning(
        :final programLines,
        :final currentLineIndex,
        :final commandToMotionIndex,
        :final totalMotionCommands,
      ) ||
      ProgramExecutionPaused(
        :final programLines,
        :final currentLineIndex,
        :final commandToMotionIndex,
        :final totalMotionCommands,
      ) ||
      ProgramExecutionToolChange(
        :final programLines,
        :final currentLineIndex,
        :final commandToMotionIndex,
        :final totalMotionCommands,
      ) ||
      ProgramExecutionAborting(
        :final programLines,
        :final currentLineIndex,
        :final commandToMotionIndex,
        :final totalMotionCommands,
      ) => ExecutionCursor(
        programLines: programLines,
        activeLineIndex: currentLineIndex,
        commandToMotionIndex: commandToMotionIndex,
        totalMotionCommands: totalMotionCommands,
      ),
      _ => null,
    };
