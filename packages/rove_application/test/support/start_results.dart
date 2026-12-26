import 'package:rove_application/src/use_cases/program_execution_use_case.dart';
import 'package:rove_domain/rove_domain.dart';

/// The result of a start whose run consists of the named parts, with the
/// rest of its plan empty.
///
/// A run that is running as the start returns, unless the test says
/// otherwise.
StartProgramResult startedRun({
  required GCodeFile programFile,
  required int totalCommands,
  required Stream<StreamingProgress> progressStream,
  ReportedLines reportedLines = const ReportedLines.ofFile(),
  List<String> programLines = const [],
  Map<int, int> commandToMotionIndex = const {},
  int totalMotionCommands = 0,
  RunStatus status = const RunRunning(),
}) => StartProgramResult(
  plan: ProgramRunPlan(
    program: programFile,
    totalCommands: totalCommands,
    progress: progressStream,
    reportedLines: reportedLines,
    programLines: programLines,
    commandToMotionIndex: commandToMotionIndex,
    totalMotionCommands: totalMotionCommands,
  ),
  status: status,
);
