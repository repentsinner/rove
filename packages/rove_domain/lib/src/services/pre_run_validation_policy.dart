import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';

/// The distance mode and units a program starts in
/// (§spec:implicit-state-analysis).
typedef StartModes = ({DistanceMode distance, UnitMode units});

/// The start position a verdict reads (§spec:pre-run-validation): the
/// machine position, in machine coordinates, or null while none is known,
/// and whether the machine was at rest there.
typedef StartPosition = ({Point? machine, bool atRest});

/// When the controller's modal state is wanted for a comparison.
enum ModalStateOccasion {
  /// A program was read and its implicit assumptions found. The comparison
  /// is new, so the controller is asked whatever is already known.
  programRead,

  /// A run let go of the link. The next start begins in the modal state
  /// the run left, which is asked for only when it is not known.
  runEnded,
}

/// The rules of pre-run validation that decide what a check reads and
/// when it runs, as pure decisions (§spec:pre-run-validation,
/// §spec:layered-design).
///
/// Each function takes the facts and returns a verdict. It reads no clock
/// and holds no state, so every branch is testable as a table.
abstract final class PreRunValidationPolicy {
  /// The modes a controller holds after power-on, which a parse starts in
  /// until it is told otherwise.
  static final StartModes powerOnStartModes = (
    distance: const GCodeModalState().distanceMode,
    units: const GCodeModalState().units,
  );

  /// The distance mode and units a program starts in.
  ///
  /// A mode the program sets before its first move is its own, and the
  /// parser reads it from the file. A mode it assumes ([assumed], the
  /// fields of its implicit-state warnings) is the one [modalState]
  /// reports, and the power-on mode while the controller's is unknown
  /// (§spec:implicit-state-analysis).
  ///
  /// The start modes are a fact about where the run began. While a run
  /// holds the link ([runHoldsLink]), or a controller-level check holds
  /// the machine ([validationHoldsMachine]), the controller reports the
  /// modal state the program has reached, so the modes the run started in
  /// hold: [held] is this function's previous result, null when none is
  /// kept (§spec:derived-state).
  static StartModes startModes({
    required StartModes? held,
    required bool runHoldsLink,
    required bool validationHoldsMachine,
    required ActiveCodes? modalState,
    required Set<ModalField> assumed,
  }) {
    if (held != null && (runHoldsLink || validationHoldsMachine)) return held;
    if (modalState == null) return powerOnStartModes;

    return (
      distance:
          assumed.contains(ModalField.distanceMode) && modalState.hasCode('G91')
          ? DistanceMode.incremental
          : powerOnStartModes.distance,
      units: assumed.contains(ModalField.units) && modalState.hasCode('G20')
          ? UnitMode.inches
          : powerOnStartModes.units,
    );
  }

  /// Whether the machine is at rest for a start: the controller at rest
  /// and no jog active. The controller reports a jog only after its line
  /// has gone, so [controllerAtRest] alone shows rest while a sent jog
  /// moves the machine (§spec:jogging).
  static bool atRestForStart({
    required bool controllerAtRest,
    required bool jogActive,
  }) => controllerAtRest && !jogActive;

  /// The start position a check of the loaded program reads, or null when
  /// its shape does not depend on one (§spec:pre-run-validation).
  ///
  /// [dependsOnStart] is whether the shape, parsed in the start modes,
  /// depends on its start position. It is null while no such parse is
  /// held, and the shape is then read as depending on it: a check parses
  /// it and asks again.
  ///
  /// During a run the position the run began from holds, because the
  /// machine position moves as the program runs: [runStart] while
  /// [runHoldsLink], at rest. A run whose start no one recorded reads the
  /// moving [machinePosition], from which no check runs.
  ///
  /// While a controller-level check holds the machine
  /// ([validationHoldsMachine]) the controller reports no rest, and the
  /// machine stays where the check began: [validationStart].
  static StartPosition? startPosition({
    required bool? dependsOnStart,
    required bool validationHoldsMachine,
    required StartPosition? validationStart,
    required Point? runStart,
    required bool runHoldsLink,
    required Point? machinePosition,
    required bool atRest,
  }) {
    if (dependsOnStart == false) return null;
    if (validationHoldsMachine) return validationStart;
    if (runStart != null && runHoldsLink) {
      return (machine: runStart, atRest: true);
    }

    return (machine: machinePosition, atRest: atRest);
  }

  /// Whether a check would read a start position the machine is moving
  /// through. No check runs from it: the per-segment check runs at rest,
  /// and its result is the verdict (§spec:pre-run-validation).
  ///
  /// With no envelope ([envelopeKnown] false) a check reads no start
  /// position, and neither does a shape that does not depend on one
  /// ([start] null).
  static bool startIsMoving({
    required bool envelopeKnown,
    required StartPosition? start,
  }) => envelopeKnown && start?.atRest == false;

  /// Whether a check holds off until the machine rests: it would read a
  /// moving start position ([startIsMoving]) for a shape parsed in its
  /// start modes ([shapeParsed]). A shape not parsed in them may read no
  /// start position, so a check parses it to find out.
  static bool waitsForRest({
    required bool envelopeKnown,
    required StartPosition? start,
    required bool shapeParsed,
  }) =>
      shapeParsed && startIsMoving(envelopeKnown: envelopeKnown, start: start);

  /// Whether Stage 2 may start from the Stage 1 result held for the
  /// current inputs (§spec:pre-run-validation).
  ///
  /// This is the decision made when a fact changes after Stage 1 has
  /// settled (the machine comes to rest, the link becomes operational),
  /// and part of the one Stage 1 makes as it completes. That one also
  /// weighs whether its caller has just ended a Stage 2 run and whether
  /// any controller-level check is wired, which stay with the holder.
  ///
  /// [stage1Held] is whether a Stage 1 result is held for the current
  /// inputs, and Stage 2 starts from none without one.
  /// [blockingFindings] is whether its report holds a blocking finding,
  /// null when Stage 1 checked no envelope and so holds no report. While
  /// a blocking finding stands Stage 2 does not run. A result with no
  /// report may still start it, because the controller can say whether
  /// it accepts the program: only characters the controller refuses
  /// ([refusedCharacters]) block it, and it needs the controller's
  /// configuration ([configurationKnown]). [machineFreeToRun] is whether
  /// the controller is connected and free to run a program, which a
  /// controller-level check needs.
  static bool stage2MayStart({
    required bool stage1Held,
    required bool? blockingFindings,
    required bool refusedCharacters,
    required bool configurationKnown,
    required bool machineFreeToRun,
  }) {
    if (!stage1Held || !machineFreeToRun) return false;

    return blockingFindings == null
        ? !refusedCharacters && configurationKnown
        : !blockingFindings;
  }

  /// Whether the controller is asked for its modal state on [occasion]
  /// (§spec:implicit-state-analysis).
  ///
  /// The modal state is what a program's implicit assumptions are
  /// compared against, so a program that assumes nothing
  /// ([programAssumesState] false) asks for none, and only an operational
  /// link can answer. A run that ended asks only while the modal state is
  /// unknown ([modalStateKnown] false).
  static bool asksForModalState({
    required ModalStateOccasion occasion,
    required bool programAssumesState,
    required bool modalStateKnown,
    required bool operational,
  }) =>
      operational &&
      programAssumesState &&
      (occasion == ModalStateOccasion.programRead || !modalStateKnown);
}
