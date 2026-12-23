/// LinuxCNC native enum values, transcribed from the NML headers
/// (`src/emc/nml_intf/emc.hh`, `src/emc/nml_intf/nml_oi.hh`).
///
/// The wire protocol carries these as raw integers (the bridge
/// transcribes, it does not translate); these types name them without
/// changing vocabulary.
library;

/// `EMC_TASK_STATE`.
enum LinuxCncTaskState {
  estop(1),
  estopReset(2),
  off(3),
  on(4);

  const LinuxCncTaskState(this.value);

  /// Raw NML value.
  final int value;

  /// Returns the matching state, or null for an unknown value.
  static LinuxCncTaskState? fromValue(int value) => _byValue[value];

  static final Map<int, LinuxCncTaskState> _byValue = {
    for (final state in values) state.value: state,
  };
}

/// `EMC_TASK_MODE`.
enum LinuxCncTaskMode {
  manual(1),
  auto(2),
  mdi(3);

  const LinuxCncTaskMode(this.value);

  /// Raw NML value.
  final int value;

  /// Returns the matching mode, or null for an unknown value.
  static LinuxCncTaskMode? fromValue(int value) => _byValue[value];

  static final Map<int, LinuxCncTaskMode> _byValue = {
    for (final mode in values) mode.value: mode,
  };
}

/// `EMC_TASK_INTERP`.
enum LinuxCncInterpState {
  idle(1),
  reading(2),
  paused(3),
  waiting(4);

  const LinuxCncInterpState(this.value);

  /// Raw NML value.
  final int value;

  /// Returns the matching state, or null for an unknown value.
  static LinuxCncInterpState? fromValue(int value) => _byValue[value];

  static final Map<int, LinuxCncInterpState> _byValue = {
    for (final state in values) state.value: state,
  };
}

/// `EMC_TASK_EXEC` (`stat.exec_state`).
///
/// Why the task executor is blocked while the interpreter runs. Values
/// transcribed verbatim from `emc.hh` (note: 6 is skipped in the source).
enum LinuxCncExecState {
  error(1),
  done(2),
  waitingForMotion(3),
  waitingForMotionQueue(4),
  waitingForIo(5),
  waitingForMotionAndIo(7),
  waitingForDelay(8),
  waitingForSystemCmd(9),
  waitingForSpindleOriented(10);

  const LinuxCncExecState(this.value);

  /// Raw NML value.
  final int value;

  /// Returns the matching state, or null for an unknown value.
  static LinuxCncExecState? fromValue(int value) => _byValue[value];

  static final Map<int, LinuxCncExecState> _byValue = {
    for (final state in values) state.value: state,
  };
}

/// Error/operator message kinds drained from the error channel
/// (`nml_oi.hh`).
abstract final class LinuxCncErrorKind {
  static const int nmlError = 1;
  static const int nmlText = 2;
  static const int nmlDisplay = 3;
  static const int operatorError = 11;
  static const int operatorText = 12;
  static const int operatorDisplay = 13;

  /// Whether [kind] is an error (as opposed to informational text).
  static bool isError(int kind) => kind == nmlError || kind == operatorError;
}
