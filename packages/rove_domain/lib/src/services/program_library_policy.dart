import 'package:cnc_machine_domain/cnc_machine_domain.dart';

/// What a listing or a fetch reads besides the entry it names
/// (§spec:program-library): the active profile's program folder, which a
/// local directory is, and the generation of the open link, whose
/// controller owns a remote one. The link is null while it is closed.
typedef ProgramRequestSource = ({String? programDirectory, int? link});

/// Whether the result of a listing or a fetch is the one to use.
enum RequestStanding {
  /// The result is the latest of its kind, read from the current source.
  stands,

  /// A newer request of its kind has started. That one settles the state,
  /// so this result is dropped and nothing is shown for it.
  superseded,

  /// The program folder or the link changed while the result loaded, so
  /// it is of another directory. It is dropped, and the change that
  /// outdated it asks again.
  sourceChanged,
}

/// The rules of the program library, as pure decisions
/// (§spec:program-library, §spec:layered-design).
///
/// Each function takes the facts and returns a verdict. It reads no clock
/// and holds no state, so every branch is testable as a table.
abstract final class ProgramLibraryPolicy {
  /// Whether the file list may change: no feature is driving the machine
  /// and no run holds its program.
  ///
  /// [mode] is the lifecycle's mode classification, null where no
  /// lifecycle is read, and the files are then open to change as far as
  /// the machine goes. A machine that is executing, jogging, holding or
  /// changing a tool is [ModeClassification.featureActive].
  /// [runHoldsProgram] is whether a run holds its program
  /// (`ProgramExecutionPolicy.runHoldsProgram`), from its start until it
  /// ends, so no other program may replace it.
  static bool fileListMayChange({
    required ModeClassification? mode,
    required bool runHoldsProgram,
  }) => mode != ModeClassification.featureActive && !runHoldsProgram;

  /// Whether the result of a listing or a fetch that started under
  /// [asked] is the one to use, now that the source is [current]
  /// (§spec:memoized-derivations, long-running derivations). [latest] is
  /// whether no newer request of its kind has started.
  ///
  /// Requests run concurrently, so an older one can finish last: the
  /// newest settles the state, whatever the source. A result whose
  /// program folder or link changed while it loaded is of another
  /// directory. A listing shown from it would resolve the controller's
  /// open path against the wrong root, and a program selected from it is
  /// another controller's.
  static RequestStanding resultStanding({
    required bool latest,
    required ProgramRequestSource asked,
    required ProgramRequestSource current,
  }) {
    if (!latest) return RequestStanding.superseded;

    return asked == current
        ? RequestStanding.stands
        : RequestStanding.sourceChanged;
  }
}
