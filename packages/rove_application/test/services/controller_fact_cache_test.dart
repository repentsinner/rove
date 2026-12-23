import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockDistributor extends Mock implements MessageDistributor {}

class _MockLifecycle extends Mock implements SystemLifecycleCubit {}

class _MockCommunication extends Mock implements CommunicationRepository {}

final _codes = ActiveCodes(gCodes: ['G90', 'G21', 'T2']);
final _offset = Point.xyz(5.0, 0.0, 0.0);

final _idle = SystemLifecycleState(SystemLifecycle.operational());
final _owed = SystemLifecycleState(
  SystemLifecycle.operational(),
  initializationOwed: true,
);
final _running = SystemLifecycleState(
  SystemLifecycle.operational(
    activityState: const ActivityExecuting(context: ExecutionContext.program),
  ),
);
final _jogging = SystemLifecycleState(
  SystemLifecycle.operational(activityState: const ActivityJogging()),
);
final _disconnected = SystemLifecycleState(SystemLifecycle.disconnected());

/// The controller facts the controller reports only as events have one
/// owner, and one rule for when each is discarded (§spec:derived-state).
void main() {
  setUpAll(() {
    registerFallbackValue(const FixtureOffsetsRequestCommand());
    registerFallbackValue(MessageOrigin.refresh);
  });

  late _MockDistributor distributor;
  late _MockLifecycle lifecycle;
  late StreamController<SystemLifecycleState> lifecycleStates;
  late StreamController<CodesUpdate> codes;
  late StreamController<FixtureOffsetUpdate> fixtureOffsets;
  late StreamController<TloOffsetUpdate> toolLengthOffsets;
  late StreamController<FactsStaleUpdate> staleFacts;
  late StreamController<FirmwareWelcomeUpdate> welcomes;
  late StreamController<MachineUnitsUpdate> units;
  late FakeConnectionStateProvider link;
  late ControllerFactCache cache;
  late SystemLifecycleState current;

  setUp(() {
    distributor = _MockDistributor();
    lifecycle = _MockLifecycle();
    lifecycleStates = StreamController.broadcast(sync: true);
    codes = StreamController.broadcast(sync: true);
    fixtureOffsets = StreamController.broadcast(sync: true);
    toolLengthOffsets = StreamController.broadcast(sync: true);
    staleFacts = StreamController.broadcast(sync: true);
    welcomes = StreamController.broadcast(sync: true);
    current = _idle;
    when(() => lifecycle.state).thenAnswer((_) => current);
    when(() => lifecycle.stream).thenAnswer((_) => lifecycleStates.stream);
    when(() => distributor.codesUpdates).thenAnswer((_) => codes.stream);
    when(() => distributor.toolUpdates).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.fixtureOffsetUpdates,
    ).thenAnswer((_) => fixtureOffsets.stream);
    when(
      () => distributor.tloOffsetUpdates,
    ).thenAnswer((_) => toolLengthOffsets.stream);
    units = StreamController.broadcast(sync: true);
    when(() => distributor.machineUnitsUpdates).thenAnswer((_) => units.stream);
    when(
      () => distributor.factsStaleUpdates,
    ).thenAnswer((_) => staleFacts.stream);
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => welcomes.stream);
    link = FakeConnectionStateProvider.opened();
    cache = ControllerFactCache(
      distributor: distributor,
      systemLifecycleCubit: lifecycle,
      communication: _MockCommunication(),
      link: link,
    );
  });

  tearDown(() async {
    cache.dispose();
    await lifecycleStates.close();
    await codes.close();
    await fixtureOffsets.close();
    await toolLengthOffsets.close();
    await staleFacts.close();
    await welcomes.close();
    await units.close();
    await link.close();
  });

  void setLifecycle(SystemLifecycleState next) {
    current = next;
    lifecycleStates.add(next);
  }

  void reportEverything() {
    codes.add(CodesUpdate(activeCodes: _codes));
    fixtureOffsets.add(FixtureOffsetUpdate(gCodeNumber: 92, offset: _offset));
    toolLengthOffsets.add(const TloOffsetUpdate(offset: 1.5));
  }

  void expectNothingHeld() {
    expect(cache.modalState, isNull);
    expect(cache.g92Offset, isNull);
    expect(cache.toolLengthOffset, isNull);
    expect(cache.toolNumber, isNull);
  }

  test('holds what the controller reported', () {
    reportEverything();

    expect(cache.modalState, _codes);
    expect(cache.toolNumber, 2);
    expect(cache.g92Offset, _offset);
    expect(cache.toolLengthOffset, 1.5);
  });

  test('a closed link discards every fact', () {
    reportEverything();
    setLifecycle(_disconnected);
    expectNothingHeld();
  });

  test('a report delivered after the link closed is not held', () {
    reportEverything();
    link.emit(const CncDisconnected());
    setLifecycle(_disconnected);
    reportEverything();
    expectNothingHeld();
  });

  /// @spec §spec:derived-state — the facts are keyed by the link
  /// generation, so they read as absent from the moment the link closes.
  group('keyed by the link', () {
    test('reads nothing once the link closes, before the lifecycle '
        'reports it, and tells its listeners', () {
      reportEverything();
      var changes = 0;
      final listening = cache.changes.listen((_) => changes++);

      link.emit(const CncDisconnected());

      expectNothingHeld();
      expect(changes, 1);
      listening.cancel();
    });

    test('the next link reads nothing of the last', () {
      reportEverything();
      link
        ..emit(const CncDisconnected())
        ..emit(
          const CncConnected(
            url: 'ws://next.test',
            machineStatus: .idle,
            backend: ControllerBackend.grblHal,
          ),
        );

      expectNothingHeld();
      toolLengthOffsets.add(const TloOffsetUpdate(offset: 2.5));
      expect(cache.toolLengthOffset, 2.5);
      expect(cache.modalState, isNull);
    });

    test('a link change with nothing held tells no one', () {
      var changes = 0;
      final listening = cache.changes.listen((_) => changes++);

      link.emit(const CncDisconnected());

      expect(changes, 0);
      listening.cancel();
    });
  });

  // A report mask rewritten from another sender owes the configuration
  // again with no restart, and changes none of these facts. The restart is
  // the controller's start-up report.
  test('a configuration owed again keeps every fact', () {
    reportEverything();
    setLifecycle(_owed);
    expect(cache.g92Offset, _offset);
    expect(cache.toolLengthOffset, 1.5);
    expect(cache.toolNumber, 2);
  });

  test('a restart discards every fact', () {
    reportEverything();
    welcomes.add(const FirmwareWelcomeUpdate(welcomeMessage: 'GrblHAL 1.1f'));
    expectNothingHeld();
  });

  test('a fact reported while the configuration is owed stays', () {
    setLifecycle(_owed);
    reportEverything();
    setLifecycle(_owed);
    expect(cache.toolLengthOffset, 1.5);
  });

  test('a restart while the configuration is owed discards every '
      'fact', () {
    setLifecycle(_owed);
    reportEverything();
    welcomes.add(const FirmwareWelcomeUpdate(welcomeMessage: 'GrblHAL 1.1f'));
    expectNothingHeld();
  });

  test('a motion makes the modal state unknown and keeps the '
      'offsets', () {
    reportEverything();
    setLifecycle(_running);

    expect(cache.modalState, isNull);
    expect(cache.toolLengthOffset, 1.5);
    expect(cache.toolNumber, 2);
  });

  test('a jog keeps the modal state', () {
    reportEverything();
    setLifecycle(_jogging);
    expect(cache.modalState, _codes);
  });

  test('a line that may change the modal state makes it unknown', () {
    reportEverything();
    staleFacts.add(const FactsStaleUpdate(parserState: true));
    expect(cache.modalState, isNull);
    expect(cache.g92Offset, _offset);
  });

  test('takes the G92 offset only at rest', () {
    setLifecycle(_running);
    fixtureOffsets.add(FixtureOffsetUpdate(gCodeNumber: 92, offset: _offset));
    expect(cache.g92Offset, isNull);
  });

  /// @spec §spec:derived-state — one predicate defines rest for every
  /// consumer, the lifecycle's: an idle machine behind an open door or
  /// asleep is not at rest, nor is one in check mode or not yet
  /// operational.
  group('refuses the G92 offset away from the lifecycle rest', () {
    final notAtRest = <String, SystemLifecycleState>{
      'behind an open door': SystemLifecycleState(
        SystemLifecycle.operational(
          safetyState: const SafetyDoor(substate: DoorSubstate.holding),
        ),
      ),
      'asleep': SystemLifecycleState(
        SystemLifecycle.operational(safetyState: const SafetySleep()),
      ),
      'in check mode': SystemLifecycleState(
        SystemLifecycle.operational(activityState: const ActivityChecking()),
      ),
      'initializing': SystemLifecycleState(SystemLifecycle.initializing()),
    };
    for (final MapEntry(key: name, value: state) in notAtRest.entries) {
      test(name, () {
        setLifecycle(state);
        fixtureOffsets.add(
          FixtureOffsetUpdate(gCodeNumber: 92, offset: _offset),
        );
        expect(cache.g92Offset, isNull);
      });
    }
  });

  /// @spec §spec:derived-state — a refresh stays owed until it is
  /// answered at rest, so a G92 answer refused because the machine left
  /// rest between the query and the answer is asked for again.
  test('owes the offsets again when it refuses a G92 answer', () async {
    final communication = _MockCommunication();
    var offsetsQueries = 0;
    when(
      () => communication.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((invocation) async {
      if (invocation.positionalArguments.single
          is FixtureOffsetsRequestCommand) {
        offsetsQueries++;
      }
      return true;
    });
    final refresh = ControllerFactRefresh(
      communicationRepository: communication,
      mayQuery: () => current.lifecycle.isAtRest,
      link: link,
    );
    final refreshingCache = ControllerFactCache(
      distributor: distributor,
      systemLifecycleCubit: lifecycle,
      communication: _MockCommunication(),
      link: link,
      factRefresh: refresh,
    );
    refresh.oweOffsets();
    expect(offsetsQueries, 1);

    setLifecycle(
      SystemLifecycleState(
        SystemLifecycle.operational(
          safetyState: const SafetyDoor(substate: DoorSubstate.holding),
        ),
      ),
    );
    fixtureOffsets.add(FixtureOffsetUpdate(gCodeNumber: 92, offset: _offset));
    expect(refreshingCache.g92Offset, isNull);
    refresh.evaluate();
    expect(offsetsQueries, 1, reason: 'no query goes out with the door open');

    setLifecycle(_idle);
    refresh.evaluate();
    expect(offsetsQueries, 2, reason: 'the refused answer owes a query');

    refreshingCache.dispose();
    refresh.dispose();
  });

  test('takes the G92 offset in an alarm with the machine idle', () {
    setLifecycle(
      SystemLifecycleState(
        SystemLifecycle.operational(safetyState: const SafetyAlarm(code: 1)),
      ),
    );
    fixtureOffsets.add(FixtureOffsetUpdate(gCodeNumber: 92, offset: _offset));
    expect(cache.g92Offset, _offset);
  });

  /// @spec §spec:widget-rebuild-scope — a status frame that reports the
  /// same units changes nothing its listeners derive
  test('tells its listeners of the units only when they change on the '
      'link', () {
    var changes = 0;
    cache.changes.listen((_) => changes++);

    units
      ..add(const MachineUnitsUpdate(reported: true))
      ..add(const MachineUnitsUpdate(reported: true));
    expect(changes, 1);

    units.add(const MachineUnitsUpdate(reported: false));
    expect(changes, 2);

    // The closed link takes the units with it, and the next link's first
    // report is news.
    link.emit(const CncDisconnected());
    expect(changes, 3);
    link.emit(
      const CncConnected(
        url: 'ws://next.test',
        machineStatus: .idle,
        backend: ControllerBackend.grblHal,
      ),
    );
    units.add(const MachineUnitsUpdate(reported: false));
    expect(changes, 4);
  });

  test('emits a change for each fact that changes', () {
    var changes = 0;
    cache.changes.listen((_) => changes++);
    reportEverything();
    setLifecycle(_disconnected);
    setLifecycle(_disconnected);

    expect(changes, 4);
  });
}
