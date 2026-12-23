@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, Distance, Point;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';

// Home is the positive end of travel. Every jog target and every point the
// square reaches stays at least [_margin] inside the envelope the
// controller reports, except the square's reach past the X max edge from
// [_nearEdgeInset] inside it, which no run makes.

/// The least distance between any target and the envelope's edge.
const double _margin = 2.0;

/// How far the square reaches toward +X from where it starts.
const double _reach = 5.0;

/// The X start inside the max edge from which the square leaves the travel
/// by [_reach] minus this distance.
const double _nearEdgeInset = _margin;

/// The X start inside the max edge from which the square fits.
const double _clearInset = 20.0;

/// The Y and Z starts inside their max edges. Y leaves room for the
/// square's -Y side.
const double _yInset = 20.0;
const double _zInset = 5.0;

/// The square in relative moves from wherever the tool starts. Its first
/// two moves are past the max edge from a start [_nearEdgeInset] inside
/// it. LinuxCNC ends a file with no program end on an error.
const String _squareName = 'journey_envelope_square.nc';
const String _square =
    'G21 G91\nG1 X$_reach F200\nG1 Y-$_reach\nG1 X-$_reach\nG1 Y$_reach\n'
    'G90\nM2\n';

/// The 0-based file lines of the square's moves that leave the travel from
/// a start [_nearEdgeInset] inside the X max edge.
const List<int> _squarePastEdge = [1, 2];

/// A program in absolute words. The journey loads it and never runs it.
const String _absoluteName = 'journey_envelope_absolute.nc';
const String _absolute = 'G21 G90\nG1 X-10 Y-10 Z-5 F200\nG1 X-20\nM2\n';

/// The job envelope label's overage digits, as the scene prints them.
const int _overageDecimals = 1;

/// How close, in millimetres, two readings of one position are: the
/// controller's three reported decimals.
const double _positionTolerance = 0.0015;

/// How many of the controller's reports, after a refused start, show the
/// machine where it rests. Several, so a start the app let through would
/// have reached the controller and shown as motion.
const int _reportsAtRest = 10;

const Duration _jogTimeout = Duration(seconds: 60);
const Duration _runTimeout = Duration(seconds: 60);

/// The travel the controller reports, read by the oracle apart from the
/// app's configuration, so an app that misplaces its envelope does not
/// move the journey's expectations with it.
typedef _Travel = List<({double min, double max})>;

/// The point [x], [y] and [z] inside the max edges of [travel].
Point _inset(_Travel travel, double x, double y, double z) =>
    Point.xyz(travel[0].max - x, travel[1].max - y, travel[2].max - z);

PreRunValidationGate _gate(JourneyApp app) => app.getIt<PreRunValidationGate>();
PreRunValidationCubit _validation(JourneyApp app) =>
    app.getIt<PreRunValidationCubit>();

/// The machine position the app shows.
Point _shownPosition(JourneyApp app) =>
    app.getIt<MachineCoordinatesCubit>().state.machinePosition!;

/// Whether the app shows the machine at rest for a start: the controller
/// at rest, and no jog of the app's in motion.
bool _atRest(JourneyApp app) =>
    app.lifecycle.state.lifecycle.isAtRest && !app.getIt<JogActivity>().active;

/// The 0-based file lines of the envelope findings the app holds.
List<int> _envelopeLines(JourneyApp app) => switch (_validation(app).state) {
  PreRunValidationCompleted(:final report) => [
    for (final error in report.errors)
      if (error.stage == ValidationStage.envelope) error.lineIndex,
  ],
  _ => const [],
};

/// The text of the job envelope's label in the scene, as the app's own
/// label resolver set it.
String? _jobEnvelopeLabel(JourneyApp app) {
  for (final element
      in app.scene.sceneDescription.jobEnvelopeCategory?.elements ??
          const <SceneElement>[]) {
    if (element case PrimitiveElement(
      id: 'job_envelope_label',
      primitive: BillboardPrimitive(:final content),
    )) {
      return switch (content.value) {
        LabelText(:final text) => text,
        _ => null,
      };
    }
  }
  return null;
}

/// Starts a step jog of [axis] through the app to the machine coordinate
/// [target], from where the app shows the machine.
void _startJog(JourneyApp app, Axis axis, double target) {
  final at = _shownPosition(app);
  final now = switch (axis) {
    Axis.x => at.x,
    Axis.y => at.y,
    _ => at.z,
  };
  final distance = target - now;
  if (distance.abs() < _positionTolerance) return;
  app.getIt<JoggingBloc>().add(
    JoggingDiscreteRequested(axis: axis, distance: Distance.mm(distance)),
  );
}

/// Waits until the app shows the machine at rest at [axis] [target].
Future<void> _awaitRestAt(JourneyApp app, Axis axis, double target) =>
    app.waitFor(
      (app) {
        final at = _shownPosition(app);
        final value = switch (axis) {
          Axis.x => at.x,
          Axis.y => at.y,
          _ => at.z,
        };
        return _atRest(app) && (value - target).abs() < _positionTolerance;
      },
      'the machine to rest at $axis $target',
      timeout: _jogTimeout,
    );

/// Jogs one axis at a time to [target] through the app, Z first, and
/// waits for rest after each.
Future<void> _jogTo(JourneyApp app, Point target) async {
  for (final (axis, value) in [
    (Axis.z, target.z),
    (Axis.y, target.y),
    (Axis.x, target.x),
  ]) {
    _startJog(app, axis, value);
    await _awaitRestAt(app, axis, value);
  }
}

/// Waits until a verdict computed at rest stands: the gate names the
/// program, and the validation has settled on its result.
Future<void> _awaitVerdict(JourneyApp app) => app.waitFor(
  (app) =>
      _atRest(app) &&
      _gate(app).validatedProgram != null &&
      _validation(app).state is PreRunValidationCompleted,
  'a verdict from the machine position',
);

/// Reads the controller until it reports itself at rest.
Future<ControllerReport> _controllerAtRest(JourneyTarget target) async {
  final deadline = DateTime.now().add(_jogTimeout);
  while (true) {
    final report = await target.oracle.report();
    if (report.idle) return report;
    if (DateTime.now().isAfter(deadline)) {
      fail('The controller did not come to rest. It reports $report');
    }
  }
}

/// Reads the controller until it reports the jog the app sent.
Future<void> _awaitJogging(JourneyTarget target) async {
  final deadline = DateTime.now().add(_jogTimeout);
  var report = await target.oracle.report();
  while (report.activity != ControllerActivity.jogging) {
    if (DateTime.now().isAfter(deadline)) {
      fail('The controller reported no jog. It reports $report');
    }
    report = await target.oracle.report();
  }
}

/// Whether [p], in machine millimetres, lies inside [travel].
bool _inside(_Travel travel, List<double> p) => [
  for (final (axis, at) in p.indexed)
    at >= travel[axis].min - _positionTolerance &&
        at <= travel[axis].max + _positionTolerance,
].every((inside) => inside);

/// @spec §spec:backend-agnostic-journeys — one journey, every target with
/// a work envelope.
/// @spec §spec:work-envelope-protection — a start is refused unless the
/// machine is at rest where the verdict was computed, and an incremental
/// program is checked from there (§spec:pre-run-validation).
void main() {
  journey('a G91 square is checked from where the machine rests, and '
      'started only from there', (target) async {
    // Operator task: load a square in relative moves, jog to just inside
    // the X max edge and start it, jog clear and start it again.
    // End state: from the edge the square's first two moves leave the
    // travel by the overage the controller's rest position gives, the
    // start is refused and the controller does not move. From clear the
    // square fits, runs to its end inside the travel the controller
    // reports with the verdict and the finding held, and ends where it
    // began.
    final app = await JourneyApp.start(
      target,
      programs: {_squareName: _square},
    );
    await app.connect();
    final travel = await target.oracle.travel();
    await app.selectProgram(_squareName);

    await _jogTo(app, _inset(travel, _nearEdgeInset, _yInset, _zInset));
    await _awaitVerdict(app);

    final atEdge = await _controllerAtRest(target);
    final overage = atEdge.machinePosition.first + _reach - travel[0].max;
    expect(_envelopeLines(app), _squarePastEdge, reason: 'from the edge');
    expect(
      app.shownTasks.map((task) => task.id),
      contains(UserTaskIds.validationEnvelopeViolation),
    );
    expect(_gate(app).state.startBlocked, isTrue);
    expect(
      _jobEnvelopeLabel(app),
      contains('X ${overage.toStringAsFixed(_overageDecimals)} mm out'),
      reason: 'the controller rests at $atEdge',
    );

    expect(app.execution.startRefusal, StartRefusal.validationBlocked);
    final wireMark = app.written.length;
    final refused = <ProgramExecutionState>[];
    final sub = app.execution.stream.listen(refused.add);
    app.execution.add(const ProgramExecutionStartRequested());
    for (var read = 0; read < _reportsAtRest; read++) {
      final report = await target.oracle.report();
      expect(report.idle, isTrue, reason: 'the start is refused: $report');
      expect(
        report.machinePosition.first,
        closeTo(atEdge.machinePosition.first, _positionTolerance),
        reason: 'the start is refused: $report',
      );
    }
    await sub.cancel();
    expect(
      refused,
      isNot(
        contains(
          anyOf(
            isA<ProgramExecutionStarting>(),
            isA<ProgramExecutionRunning>(),
          ),
        ),
      ),
      reason: 'the start is refused',
    );
    expect(
      app.programLinesAfter(wireMark, _square),
      isEmpty,
      reason: 'a line of the refused run went out',
    );

    // Jogged clear, the square fits.
    final clear = _inset(travel, _clearInset, _yInset, _zInset);
    _startJog(app, Axis.x, clear.x);
    await _awaitRestAt(app, Axis.x, clear.x);
    await _awaitVerdict(app);
    expect(_envelopeLines(app), isEmpty, reason: 'the square fits');
    expect(_gate(app).state.startBlocked, isFalse);
    expect(_jobEnvelopeLabel(app), isNot(contains('mm out')));
    final start = await _controllerAtRest(target);

    // The verdict and the scene's finding hold while the machine moves,
    // and the controller keeps the machine inside its travel.
    final errorMark = target.oracle.errors.length;
    await app.awaitStartOffered();
    await app.startProgram();
    // A start settles the validation on its envelope verdict, which then
    // holds through the run.
    final verdict = _validation(app).state;
    final label = _jobEnvelopeLabel(app);
    expect(verdict, isA<PreRunValidationCompleted>());
    expect(_envelopeLines(app), isEmpty, reason: 'the square fits');
    final deadline = DateTime.now().add(_runTimeout);
    while (app.runEnd is! ProgramExecutionCompleted) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The run did not complete. It ended as ${app.runEnd}');
      }
      expect(app.runEnd, isNull, reason: 'the run ended as ${app.runEnd}');
      expect(_validation(app).state, verdict, reason: 'the verdict holds');
      expect(_gate(app).validatedProgram, isNotNull);
      expect(_jobEnvelopeLabel(app), label, reason: 'the finding holds');
      final report = await target.oracle.report();
      expect(
        _inside(travel, report.machinePosition),
        isTrue,
        reason: '$report',
      );
    }
    expect(target.oracle.errors.skip(errorMark), isEmpty);
    final end = await _controllerAtRest(target);
    expect(
      end.machinePosition.first,
      closeTo(start.machinePosition.first, _positionTolerance),
      reason: 'the square ends where it began: start $start, end $end',
    );
  }, needs: {JourneyCapability.workEnvelope});

  journey('no verdict stands while a jog moves the machine under a G91 '
      'square', (target) async {
    // Operator task: load a square in relative moves, jog clear, then jog
    // toward the X max edge.
    // End state: while the controller reports the jog, the gate names no
    // program, so no start is checked from a position the machine is
    // leaving. At rest by the edge, the verdict from there refuses the
    // square.
    final app = await JourneyApp.start(
      target,
      programs: {_squareName: _square},
    );
    await app.connect();
    final travel = await target.oracle.travel();
    await app.selectProgram(_squareName);
    await _jogTo(app, _inset(travel, _clearInset, _yInset, _zInset));
    await _awaitVerdict(app);
    expect(_envelopeLines(app), isEmpty, reason: 'the square fits');

    final edgeX = _inset(travel, _nearEdgeInset, _yInset, _zInset).x;
    _startJog(app, Axis.x, edgeX);
    await _awaitJogging(target);
    expect(_gate(app).validatedProgram, isNull, reason: 'while jogging');
    expect(app.execution.startRefusal, isNotNull, reason: 'while jogging');

    await _awaitRestAt(app, Axis.x, edgeX);
    await _awaitVerdict(app);
    expect(_envelopeLines(app), _squarePastEdge, reason: 'from the edge');
  }, needs: {JourneyCapability.workEnvelope, JourneyCapability.jogActivity});

  journey('an all-absolute program is not checked again on a jog', (
    target,
  ) async {
    // Operator task: load a program in absolute words, jog clear, then jog
    // toward the X max edge.
    // End state: the verdict computed at rest stands through the jog and
    // after it, and no envelope check runs again: the program does not
    // depend on where the machine stands.
    final app = await JourneyApp.start(
      target,
      programs: {_absoluteName: _absolute},
    );
    await app.connect();
    final travel = await target.oracle.travel();
    await app.selectProgram(_absoluteName);
    await _jogTo(app, _inset(travel, _clearInset, _yInset, _zInset));
    await _awaitVerdict(app);
    final verdict = _validation(app).state;
    // Each envelope check runs as the envelope stage, so a check again
    // shows as that stage.
    final checks = <PreRunValidationRunning>[];
    final sub = _validation(app).stream.listen((state) {
      if (state case PreRunValidationRunning(
        activeStage: ValidationStage.envelope,
      )) {
        checks.add(state);
      }
    });
    addTearDown(sub.cancel);

    final edgeX = _inset(travel, _nearEdgeInset, _yInset, _zInset).x;
    _startJog(app, Axis.x, edgeX);
    await _awaitJogging(target);
    expect(_gate(app).validatedProgram, isNotNull, reason: 'while jogging');
    await _awaitRestAt(app, Axis.x, edgeX);
    final rest = await _controllerAtRest(target);

    expect(
      rest.machinePosition.first,
      closeTo(edgeX, _positionTolerance),
      reason: 'the controller ran the jog: $rest',
    );
    expect(checks, isEmpty, reason: 'the envelope was checked again');
    // The controller's own check of the program may run again at rest, and
    // settles on the verdict the envelope gave.
    await app.waitFor(
      (app) => _validation(app).state is PreRunValidationCompleted,
      'the validation to settle',
    );
    expect(_validation(app).state, verdict);
    expect(_gate(app).validatedProgram, isNotNull);
  }, needs: {JourneyCapability.workEnvelope});
}
