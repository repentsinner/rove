@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, Distance;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';

/// Home is the positive end of X travel, so a jog in +X from there is past
/// the limit.
final _pastTheLimit = JoggingDiscreteRequested(
  axis: Axis.x,
  distance: Distance.mm(1),
);

/// How many times the operator jogs past the limit.
const int _repeats = 3;

/// Where the step journey starts, in machine millimetres on X, and the two
/// steps it asks for: one that would pass the limit, and one that fits.
const double _stepStartX = -10;
const double _stepPastTheLimitMm = 50;
const double _stepThatFitsMm = 5;

/// How close, in millimetres, the controller reads a position it rests
/// at.
const double _atPosition = 0.01;

/// How many of the controller's reports, after a refusal, show the machine
/// where it was. Several, so a jog the app sent after all would have
/// reached the controller and shown as motion.
const int _reportsAtRest = 10;

const Duration _moveTimeout = Duration(seconds: 30);

/// The refusals of a jog at the limit the journal holds, for History.
List<OperatorEvent> _refusals(JourneyApp app) => [
  for (final entry in app.getIt<EventJournal>().state.entries)
    if (entry.event.source == UserTaskSource.jogging &&
        entry.event.deliver &&
        entry.event.severity == UserTaskType.warning)
      entry.event,
];

/// Connects once the machine rests at machine X [x], and waits until the
/// app shows it there.
Future<JourneyApp> _connectAt(JourneyTarget target, double x) async {
  final app = await JourneyApp.start(target);
  await target.operator.moveTo(x: x);
  await app.connect();
  await app.waitFor((app) {
    final at = app.getIt<DROViewCubit>().state.machinePosition;
    return at != null && (at.x - x).abs() < _atPosition;
  }, 'the app to show the machine at X $x');
  return app;
}

/// Reads the controller [_reportsAtRest] times, and fails unless each
/// reading shows the machine at rest at machine X [x].
Future<void> _expectRestingAt(JourneyTarget target, double x) async {
  for (var read = 0; read < _reportsAtRest; read++) {
    final report = await target.oracle.report();
    expect(report.idle, isTrue, reason: '$report');
    expect(
      report.machinePosition.first,
      closeTo(x, _atPosition),
      reason: 'the machine moved: $report',
    );
  }
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:event-journal — a jog the app refuses at the limit says
/// why in a toast and in History. It asks nothing more of the operator, so
/// it raises no task.
/// @spec §spec:jogging — a step jog runs its whole distance or not at
/// all.
void main() {
  journey('each jog past the limit says why, raises no task, and moves '
      'nothing', (target) async {
    // Operator task: with the machine at home, jog X past the limit, three
    // times.
    // End state: each jog's refusal reached History, no task asks for
    // attention, no jog went out on the link, and the controller rests at
    // home.
    final app = await _connectAt(target, 0);

    for (var i = 0; i < _repeats; i++) {
      final wireMark = app.written.length;
      app.getIt<JoggingBloc>().add(_pastTheLimit);
      await app.waitFor(
        (app) => _refusals(app).length == i + 1,
        'refusal ${i + 1} in History',
      );
      await _expectRestingAt(target, 0);
      expect(app.jogsAfter(wireMark), isEmpty, reason: 'refusal ${i + 1}');
    }

    expect(
      app.shownTasks.where((task) => task.source == UserTaskSource.jogging),
      isEmpty,
    );
  }, needs: {JourneyCapability.workEnvelope});

  journey('a step the envelope cannot hold whole is refused, one that fits '
      'runs whole', (target) async {
    // Operator task: from X -10, jog X 50 mm toward the limit, then 5 mm.
    // End state: the 50 mm step would pass the limit, so it was refused,
    // said why, sent no jog, and the controller kept the machine at X -10.
    // The 5 mm step fits, so it went out as one jog and the controller ran
    // it whole to X -5, with no second refusal.
    final app = await _connectAt(target, _stepStartX);

    final refusedMark = app.written.length;
    app.getIt<JoggingBloc>().add(
      JoggingDiscreteRequested(
        axis: Axis.x,
        distance: Distance.mm(_stepPastTheLimitMm),
      ),
    );
    await app.waitFor(
      (app) => _refusals(app).isNotEmpty,
      'the refusal in History',
    );
    expect(
      _refusals(app).single.summary,
      startsWith('X+ jog of 50 mm not sent: it would end at X '),
    );
    await _expectRestingAt(target, _stepStartX);
    expect(app.jogsAfter(refusedMark), isEmpty, reason: 'the refused step');

    final fitsMark = app.written.length;
    app.getIt<JoggingBloc>().add(
      JoggingDiscreteRequested(
        axis: Axis.x,
        distance: Distance.mm(_stepThatFitsMm),
      ),
    );
    const end = _stepStartX + _stepThatFitsMm;
    final deadline = DateTime.now().add(_moveTimeout);
    var report = await target.oracle.report();
    while (!(report.idle &&
        (report.machinePosition.first - end).abs() < _atPosition)) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller did not run the step to X $end: $report');
      }
      report = await target.oracle.report();
    }
    expect(_refusals(app), hasLength(1));
    // The step that fits went out as one jog, so the wire check above
    // reads the frames a jog is sent in.
    expect(app.jogsAfter(fitsMark), hasLength(1));
  }, needs: {JourneyCapability.workEnvelope});
}
