import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('ExecutionTimeProfileBuilder');

/// Builds an [ExecutionTimeProfile] for the Current Job pane's ETA from a
/// program's moves and the machine definition (§spec:program-execution).
///
/// The estimate is **motion time at programmed feeds** — G1/G2/G3 paced by
/// their F word, G0 by the machine's rapid rate. It deliberately models
/// neither acceleration, tool-change dwell, nor live feed/rapid override
/// scaling; those refine the estimate and are deferred
/// (§road:execution-time-estimate-fidelity).
///
/// Returns null — so the pane falls back to a naive command-rate estimate
/// rather than a wrong one — when the rapid rate is not yet known (the
/// machine definition has not arrived) or the program has no motion. The same
/// builder serves both backends: Rove holds the program either way (grbl
/// reads the local folder; LinuxCNC fetched it to render).
ExecutionTimeProfile? buildExecutionTimeProfile({
  required List<GCodeParserCommand> commands,
  required MachineDefinition? definition,
}) {
  final rapidRate = _rapidRateMmPerMin(definition);
  if (rapidRate == null || commands.isEmpty) return null;

  return ExecutionTimeEstimator().buildProfile(
    commands,
    rapidRateMmPerMin: rapidRate,
  );
}

/// The run time profile held with the program and the machine definition
/// it was built from (§spec:memoized-derivations).
///
/// The build walks every move, so a reader that asks on every status report
/// gets the held profile while the inputs are the ones it was built from.
/// The moves of the loaded program come from the parse its processor holds,
/// so an estimate runs no parser on the UI isolate (§spec:frame-budget) and
/// follows the start modes the program is drawn in.
final class RunTimeProfileMemo {
  /// Reads the loaded program's parse from [_processing]. With none, each
  /// program is parsed here.
  RunTimeProfileMemo(this._processing);

  final GCodeProcessingService? _processing;
  _KeyedProfile? _held;

  /// Returns the profile of [program] under [definition], building it when
  /// either input or the parse held differs from the held key. Null when
  /// [program] is absent, while its parse is in flight, when it could not
  /// be read, and when [buildExecutionTimeProfile] gives none.
  ExecutionTimeProfile? profileFor(
    GCodeFile? program,
    MachineDefinition? definition,
  ) {
    final parse = _processing?.currentParsedData;
    final loaded = _processing?.currentFile;
    final held = _held;
    if (held != null &&
        identical(held.program, program) &&
        identical(held.definition, definition) &&
        identical(held.loaded, loaded) &&
        identical(held.parse, parse)) {
      return held.profile;
    }
    final commands = switch (program) {
      null => null,
      _ when definition == null => null,
      // A controller-paced run holds its own copy of the loaded program.
      _ when loaded != null && loaded.isSameProgramAs(program) =>
        parse?.motionCommands,
      _ => _parsedHere(program),
    };
    final profile = commands == null
        ? null
        : buildExecutionTimeProfile(commands: commands, definition: definition);
    _held = (
      program: program,
      definition: definition,
      loaded: loaded,
      parse: parse,
      profile: profile,
    );
    return profile;
  }

  /// The moves of a program the processor does not hold, such as one the
  /// controller runs while another is selected.
  static List<GCodeParserCommand>? _parsedHere(GCodeFile program) {
    try {
      return GCodeParser().parseString(program.content).motionCommands;
    } on Object catch (error, stack) {
      _log.warning('G-code parse failed; skipping time estimate', error, stack);
      return null;
    }
  }
}

/// A run time profile and the inputs it was built from.
typedef _KeyedProfile = ({
  GCodeFile? program,
  MachineDefinition? definition,
  GCodeFile? loaded,
  GCodePath? parse,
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
