import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show ClearanceRoute, Point;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_domain/rove_domain.dart';

import '../utils/empty_alarm_error_metadata.dart';
import '../utils/scripted_link.dart';
import '../utils/test_mocks.dart';

const String _ok = 'ok';

/// The banner grblHAL prints when it starts, after a reset included.
const String _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

/// The controller's answer to a parser-state query.
const String _parserStateAnswer = '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0]';

/// The controller's answer to the offsets query, in the order grblHAL's
/// `report.c` prints it: the systems, G28, G30, G92, the tool length
/// offset, and the last probe.
List<String> _offsetsAnswer({String g30 = '-10.000,-20.000,-5.000'}) => [
  '[G54:0.000,0.000,0.000]',
  '[G28:-1.000,-2.000,-3.000]',
  '[G30:$g30]',
  '[G92:0.000,0.000,0.000]',
  '[TLO:0.000]',
  '[PRB:0.000,0.000,0.000:0]',
  _ok,
];

/// @spec §spec:derived-state — a cached controller fact is refreshed
/// whenever anything could have changed it.
///
/// The communication repository, the message plane and its record of
/// outbound lines, the grblHAL backend parser, the distributor, the fact
/// refresh, the configuration cubit, and the fixture table are the real
/// components. The wire is scripted.
void main() {
  late ScriptedLink link;
  late MachineMessageDistributor distributor;
  late ControllerFactRefresh refresh;
  late MachineConfigurationCubit configuration;
  late FixtureTableCubit fixtures;

  /// Whether the controller is at rest, as the lifecycle tells the
  /// refresh.
  var atRest = true;

  Future<void> settle() => pumpEventQueue();

  /// The controller answers the oldest line it holds with [lines].
  Future<void> controllerAnswers(List<String> lines) async {
    for (final line in lines) {
      link.wire.controllerSays(line);
    }
    await settle();
  }

  setUp(() async {
    atRest = true;
    link = await ScriptedLink.open();
    distributor = MachineMessageDistributor(
      GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        EmptyAlarmErrorMetadata(),
        link: link.connection,
        pendantMode: () => link.router.pendantMode,
      ),
      link.communication,
      PerformanceMonitoringBloc(link: link.connection),
    );
    refresh = ControllerFactRefresh(
      communicationRepository: link.communication,
      distributor: distributor,
      mayQuery: () => atRest,
      link: link.connection,
    );
    configuration = MachineConfigurationCubit(
      distributor,
      link: link.connection,
    );
    fixtures = FixtureTableCubit(
      distributor,
      link.communication,
      link: link.connection,
    );
    await settle();
  });

  tearDown(() async {
    refresh.dispose();
    await configuration.close();
    await fixtures.close();
    distributor.dispose();
    await link.close();
  });

  String? setting(int number) =>
      configuration.currentConfiguration?.settings[number]?.value;

  group('a setting write', () {
    test('typed at the console is read back, and the cache takes the '
        "controller's answer", () async {
      await link.communication.sendCommand(
        const SystemCommand(r'$10=3'),
        origin: MessageOrigin.operator,
      );
      await controllerAnswers([_ok]);

      expect(link.lines.last, r'$10');

      await controllerAnswers([r'$10=3', _ok]);
      expect(setting(10), '3');
    });

    test('from the configuration panel is read back', () async {
      await link.communication.sendCommand(
        const SettingUpdateCommand(settingNumber: 130, value: '285'),
      );
      await controllerAnswers([_ok]);
      expect(link.lines.last, r'$130');

      await controllerAnswers([r'$130=285.000', _ok]);
      expect(setting(130), '285.000');
    });

    test("refused, leaves the cache holding the controller's value", () async {
      await controllerAnswers([r'$10=511']);
      await link.communication.sendCommand(
        const SystemCommand(r'$10=99999'),
        origin: MessageOrigin.operator,
      );
      await controllerAnswers(['error:33']);
      expect(link.lines.last, r'$10');

      await controllerAnswers([r'$10=511', _ok]);
      expect(setting(10), '511');
    });

    test('is read back once the controller comes to rest', () async {
      atRest = false;
      await link.communication.sendCommand(const SystemCommand(r'$10=3'));
      await controllerAnswers([_ok]);
      expect(link.lines, isNot(contains(r'$10')));

      atRest = true;
      refresh.evaluate();
      await settle();

      expect(link.lines.last, r'$10');
    });
  });

  // The modal state is owed again when a line may have changed it, and
  // goes out at rest. A jog leaves it as it was: grblHAL parses a jog
  // apart from the program's modal state.
  group('the modal state', () {
    test('is asked for again when a G-code line is accepted', () async {
      await link.communication.sendCommand(
        const SystemCommand('G20'),
        origin: MessageOrigin.operator,
      );
      await controllerAnswers([_ok]);

      expect(link.lines.last, r'$G');
    });

    test('is not asked for after a jog', () async {
      await link.communication.sendCommand(
        const SystemCommand(r'$J=G91 X-1 F100'),
      );
      await controllerAnswers([_ok]);

      expect(link.lines, isNot(contains(r'$G')));
    });
  });

  // A refresh owed while a run's lines are unanswered waits for the last
  // of them, and goes out on its reply, not on a later, unrelated change
  // (§spec:derived-state).
  test('a refresh held for a run line goes out on the reply that answers '
      'the last of them', () async {
    refresh.watchRun(
      holdsLink: () => link.router.unansweredRunLines > 0,
      changes: [link.router.runLinesAnswered],
    );
    await link.communication.sendCommand(
      const SystemCommand('G4 P1'),
      origin: MessageOrigin.program,
    );
    refresh.oweOffsets();
    await settle();
    expect(link.lines, isNot(contains(r'$#')));

    // A refused line names no fact, so only the record's change can let
    // the held refresh go.
    await controllerAnswers(['error:20']);

    expect(link.lines.skip(1), [r'$#']);
  });

  // An earlier offsets query another sender made, system traffic like the
  // refresh, is answered after the refresh sends its own. Its answer
  // reflects the controller before the refresh query, so it does not make
  // the offsets fresh.
  test('the offsets are fresh only on the answer to the query the refresh '
      'sent', () async {
    await link.communication.sendCommand(const FixtureOffsetsRequestCommand());
    bool? fresh;
    unawaited(refresh.refreshOffsets().then((value) => fresh = value));
    await settle();
    expect(link.lines, [r'$#', r'$#']);

    await controllerAnswers(_offsetsAnswer());
    expect(fresh, isNull);

    await controllerAnswers(_offsetsAnswer());
    expect(fresh, isTrue);
  });

  // A lost reply leaves the line it answered unproven, and the line was
  // executed: what it changed is owed again.
  test('a line whose reply was lost owes what it may have changed', () async {
    await link.communication.sendCommand(const SystemCommand('G10 L20 P1 X0'));
    await link.communication.sendCommand(const SystemCommand(r'$G'));
    // The reply to G10 is lost: the parser-state answer arrives first.
    await controllerAnswers([_parserStateAnswer, _ok]);

    expect(link.lines.skip(2), contains(r'$#'));
  });

  // The queries are numbered per link, so what one link sent, lost or
  // was answered says nothing about the next (§spec:memoized-derivations).
  group('across links', () {
    /// A receive buffer the filler line leaves no room in.
    const rxCapacity = 24;
    const filler = 'G4 P0.001 (fills it up)';

    Future<void> closeLink() async {
      link.connection.emit(const CncDisconnected());
      await settle();
    }

    Future<void> openLink() async {
      link.connection.emit(
        const CncConnected(
          url: scriptedLinkUrl,
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await settle();
    }

    test('a query the closing link dropped unsent leaves the next link '
        'waiting for the answer to its own', () async {
      await controllerAnswers(['<Idle|MPos:0,0,0|Bf:35,$rxCapacity>']);
      unawaited(link.communication.sendCommand(const SystemCommand(filler)));
      refresh.oweOffsets();
      await settle();
      // The query waits for room in the receive buffer.
      expect(link.lines.last, filler);

      // The close drops the waiting query, and its send completes unsent
      // after the link is gone.
      await closeLink();
      await openLink();

      // The query a settled link owes.
      refresh.oweOffsets();
      await settle();
      expect(link.lines.last, r'$#');
      expect(refresh.offsetsFresh, isFalse);

      bool? fresh;
      unawaited(refresh.refreshOffsets().then((value) => fresh = value));
      await settle();

      // The answer to the settle query predates the drive's own query.
      await controllerAnswers(_offsetsAnswer());
      expect(fresh, isNull);

      await controllerAnswers(_offsetsAnswer());
      expect(fresh, isTrue);
    });

    test('a query the closed link left unanswered is not awaited on the '
        'next link', () async {
      refresh.oweOffsets();
      await settle();
      expect(refresh.offsetsFresh, isFalse);

      await closeLink();
      expect(refresh.offsetsFresh, isTrue);
      await openLink();

      expect(refresh.offsetsFresh, isTrue);
    });

    test('a wait for fresh offsets does not end on the answer to another '
        "link's query", () async {
      const shortWait = Duration(milliseconds: 50);
      final waited = refresh.refreshOffsets(timeout: shortWait);
      await settle();

      await closeLink();
      await openLink();
      refresh.oweOffsets();
      await controllerAnswers(_offsetsAnswer());

      expect(await waited, isFalse);
    });

    test('a wait for fresh offsets ends when its link closes', () async {
      /// Well inside the time the wait allows the controller to answer.
      const promptly = Duration(milliseconds: 500);
      final waited = refresh.refreshOffsets();
      await settle();

      await closeLink();

      expect(await waited.timeout(promptly), isFalse);
    });

    test('a refresh asked for with no link open is refused at once', () async {
      await closeLink();

      expect(await refresh.refreshOffsets(), isFalse);
    });
  });

  group('the stored positions', () {
    test('are asked for again when a line that sets one is accepted', () async {
      await link.communication.sendCommand(
        const SystemCommand('G30.1'),
        origin: MessageOrigin.operator,
      );
      await controllerAnswers([_ok]);
      // The line changed the modal state too.
      expect(link.lines.skip(1), [r'$#', r'$G']);

      await controllerAnswers(_offsetsAnswer(g30: '-7.000,-8.000,-9.000'));
      expect(
        fixtures
            .state
            .homePositions[MachineDestinationKind.toolChange]
            ?.coordinates,
        Point.xyz(-7, -8, -9),
      );
    });

    // A restart may follow a change another sender made, so the
    // positions held before it are dropped and the answer after it stands.
    test('are dropped when the controller restarts on the open link, and '
        'taken again from its answer', () async {
      await link.communication.sendCommand(const SystemCommand('G30.1'));
      await controllerAnswers([_ok]);
      await controllerAnswers(_offsetsAnswer());
      await controllerAnswers([_parserStateAnswer, _ok]);
      expect(fixtures.state.homePositions, isNotEmpty);

      await controllerAnswers([_banner]);

      expect(link.connection.connectionState.linkOpen, isTrue);
      expect(fixtures.state.homePositions, isEmpty);

      final sentBefore = link.lines.length;
      refresh.evaluate();
      await settle();
      expect(link.lines.skip(sentBefore), [r'$#', r'$G']);
      await controllerAnswers(_offsetsAnswer(g30: '-4.000,-5.000,-6.000'));
      expect(
        fixtures
            .state
            .homePositions[MachineDestinationKind.toolChange]
            ?.coordinates,
        Point.xyz(-4, -5, -6),
      );
    });

    test('are not asked for when such a line is refused', () async {
      await link.communication.sendCommand(const SystemCommand('G30.1'));
      await controllerAnswers(['error:9']);

      expect(link.lines, isNot(contains(r'$#')));
    });

    test('are asked for when the work offset changes at rest', () async {
      await controllerAnswers(['<Idle|MPos:0,0,0|WCO:0.000,0.000,0.000>']);
      expect(link.lines, isNot(contains(r'$#')));

      await controllerAnswers(['<Idle|MPos:0,0,0|WCO:1.000,0.000,0.000>']);

      expect(link.lines.last, r'$#');
    });

    test('are fresh for a route only once the controller answers', () async {
      bool? fresh;
      unawaited(refresh.refreshOffsets().then((value) => fresh = value));
      await settle();
      expect(link.lines.last, r'$#');
      expect(fresh, isNull);

      await controllerAnswers(_offsetsAnswer());

      expect(fresh, isTrue);
    });

    group('a drive to G30', () {
      /// How long the test that expects no answer waits it out, in real
      /// time.
      const noAnswerTimeout = Duration(milliseconds: 50);

      /// A test that expects the answer waits the default time for it.
      /// A short wait there would race the test's own steps, and on a
      /// loaded machine the drive would give up before the controller
      /// answered.
      Future<RouteManagementCubit> routesFor({
        JoggingBloc? jogging,
        Duration offsetsAnswerTimeout =
            ControllerFactRefresh.defaultAnswerTimeout,
      }) async {
        await controllerAnswers(_offsetsAnswer());
        final coordinates = MockMachineCoordinatesCubit();
        when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());
        when(() => coordinates.state).thenReturn(
          MachineCoordinatesUpdated(
            workPosition: Point.xyz(-1, -1, -1),
            machinePosition: Point.xyz(-1, -1, -1),
          ),
        );
        final settings = MockMachineConfigurationCubit();
        when(() => settings.stream).thenAnswer((_) => const Stream.empty());
        when(
          () => settings.state,
        ).thenReturn(const MachineConfigurationInitial());
        final profiles = MockProfileRepository();
        when(
          () => profiles.activeProfileStream,
        ).thenAnswer((_) => const Stream.empty());
        final lifecycle = MockSystemLifecycleCubit();
        when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
        when(() => lifecycle.state).thenReturn(
          SystemLifecycleState(isHomed: true, SystemLifecycle.operational()),
        );
        when(() => lifecycle.factRefresh).thenReturn(refresh);
        final routes = RouteManagementCubit(
          machineCoordinatesCubit: coordinates,
          machineConfigurationCubit: settings,
          profileRepository: profiles,
          fixtureTableCubit: fixtures,
          systemLifecycleCubit: lifecycle,
          joggingBloc: jogging ?? JogAvailable(),
          routeBuilder: const DefaultRouteBuilder(),
          eventJournal: EventJournal(),
          offsetsAnswerTimeout: offsetsAnswerTimeout,
        );
        addTearDown(routes.close);

        return routes;
      }

      MachineDestination g30() =>
          fixtures.state.homePositions[MachineDestinationKind.toolChange]!;

      Future<Result<MotionPlanResult, MotionPlanError>> sendNothing(
        ClearanceRoute route,
      ) async => const Result.success(MotionPlanResult(commandsSent: 1));

      test('is refused, with the reason, when the controller does not '
          'answer', () async {
        final routes = await routesFor(offsetsAnswerTimeout: noAnswerTimeout);
        var sent = 0;

        final outcome = await routes.drive(g30(), (route) {
          sent++;
          return sendNothing(route);
        });

        expect(outcome, isA<RouteDriveRefused>());
        expect(
          (outcome as RouteDriveRefused).reason,
          contains('did not report'),
        );
        expect(sent, 0);
      });

      /// @spec §spec:state-management — the drive is refused by the rule
      /// its controls read, as the rule stands when the route would go
      test('is refused when the jog rule turns to refuse during the wait '
          'for the answer', () async {
        final jogging = JogAvailable();
        final routes = await routesFor(jogging: jogging);
        var sent = 0;

        final drive = routes.drive(g30(), (route) {
          sent++;
          return sendNothing(route);
        });
        await settle();
        // A run started while the controller had not answered yet.
        jogging.jogAvailable = false;
        await controllerAnswers(_offsetsAnswer());

        expect(await drive, isA<RouteDriveRefused>());
        expect(sent, 0);
      });

      test('admits one drive at a time', () async {
        final routes = await routesFor();

        final first = routes.drive(g30(), sendNothing);
        await settle();
        final second = await routes.drive(g30(), sendNothing);

        expect(second, isA<RouteDriveRefused>());
        await controllerAnswers(_offsetsAnswer());
        expect(await first, isA<RouteDriveSent>());
      });
    });

    // A route drives the machine to the position the controller holds,
    // so it reads that position after asking for it.
    test('a route to G30 waits for the answer and ends where the '
        'controller holds it', () async {
      await controllerAnswers(_offsetsAnswer(g30: '-10.000,-20.000,-5.000'));
      final coordinates = MockMachineCoordinatesCubit();
      when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());
      when(() => coordinates.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(-1, -1, -1),
          machinePosition: Point.xyz(-1, -1, -1),
        ),
      );
      final settings = MockMachineConfigurationCubit();
      when(() => settings.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => settings.state,
      ).thenReturn(const MachineConfigurationInitial());
      final profiles = MockProfileRepository();
      when(
        () => profiles.activeProfileStream,
      ).thenAnswer((_) => const Stream.empty());
      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => lifecycle.state,
      ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
      when(() => lifecycle.factRefresh).thenReturn(refresh);
      final routes = RouteManagementCubit(
        machineCoordinatesCubit: coordinates,
        machineConfigurationCubit: settings,
        profileRepository: profiles,
        fixtureTableCubit: fixtures,
        systemLifecycleCubit: lifecycle,
        joggingBloc: JogAvailable(),
        routeBuilder: const DefaultRouteBuilder(),
        eventJournal: EventJournal(),
      );
      addTearDown(routes.close);
      final g30 =
          fixtures.state.homePositions[MachineDestinationKind.toolChange]!;

      // Another client moved G30 since the app last asked.
      ClearanceRoute? route;
      unawaited(routes.freshRouteTo(g30).then((value) => route = value));
      await settle();
      expect(link.lines.last, r'$#');
      expect(route, isNull);

      await controllerAnswers(_offsetsAnswer(g30: '-30.000,-40.000,-6.000'));

      expect(route?.end, Point.xyz(-30, -40, -6));
    });
  });
}
