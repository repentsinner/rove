import '../entities/connection_state.dart';
import '../entities/machine_state.dart';
import '../entities/system_lifecycle.dart';

/// The system phase and transport staleness, as pure decisions
/// (§spec:derived-state, §spec:system-lifecycle,
/// §spec:status-report-watchdog).
///
/// Each function takes the facts and returns the derived value. It reads
/// no clock, holds no state, and performs no effect, so its whole input
/// space is testable as a table. The caller gathers the facts and
/// performs the effects of a change.
abstract final class SystemLifecyclePolicy {
  /// Returns the phase the system is in, given the facts.
  ///
  /// The link decides first. Only a [CncConnected] link is initializing
  /// or operational, whatever the other facts say. The switch on the
  /// sealed [connection] is exhaustive, so a new connection state is a
  /// compile error here until it is given a phase.
  ///
  /// On a connected link the phase is operational as soon as the
  /// controller has reported its state ([machineStateKnown]), because the
  /// position and mode are then live whatever else is still owed. A
  /// controller that refuses the initialization queries while it moves
  /// still reports status, so the phase does not wait for
  /// [initializationComplete]; that fact alone also suffices, for a
  /// backend that is complete before its first report.
  ///
  /// The phase stays operational for the rest of the connection: a
  /// [current] phase of operational is not sent back to initializing by
  /// a machine state that clears mid-session.
  ///
  /// A link that connects and then reports nothing becomes operational
  /// when the readiness timeout elapses ([readinessTimeoutElapsed]), so
  /// the silence is judged as a stale transport instead of an
  /// initialization that never ends.
  static SystemPhase phase({
    required CncConnectionState connection,
    required bool initializationComplete,
    required bool machineStateKnown,
    required bool readinessTimeoutElapsed,
    required SystemPhase current,
  }) {
    switch (connection) {
      case CncDisconnected():
      case CncConnectionError():
        return SystemPhase.disconnected;
      case CncTcpConnecting():
      case CncProbing():
      case CncVerifyingAccess():
        return SystemPhase.connecting;
      case CncConnected():
        final ready =
            machineStateKnown ||
            initializationComplete ||
            readinessTimeoutElapsed ||
            current == SystemPhase.operational;
        return ready ? SystemPhase.operational : SystemPhase.initializing;
    }
  }

  /// The capabilities whose safety check reads the controller's
  /// configuration: a program is validated against the work envelope
  /// before it starts, and a jog is clamped to it.
  static const Set<MachineCapability> configurationDependent = {
    MachineCapability.canRunProgram,
    MachineCapability.canJog,
  };

  /// Returns what the machine can do, given what the controller
  /// [reported], whether its configuration is owed, and whether it
  /// reports positions in inches.
  ///
  /// The controller reports a capability from its state alone. While
  /// [configurationOwed] holds, the [configurationDependent] ones are
  /// withheld, so every consumer that asks gets one answer and none acts
  /// on a check it cannot make. While [reportInches] holds, they are
  /// withheld too: every position they plan from reads as millimetres
  /// (§spec:machine-state-abstraction). The rest pass through.
  static Set<MachineCapability> capabilities({
    required Set<MachineCapability> reported,
    required bool configurationOwed,
    bool reportInches = false,
  }) => reported.difference(
    withheld(
      reported: reported,
      configurationOwed: configurationOwed,
      reportInches: reportInches,
    ),
  );

  /// Returns the capabilities the controller [reported] that
  /// [capabilities] withholds: the machine is ready for them, and only
  /// the owed configuration or the inch reports stand in the way.
  static Set<MachineCapability> withheld({
    required Set<MachineCapability> reported,
    required bool configurationOwed,
    bool reportInches = false,
  }) => configurationOwed || reportInches
      ? reported.intersection(configurationDependent)
      : const {};

  /// Returns whether status reports have stopped arriving on a link
  /// that expects them.
  ///
  /// Reports are expected only while [phase] is operational, so a closed
  /// or initializing link is never stale. [sinceLastReport] is the time
  /// since the last report, measured by the caller; staleness begins when
  /// it reaches [threshold].
  static bool isTransportStale({
    required SystemPhase phase,
    required Duration sinceLastReport,
    required Duration threshold,
  }) => phase == SystemPhase.operational && sinceLastReport >= threshold;
}
