import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';

import '../blocs/pre_run_validation/pre_run_validation_state.dart';

/// The inputs a validation verdict was computed from
/// (§spec:memoized-derivations): the program value, the modes it starts
/// in, the start position, the work coordinate offset, and the work
/// envelope. An absent offset or envelope is null. The start position is
/// null for a program whose moves do not depend on it.
typedef ValidationInputs = ({
  GCodeFile program,
  StartModes startModes,
  StartPosition? start,
  Point? wco,
  WorkEnvelope? envelope,
});

/// Returns whether a verdict computed from [computed] holds for [current].
///
/// The program is keyed by its identity, so a program read again is
/// another key. With no envelope a verdict reads neither the start modes,
/// the start position nor the offset, so they are left out of the
/// comparison. A start position holds only at rest: a position the
/// machine passes through is no place a run starts from.
bool validationInputsMatch(
  ValidationInputs computed,
  ValidationInputs current,
) =>
    identical(computed.program, current.program) &&
    computed.envelope == current.envelope &&
    (current.envelope == null ||
        (computed.startModes == current.startModes &&
            computed.wco == current.wco &&
            _startsMatch(computed.start, current.start)));

bool _startsMatch(StartPosition? computed, StartPosition? current) =>
    switch ((computed, current)) {
      (null, null) => true,
      ((:final machine, atRest: true), (machine: final now, atRest: true)) =>
        machine == now,
      _ => false,
    };

/// Neutral publication point for the latest pre-run validation verdict.
///
/// [PreRunValidationCubit] owns the verdict and publishes each state here;
/// [ProgramRunBloc] reads it at cycle-start to enforce the start gate
/// (§spec:program-execution). This breaks the construction cycle — the
/// cubit depends on the bloc, so the bloc cannot depend on the cubit —
/// without the bloc re-deriving the predicate (§spec:system-lifecycle
/// predicate ownership).
///
/// The gate holds the verdict with the inputs it was computed from. The
/// owners of those inputs notify the cubit after they change, so a start
/// can read the gate before the cubit has recomputed. [validatedProgram]
/// compares the published inputs with the current ones at that read.
class PreRunValidationGate {
  PreRunValidationState _state = const PreRunValidationIdle();
  ValidationInputs? _inputs;
  bool _holdsMachine = false;
  bool _awaitsParse = false;

  /// Reads the validation inputs as their owners hold them now, or null
  /// when no program is loaded. The cubit installs it.
  ValidationInputs? Function()? readInputs;

  /// Runs when what the gate answers may have changed: a state was
  /// published, or an input of the published verdict changed. The start
  /// gate's owner installs it to republish its verdict.
  void Function()? onChanged;

  /// Tells [onChanged] that an input the published verdict was computed
  /// from may have changed, so [validatedProgram] may answer differently.
  /// The cubit calls it when an owner of an input notifies it.
  void inputsMayHaveChanged() => onChanged?.call();

  /// The latest validation state, published by [PreRunValidationCubit]
  /// whenever it emits.
  PreRunValidationState get state => _state;

  /// Publishes [state] with no inputs, as a verdict that reads none.
  set state(PreRunValidationState state) => publish(state);

  /// Publishes [state], computed from [inputs]. [holdsMachine] is whether
  /// the validation [state] reports in progress holds the controller where
  /// no motion executes, as check mode does. [awaitsParse] is whether it
  /// waits for the program's parse in the modes a start would run it in.
  void publish(
    PreRunValidationState state, {
    ValidationInputs? inputs,
    bool holdsMachine = false,
    bool awaitsParse = false,
  }) {
    _state = state;
    _inputs = inputs;
    _holdsMachine = holdsMachine;
    _awaitsParse = awaitsParse;
    onChanged?.call();
  }

  /// Returns the program the published verdict is for, or null when the
  /// inputs it was computed from are no longer the current ones.
  ///
  /// A validation that holds the machine names no program: it has no
  /// verdict yet, a run started under it would be fed to a controller that
  /// executes nothing, and leaving check mode resets the controller under
  /// the run.
  ///
  /// A validation that waits for a parse names no program either: nothing
  /// has checked the moves the controller would make.
  ///
  /// A verdict that reads a start position names its program only while
  /// the machine is at rest at that position, so it needs one to be known.
  GCodeFile? get validatedProgram {
    if (_holdsMachine || _awaitsParse) return null;
    final program = _state.program;
    final computed = _inputs;
    final read = readInputs;
    if (program == null || computed == null || read == null) return program;
    final current = read();
    final placed =
        computed.envelope == null ||
        computed.start == null ||
        computed.start?.machine != null;
    return current != null && placed && validationInputsMatch(computed, current)
        ? program
        : null;
  }
}
