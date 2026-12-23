import 'package:flutter_test/flutter_test.dart' show fail;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

/// A controller a journey runs against, behind one interface
/// (§spec:backend-agnostic-journeys): an [operator] who acts on it behind
/// the app's back and an [oracle] that reads its own report. The kind it
/// is registered under (`journeyTargets`) declares its capabilities.
///
/// A journey names its task and its end state in terms every backend
/// shares. The target produces the scenario its backend's own way.
abstract interface class JourneyTarget {
  /// The address the app's profile connects to.
  String get address;

  /// The local folder the app lists programs from, or null when the
  /// controller holds its own program directory.
  String? get programDirectory;

  /// Who paces a run on this backend: the app, feeding the controller line
  /// by line, or the controller, which holds the whole program
  /// (§spec:execution-pacing). A sender-paced run ends as interrupted when
  /// its link closes. A controller-paced run goes on at the controller,
  /// and the app derives it again on connect.
  ProgramPacing get pacing;

  /// Whether [shown], the activity the app shows, is this backend's way
  /// of showing the move [JourneyOperator.startMove] started.
  bool showsMove(ActivityState shown);

  /// Whether [shown], the safety state the app shows, is the condition
  /// [JourneyOperator.raiseAlarm] leaves on this backend.
  bool showsAlarm(SafetyState shown);

  /// Whether [ended], how the app ended a run, is this backend's way of
  /// ending a run [JourneyOperator.stopUnderRun] stopped.
  bool endedByStopUnderRun(ProgramExecutionState ended);

  /// Whether [frame], one the app wrote on the controller's link, is a
  /// jog: a `$J=` line on grblHAL, the bridge's jog command on LinuxCNC.
  bool isJog(String frame);

  /// Whether [task] is the task this backend raises for a run
  /// [JourneyOperator.stopUnderRun] stopped.
  bool asksAfterStopUnderRun(UserTask task);

  /// Whether a controller restart has cleared a homing that a machine
  /// keeps through one. A run that needs the machine homed would then fail
  /// on this target alone, so the app homes it again before a run starts.
  bool get homingLostToRestart;

  /// How many lines of [JourneyPrograms.square] the line the controller
  /// reports as executing may stand ahead of the line its machine is on.
  /// The app names the line the controller reports, so a run it stops may
  /// name a line this far past the one the machine rests on.
  int get reportedLineLead;

  JourneyOperator get operator;

  JourneyOracle get oracle;

  /// Opens what the operator and the oracle need, before the app is
  /// composed.
  Future<void> open();

  /// Hands over the app's [link] once the app is composed. On a controller
  /// that serves one client, the oracle reads the controller's lines on it
  /// and the operator acts on it at a point the journey names. A target
  /// with a session of its own leaves it.
  void joinAppLink(TransportService link);

  /// Leaves the controller idle for the next journey and lets go of it.
  /// The app has disconnected by now.
  Future<void> close();
}

/// The person at the controller, acting where the app does not see.
abstract interface class JourneyOperator {
  /// Brings the machine up: out of e-stop or alarm, on, homed and idle.
  Future<void> bringUp();

  /// Puts the program [content] where the app lists programs, as [name],
  /// and returns the path the listing shows it at.
  Future<String> putProgram(String name, String content);

  /// Starts a move that outlasts the journey, and returns once the
  /// controller reports it moving.
  Future<void> startMove();

  /// Starts a jog that outlasts the journey, and returns once the
  /// controller reports it jogging.
  Future<void> startJog();

  /// Starts a move and holds it, and returns once the controller reports
  /// the hold: a feed hold on grblHAL, a paused program on LinuxCNC.
  Future<void> holdMove();

  /// Puts the controller in the condition that refuses motion until the
  /// operator clears it, and returns once the controller reports it: a
  /// reset in motion on grblHAL, an emergency stop on LinuxCNC.
  Future<void> raiseAlarm();

  /// Stops the controller under the app's run, as the operator at the
  /// controller does: a reset on grblHAL, sent on the app's link because
  /// the controller serves one stream, and an emergency stop on LinuxCNC.
  /// Returns once the stop is sent on grblHAL, and once the controller
  /// reports it on LinuxCNC.
  Future<void> stopUnderRun();

  /// Moves the machine away from home and starts a homing cycle at the
  /// controller, while the app is away, and returns once the controller
  /// reports it homing. The cycle goes on after the step returns.
  Future<void> startHoming();

  /// Interrupts the homing cycle the app started, at the controller: a
  /// reset on grblHAL, sent on the app's link, and an abort on LinuxCNC.
  /// Returns once the stop is sent on grblHAL, and once the controller
  /// reports no cycle on LinuxCNC.
  Future<void> interruptHoming();

  /// Sets the controller up to hold a program at a tool change until the
  /// operator confirms the new tool, while the app is away: grblHAL's
  /// manual tool change mode, which the target puts back when it closes,
  /// and on LinuxCNC, whose configuration holds one already, an empty
  /// spindle, so the change is to a tool not loaded.
  Future<void> enableToolChangePause();

  /// Starts a tool change at the controller, while the app is away, and
  /// returns once the controller reports it holding for the new tool.
  Future<void> startToolChange();

  /// Changes the work offsets, the units and the feed override at the
  /// controller while the app is away: the first two work systems'
  /// offsets, the second made active, a G92 offset, inches, and the feed
  /// override raised one step. Returns once the controller has taken each
  /// change. The target puts them back when it closes.
  Future<void> changeWorkOffsets();

  /// Records the controller's stored work offsets while the app is away,
  /// so the target puts them back when it closes whatever a journey then
  /// stores through the app.
  Future<void> keepStoredOffsets();

  /// Records the controller's stored G30 position while the app is away,
  /// so the target puts it back when it closes whatever a journey then
  /// stores through the app. The controller stores G30 where the machine
  /// stands, so the target puts it back by moving there and storing it.
  Future<void> keepStoredG30();

  /// Moves the machine to machine X [x], with Y and Z at their home end,
  /// while the app is away, and returns once the controller reports it at
  /// rest there.
  Future<void> moveTo({required double x});
}

/// The controller's own report, read apart from the app's derived state.
abstract interface class JourneyOracle {
  /// What the controller reports, read after the call.
  Future<ControllerReport> report();

  /// Every error or alarm the controller has reported since the target
  /// opened, as it worded them.
  List<String> get errors;

  /// A mark of the stops the controller has shown it took, for
  /// [awaitStopTaken].
  int stopMark();

  /// Waits until the controller shows it took a stop sent after [mark]
  /// ([stopMark]): the restart a reset announces on grblHAL, which reports
  /// Idle through a dwell, so at rest alone is no evidence there; and an
  /// interpreter at rest on LinuxCNC, which a dwelling or running program's
  /// is not.
  Future<void> awaitStopTaken(int mark);

  /// The stored work offsets the controller reports, in millimetres, X, Y,
  /// Z, by G-code (`G54` to `G59.3`). A target whose controller reports no
  /// table, or whose oracle cannot read it, fails the step.
  Future<Map<String, List<double>>> storedOffsets();

  /// The travel the controller reports, in machine millimetres, as a
  /// minimum and a maximum for X, Y and Z, read apart from the app's
  /// configuration.
  Future<List<({double min, double max})>> travel();

  /// The names of the signals the controller lists of itself, read apart
  /// from the app, or null where the oracle cannot read them so: the
  /// names the app gives a controller's own pin list are its own there.
  Future<Set<String>?> signalNames();

  /// The stored G30 position the controller reports, in machine
  /// millimetres, X, Y, Z. A target whose oracle cannot read it fails the
  /// step.
  Future<List<double>> storedG30();
}

/// What the controller reports it is doing.
enum ControllerActivity {
  /// No program, motion or dwell in progress, and none held.
  atRest,

  /// A program or a commanded move in progress.
  moving,

  /// A homing cycle in progress.
  homing,

  /// A tool change holding the program until the operator confirms the
  /// new tool.
  toolChange,

  /// A jog in progress.
  jogging,

  /// Motion held, to resume or to end at the operator's word.
  held,
}

/// One reading of the controller.
class ControllerReport {
  const ControllerReport({
    required this.activity,
    required this.safe,
    required this.machinePosition,
    this.workOffset,
    this.workSystem,
    this.feedOverride,
    this.homed,
    this.units,
  });

  /// What the controller is doing.
  final ControllerActivity activity;

  /// Whether the controller accepts motion: no alarm and no emergency
  /// stop stands.
  final bool safe;

  /// Whether the controller is at rest.
  bool get idle => activity == ControllerActivity.atRest;

  /// The machine position in millimetres: X, Y, Z.
  final List<double> machinePosition;

  /// The offset from the machine position to the work position in
  /// millimetres, X, Y, Z: the active work system's, the G92 offset and the
  /// tool length offset together. Null until the controller reports it.
  final List<double>? workOffset;

  /// The active work system by its G-code, `G54` to `G59`, or null until
  /// the controller reports it.
  final String? workSystem;

  /// The feed override in percent, or null until the controller reports
  /// it.
  final int? feedOverride;

  /// Whether every axis the homing cycle homes is homed, or null until the
  /// controller reports it.
  final bool? homed;

  /// The program's units, `G20` or `G21`, or null when the oracle cannot
  /// read them.
  final String? units;

  @override
  String toString() =>
      'ControllerReport(activity: ${activity.name}, safe: $safe, '
      'machinePosition: $machinePosition, workOffset: $workOffset, '
      'workSystem: $workSystem, feedOverride: $feedOverride, '
      'homed: $homed, units: $units)';
}

/// Runs every one of [steps] in order, each whatever the ones before it
/// threw, and then throws the first failure. A target closes this way,
/// because a restore skipped for an earlier failure leaves the next journey
/// a changed controller.
Future<void> runEach(List<Future<void> Function()> steps) async {
  (Object, StackTrace)? first;
  for (final step in steps) {
    try {
      await step();
    } on Object catch (error, trace) {
      first ??= (error, trace);
    }
  }
  if (first case (final error, final trace)) {
    Error.throwWithStackTrace(error, trace);
  }
}

/// How long the controller has to store a value the app sent it, and how
/// often the oracle reads it meanwhile. The pause lets the app's own I/O
/// run between reads that an oracle answers from what it already holds.
const Duration _storeTimeout = Duration(seconds: 10);
const Duration _readInterval = Duration(milliseconds: 20);

/// Reads the controller with [read] until [stored] accepts the reading,
/// and returns it. Fails, naming [what], with the last reading.
Future<T> awaitStored<T>(
  Future<T> Function() read,
  bool Function(T reading) stored,
  String what,
) async {
  final deadline = DateTime.now().add(_storeTimeout);
  while (true) {
    final reading = await read();
    if (stored(reading)) return reading;
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for $what. The controller reports $reading');
    }
    await Future<void>.delayed(_readInterval);
  }
}
