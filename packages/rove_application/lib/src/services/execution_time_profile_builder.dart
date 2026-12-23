import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('ExecutionTimeProfileBuilder');

/// Build an [ExecutionTimeProfile] for the Current Job pane's ETA from a
/// program's bytes and the machine definition (§spec:program-execution).
///
/// The estimate is **motion time at programmed feeds** — G1/G2/G3 paced by
/// their F word, G0 by the machine's rapid rate. It deliberately models
/// neither acceleration, tool-change dwell, nor live feed/rapid override
/// scaling; those refine the estimate and are deferred
/// (§road:execution-time-estimate-fidelity).
///
/// Returns null — so the pane falls back to a naive command-rate estimate
/// rather than a wrong one — when the rapid rate is not yet known (the
/// machine definition has not arrived), the program has no motion, or the
/// program fails to parse. The same builder serves both backends: Rove holds
/// the bytes either way (grbl reads the local folder; LinuxCNC fetched them
/// to render).
ExecutionTimeProfile? buildExecutionTimeProfile({
  required String content,
  required MachineDefinition? definition,
}) {
  final rapidRate = _rapidRateMmPerMin(definition);
  if (rapidRate == null) return null;

  final List<GCodeParserCommand> commands;
  try {
    commands = GCodeParser().parseString(content).motionCommands;
  } on Object catch (error, stack) {
    _log.warning('G-code parse failed; skipping time estimate', error, stack);
    return null;
  }
  if (commands.isEmpty) return null;

  return ExecutionTimeEstimator().buildProfile(
    commands,
    rapidRateMmPerMin: rapidRate,
  );
}

/// The run time profile held with the program and the machine definition
/// it was built from (§spec:memoized-derivations).
///
/// The build parses the whole program, so a reader that asks on every
/// status report gets the held profile while both inputs are the ones it
/// was built from.
final class RunTimeProfileMemo {
  _KeyedProfile? _held;

  /// Returns the profile of [program] under [definition], building it when
  /// either input differs from the held key. Null when [program] is absent
  /// or [buildExecutionTimeProfile] gives none.
  ExecutionTimeProfile? profileFor(
    GCodeFile? program,
    MachineDefinition? definition,
  ) {
    final held = _held;
    if (held != null &&
        identical(held.program, program) &&
        identical(held.definition, definition)) {
      return held.profile;
    }
    final profile = program == null
        ? null
        : buildExecutionTimeProfile(
            content: program.content,
            definition: definition,
          );
    _held = (program: program, definition: definition, profile: profile);
    return profile;
  }
}

/// A run time profile and the inputs it was built from.
typedef _KeyedProfile = ({
  GCodeFile? program,
  MachineDefinition? definition,
  ExecutionTimeProfile? profile,
});

/// Rapid rate is the slowest linear axis — the bottleneck that caps a
/// coordinated G0. Null when no linear axis reports a positive rate.
double? _rapidRateMmPerMin(MachineDefinition? definition) {
  if (definition == null) return null;
  double? slowest;
  for (final axis in Axis.linear) {
    final rate = definition.axisMaxRates[axis];
    if (rate == null || rate <= 0) continue;
    if (slowest == null || rate < slowest) slowest = rate;
  }
  return slowest;
}
