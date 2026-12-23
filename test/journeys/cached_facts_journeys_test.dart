@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';

/// The fixture table's slots, by the app's 0-based system number, and the
/// stored offsets' G-codes: G59, and G59.1, the slot the operator sets,
/// with its `G10 L2` number.
const int _g59Slot = 5;
const int _g591Slot = 6;
const String _g591 = 'G59.1';
const int _g591PNumber = 7;

/// How far, in millimetres, the operator moves the slot's offset on each
/// axis.
const double _offsetStep = 1;

/// How long the app has to read a changed offset back: the refresh waits
/// for the controller at rest, and its answer for a status cycle.
const Duration _readBackTimeout = Duration(seconds: 10);

/// How close, in millimetres, two readings of one offset are: the
/// controller's three reported decimals.
const double _offsetTolerance = 0.0015;

/// The fixture table the app shows.
FixtureTableState _table(JourneyApp app) =>
    app.getIt<FixtureTableCubit>().state;

/// A line the operator types at the app's console.
Future<void> _console(JourneyApp app, String line) => app
    .getIt<CommunicationRepository>()
    .sendCommand(SystemCommand(line), origin: MessageOrigin.operator);

String _g10(Point offset) =>
    'G21 G10 L2 P$_g591PNumber X${offset.x} Y${offset.y} Z${offset.z}';

/// The move that takes the machine off where it rests before the operator
/// stores G30 there, in millimetres and at a feed in millimetres a minute:
/// negative, because home is the positive end of travel.
const String _moveAway = 'G21 G91 G1 X-5 Y-5 Z-1 F120';

/// How long the move away takes, with room to spare.
const Duration _moveTimeout = Duration(seconds: 30);

/// Whether [stored], as the controller reported it, is [offset].
bool _same(List<double>? stored, Point offset) =>
    stored != null &&
    [offset.x, offset.y, offset.z].indexed.every(
      (axis) => (stored[axis.$1] - axis.$2).abs() <= _offsetTolerance,
    );

/// Whether [stored], as the controller reported it, and [at] name one
/// position.
bool _samePosition(List<double> stored, List<double> at) =>
    stored.length == at.length &&
    stored.indexed.every(
      (axis) => (axis.$2 - at[axis.$1]).abs() <= _offsetTolerance,
    );

/// [p] as X, Y, Z, or null.
List<double>? _xyz(Point? p) => p == null ? null : [p.x, p.y, p.z];

/// The machine position the app shows, X, Y, Z, or null while it shows
/// none.
List<double>? _shownPosition(JourneyApp app) =>
    _xyz(app.getIt<MachineCoordinatesCubit>().state.machinePosition);

/// @spec §spec:backend-agnostic-journeys — one journey, every target with
/// an offset table the app reads, or a stored G30 it reads.
/// @spec §spec:derived-state — a cached controller fact is refreshed
/// whenever anything could have changed it.
void main() {
  journey('a work offset set at the console is read back into its own slot, '
      'and G59 keeps its value', (target) async {
    // Operator task: at the app's console, set G59.1's stored offset,
    // then set it back.
    // End state: each time, the app's G59.1 slot reads what the
    // controller stores, and its G59 slot keeps its value.
    final app = await JourneyApp.start(target);
    // The target puts the stored offsets back when it closes, on a link of
    // its own, whether or not the app's link is still open by then.
    await target.operator.keepStoredOffsets();
    await app.connect();
    await app.waitFor(
      (app) =>
          !app.lifecycle.state.initializationOwed &&
          _table(app).slots.containsKey(_g591Slot),
      'the configuration and the offset table to load',
    );
    expect(
      await app.lifecycle.factRefresh.refreshOffsets(),
      isTrue,
      reason: 'the offsets answer arrives at rest',
    );
    final g59 = _table(app).slots[_g59Slot]!.offset;
    final original = _table(app).slots[_g591Slot]!.offset;
    final moved = Point.xyz(
      original.x - _offsetStep,
      original.y - _offsetStep,
      original.z - _offsetStep,
    );

    for (final offset in [moved, original]) {
      await _console(app, _g10(offset));
      await awaitStored(
        target.oracle.storedOffsets,
        (stored) => _same(stored[_g591], offset),
        'the controller to store $offset in G59.1',
      );
      await app.waitFor(
        (app) => _table(app).slots[_g591Slot]?.offset == offset,
        'the G59.1 slot to read back $offset, as the controller stores it',
        timeout: _readBackTimeout,
      );
      expect(_table(app).slots[_g59Slot]?.offset, g59);
    }
  }, needs: {JourneyCapability.offsetTable});

  journey('a G30 stored at the console is read back, and a route to it ends '
      'where the controller holds it', (target) async {
    // Operator task: at the app's console, move the machine away from
    // where it rests and store G30 there, then ask for a route to the
    // tool-change destination the app offered before.
    // End state: the app reads back the G30 the controller stores, where
    // the controller rests, and the route ends there, not at the G30 the
    // app held before.
    final app = await JourneyApp.start(target);
    // The target puts the stored G30 back when it closes, on a link of its
    // own, by moving there and storing it.
    await target.operator.keepStoredG30();
    await app.connect();
    await app.waitFor(
      (app) =>
          !app.lifecycle.state.initializationOwed &&
          _table(
            app,
          ).homePositions.containsKey(MachineDestinationKind.toolChange),
      'the configuration and the stored G30 to load',
    );
    expect(
      await app.lifecycle.factRefresh.refreshOffsets(),
      isTrue,
      reason: 'the offsets answer arrives at rest',
    );
    final original = _table(
      app,
    ).homePositions[MachineDestinationKind.toolChange]!;
    final held = _xyz(original.coordinates)!;

    await _console(app, _moveAway);
    await _console(app, 'G90');
    await app.waitFor(
      (app) =>
          app.lifecycle.state.lifecycle.activityState is ActivityIdle &&
          !_samePosition(held, _shownPosition(app)!),
      'the move away from the stored G30',
      timeout: _moveTimeout,
    );
    final rest = await target.oracle.report();
    expect(rest.idle, isTrue, reason: '$rest');
    await _console(app, 'G30.1');

    final stored = await awaitStored(
      target.oracle.storedG30,
      (stored) => _samePosition(stored, rest.machinePosition),
      'the controller to store G30 where it rests',
    );
    await app.waitFor(
      (app) => _samePosition(
        _xyz(
              _table(
                app,
              ).homePositions[MachineDestinationKind.toolChange]?.coordinates,
            ) ??
            const [],
        stored,
      ),
      'the app to read back the G30 the controller stores where it rests',
      timeout: _readBackTimeout,
    );

    final route = await app.getIt<RouteManagementCubit>().freshRouteTo(
      original,
    );
    expect(
      _samePosition(_xyz(route?.end) ?? const [], stored),
      isTrue,
      reason:
          'the route ends at ${route?.end}, the controller stores G30 at '
          '$stored, and the app held $held',
    );
  }, needs: {JourneyCapability.storedG30});
}
