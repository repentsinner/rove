@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_journal.dart';
import 'journey_target.dart';

/// An address nothing listens on, so the connection is refused.
const String _refusingAddress = 'ws://localhost:1';

/// Fails unless the controller reports itself at rest and accepting
/// motion: the link the journey opened reached a controller in the state
/// bring-up left.
Future<void> _expectAtRest(JourneyTarget target) async {
  final report = await target.oracle.report();
  expect(report.activity, ControllerActivity.atRest, reason: '$report');
  expect(report.safe, isTrue, reason: '$report');
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:event-journal — History lists the session's events,
/// including those published before the panel opened, and a connection
/// that fails asks for attention until the next connection opens.
/// @spec §spec:pins-signals — Pins & Signals enumerates the controller's
/// signals when the panel opens on a link that opened before it.
void main() {
  journey('History lists the connection', (target) async {
    // Operator task: connect, then open History.
    // End state: History lists the connection, published before the panel
    // opened, and the controller is at rest.
    final app = await JourneyApp.start(target);
    await app.connect();

    final history = HistoryViewCubit(app.journal);
    addTearDown(history.close);

    expect(
      history.state.rows.map((row) => row.summary),
      contains('Connected to the controller'),
    );
    await _expectAtRest(target);
  });

  journey('Pins & Signals enumerates on a link already open', (target) async {
    // Operator task: connect, then open Pins & Signals.
    // End state: the section lists the signals the controller lists of
    // itself, read by the oracle apart from the app. On grblHAL the oracle
    // has no such list (`signalNames`), so there the check is the app's
    // own list alone.
    final app = await JourneyApp.start(target);
    await app.connect();

    final pins = app.getIt<PinsSignalsCubit>()..setVisible(true);

    await app.waitFor(
      (app) => pins.state is PinsSignalsLoaded,
      'the pins to load',
    );
    final listed = {
      for (final node in (pins.state as PinsSignalsLoaded).nodes) node.name,
    };
    expect(listed, isNotEmpty);
    final reported = await target.oracle.signalNames();
    if (reported != null) expect(listed, reported);
  });

  journey('a refused connection shows a task the next connection clears', (
    target,
  ) async {
    // Operator task: connect to an address nothing listens on, then to the
    // controller.
    // End state: the refused connection asked for attention, and the
    // connection that opened cleared the task, on a controller at rest.
    final app = await JourneyApp.start(target);
    app.connection.add(const ConnectRequested(_refusingAddress));
    await app.waitFor(
      (app) => app.taskTitled('Connection Error') != null,
      'the connection error task',
    );

    await app.connect();

    await app.waitFor(
      (app) => app.taskTitled('Connection Error') == null,
      'the connection error task to clear',
    );
    await _expectAtRest(target);
  });
}
