import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show ClearanceRoute, Point;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';

import '../utils/scripted_link.dart';
import '../utils/test_mocks.dart';

/// The frame the refresh sends for the stored offsets and positions.
final Object? _parametersRequest = jsonDecode(lcnc.BridgeRequests.parameters());

/// @spec §spec:linuxcnc-backend, §spec:derived-state — on LinuxCNC the
/// fixture table and the tool-change destination come from the bridge's
/// stored parameters, refreshed as on grblHAL.
///
/// The communication repository, the message plane, the LinuxCNC backend
/// parser and translator, the distributor, the fact refresh, the fixture
/// table and the routes are the real components. The bridge is scripted.
void main() {
  late ScriptedLink link;
  late MachineMessageDistributor distributor;
  late ControllerFactRefresh refresh;
  late FixtureTableCubit fixtures;

  Future<void> settle() => pumpEventQueue();

  /// The bridge sends the frame whose ProtoJSON form is [frame].
  Future<void> bridgeSays(Object? frame) async {
    link.wire.controllerSays(jsonEncode(frame));
    await settle();
  }

  /// A status snapshot of an idle machine at parameter [epoch].
  Object? idleAt(int epoch) =>
      (LinuxCncScenarios.idle()..parameterEpoch = epoch).toProto3Json();

  /// The frames the app sent, decoded.
  List<Object?> sentFrames() => [
    for (final line in link.lines) jsonDecode(line),
  ];

  setUp(() async {
    link = await ScriptedLink.open(backend: ControllerBackend.linuxCnc);
    distributor = MachineMessageDistributor(
      LinuxCncBackendParser(link: link.connection),
      link.communication,
      PerformanceMonitoringBloc(link: link.connection),
    );
    refresh = ControllerFactRefresh(
      communicationRepository: link.communication,
      distributor: distributor,
      mayQuery: () => true,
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
    await fixtures.close();
    distributor.dispose();
    await link.close();
  });

  test(
    'the fixture table shows every work system the bridge reports',
    () async {
      refresh.oweOffsets();
      await settle();
      expect(sentFrames().last, _parametersRequest);

      await bridgeSays(
        LinuxCncScenarios.parameters(
          workOffsets: [
            for (var system = 0; system < 9; system++)
              [-10.0 * (system + 1), -1.0, -2.0, 0, 0, 0, 0, 0, 0],
          ],
        ).toProto3Json(),
      );

      final slots = fixtures.state.slots;
      expect(slots.keys, [0, 1, 2, 3, 4, 5, 6, 7, 8]);
      expect(slots[1]!.offset, Point.xyz(-20, -1, -2));
      expect(slots[8]!.offset, Point.xyz(-90, -1, -2));
    },
  );

  test('the tool-change destination is the stored G30', () async {
    refresh.oweOffsets();
    await settle();

    await bridgeSays(LinuxCncScenarios.parameters().toProto3Json());

    expect(
      fixtures
          .state
          .homePositions[MachineDestinationKind.toolChange]
          ?.coordinates,
      Point.xyz(-100, -50, -10),
    );
  });

  test('a moved parameter epoch asks the bridge again', () async {
    await bridgeSays(idleAt(3));
    final before = sentFrames().length;

    await bridgeSays(idleAt(3));
    expect(
      sentFrames().skip(before),
      isNot(anyElement(equals(_parametersRequest))),
    );

    // Another client set G55 or stored G30: the bridge moves the epoch.
    await bridgeSays(idleAt(4));
    expect(sentFrames().skip(before), anyElement(equals(_parametersRequest)));
  });

  // A route drives the machine to the position the controller holds, so
  // it reads that position after asking for it.
  test('a route to G30 waits for the answer and ends where the bridge '
      'reports it', () async {
    refresh.oweOffsets();
    await settle();
    await bridgeSays(LinuxCncScenarios.parameters().toProto3Json());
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
    when(() => settings.state).thenReturn(const MachineConfigurationInitial());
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
    final sentBefore = sentFrames().length;

    // An operator stored G30 at the native GUI since the app last asked.
    ClearanceRoute? route;
    unawaited(routes.freshRouteTo(g30).then((value) => route = value));
    await settle();
    expect(sentFrames().skip(sentBefore), [_parametersRequest]);
    expect(route, isNull);

    await bridgeSays(
      LinuxCncScenarios.parameters(
        g30: const [-30.0, -40.0, -6.0, 0, 0, 0, 0, 0, 0],
      ).toProto3Json(),
    );

    expect(route?.end, Point.xyz(-30, -40, -6));
  });
}
