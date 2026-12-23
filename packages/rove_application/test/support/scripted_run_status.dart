import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/program_execution_use_case.dart';
import 'package:rove_domain/rove_domain.dart';

/// The run status a test reports through a mocked
/// [ProgramExecutionUseCase], standing in for the run's runner
/// (§spec:execution-pacing).
///
/// The bloc reads the status as a standing fact, so the script holds it:
/// [report] changes it and announces the change, as a runner does on a
/// report of its own, and [stands] changes it for the bloc to find when it
/// next reads, as after it reports the machine's activity. An ended run
/// reads as no run, as a runner's does.
class ScriptedRunStatus {
  ScriptedRunStatus(ProgramExecutionUseCase useCase) {
    when(() => useCase.runStatus).thenAnswer((_) => _status);
    when(() => useCase.runStatusChanges).thenAnswer((_) => _changes.stream);
    when(() => useCase.runPlan).thenAnswer((_) => plan);
    when(useCase.runEnded).thenAnswer((_) => _status = const RunNotRunning());
    when(useCase.reset).thenAnswer((_) => _status = const RunNotRunning());
  }

  final StreamController<void> _changes = StreamController<void>.broadcast();
  RunStatus _status = const RunNotRunning();

  /// The plan of a run the runner took up, or of a program it has since
  /// come to hold.
  ProgramRunPlan? plan;

  /// The status as it stands.
  RunStatus get status => _status;

  /// Changes the status and announces it.
  void report(RunStatus status) {
    _status = status;
    _changes.add(null);
  }

  /// Changes the status without announcing it.
  void stands(RunStatus status) => _status = status;

  /// Answers a control request as a runner whose controller accepted it:
  /// the run moves to [status].
  Future<Result<ProgramControlResult, ProgramError>> accepts(
    RunStatus status,
  ) async {
    report(status);
    return const Result.success(ProgramControlResult(commandSent: 'accepted'));
  }

  Future<void> close() => _changes.close();
}
