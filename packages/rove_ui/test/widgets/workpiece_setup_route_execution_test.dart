import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' as cnc;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
// Import RouteSettings through an alias to avoid conflicting with
// Flutter's RouteSettings (from material.dart).
import 'package:rove_domain/rove_domain.dart' as route_state show RouteSettings;
import 'package:rove_domain/rove_domain.dart' hide RouteSettings;
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

class MockClearanceRouteExecutionUseCase extends Mock
    implements ClearanceRouteExecutionUseCase {}

void main() {
  late MockSystemLifecycleCubit lifecycleCubit;
  late MockProfileManagementBloc profileBloc;
  late MockJoggingBloc joggingBloc;
  late MockRouteManagementCubit routeManagementCubit;
  late MockClearanceRouteExecutionUseCase mockUseCase;

  final destination = NamedDestination(
    id: 'home1',
    label: 'Machine Home (G28)',
    coordinates: cnc.Point.xyz(0, 0, 0),
  );

  final staleRoute = cnc.ClearanceRoute.between(
    cnc.Point.xyz(100, 100, -10),
    cnc.Point.xyz(0, 0, 0),
  );

  final freshRoute = cnc.ClearanceRoute.between(
    cnc.Point.xyz(50, 50, -5),
    cnc.Point.xyz(0, 0, 0),
  );

  setUpAll(() {
    registerFallbackValue(staleRoute);
    registerFallbackValue(
      (cnc.ClearanceRoute _) async =>
          const Result<MotionPlanResult, MotionPlanError>.success(
            MotionPlanResult(commandsSent: 0),
          ),
    );
  });

  Future<FilledButton> pumpAndFindButton(
    WidgetTester tester, {
    NotificationService? notifications,
  }) async {
    await pumpWithProviders(
      tester,
      const WorkpieceSetup(),
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
      joggingBloc: joggingBloc,
      routeManagementCubit: routeManagementCubit,
      clearanceRouteExecutionUseCase: mockUseCase,
      notificationService: notifications,
    );
    final label = find.text('Machine Home (G28)');
    await tester.ensureVisible(label);
    await tester.pumpAndSettle();

    return tester.widget<FilledButton>(
      find.ancestor(of: label, matching: find.byType(FilledButton)),
    );
  }

  setUp(() {
    lifecycleCubit = MockSystemLifecycleCubit();
    profileBloc = MockProfileManagementBloc();
    joggingBloc = MockJoggingBloc();
    routeManagementCubit = MockRouteManagementCubit();
    mockUseCase = MockClearanceRouteExecutionUseCase();

    when(() => lifecycleCubit.state).thenReturn(operationalIdle(isHomed: true));
    when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

    when(() => profileBloc.state).thenReturn(
      ProfileManagementLoaded(
        profiles: const [],
        activeProfile: MachineProfile(
          id: '1',
          name: 'Test CNC',
          controllerAddress: 'ws://localhost:81',
        ),
      ),
    );
    when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());

    when(
      () => joggingBloc.state,
    ).thenReturn(JoggingReady(settings: defaultJogSettings()));
    when(() => joggingBloc.stream).thenAnswer((_) => const Stream.empty());

    // The state names the destination as routed and holds no route.
    when(() => routeManagementCubit.state).thenReturn(
      RouteManagementLoaded(
        routedDestinationIds: const {'home1'},
        destinations: [destination],
        settings: const route_state.RouteSettings(),
      ),
    );
    when(
      () => routeManagementCubit.stream,
    ).thenAnswer((_) => const Stream.empty());

    // The drive builds its route at execution time, from the current
    // position, and sends it.
    when(() => routeManagementCubit.drive(destination, any())).thenAnswer((
      invocation,
    ) async {
      final send =
          invocation.positionalArguments[1]
              as Future<Result<MotionPlanResult, MotionPlanError>> Function(
                cnc.ClearanceRoute,
              );
      final result = await send(freshRoute);
      return RouteDriveSent(result.value.commandsSent);
    });

    // Mock use case
    when(() => mockUseCase.execute(any())).thenAnswer(
      (_) async => const Result.success(MotionPlanResult(commandsSent: 3)),
    );
  });

  // A route is a run of G53 rapids, and grblHAL's soft limits bound
  // only homed axes, so a route waits for a homed machine
  // (§spec:route-management).
  testWidgets('a route waits for a homed machine, and says so', (tester) async {
    when(() => routeManagementCubit.state).thenReturn(
      RouteManagementLoaded(
        routedDestinationIds: const {'home1'},
        destinations: [destination],
        settings: const route_state.RouteSettings(),
        driveRefusal: RouteDriveRefusal.notHomed,
      ),
    );

    await pumpWithProviders(
      tester,
      const WorkpieceSetup(),
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
      joggingBloc: joggingBloc,
      routeManagementCubit: routeManagementCubit,
      clearanceRouteExecutionUseCase: mockUseCase,
    );
    final label = find.text('Machine Home (G28)');
    await tester.ensureVisible(label);
    await tester.pumpAndSettle();

    final button = tester.widget<FilledButton>(
      find.ancestor(of: label, matching: find.byType(FilledButton)),
    );
    expect(button.onPressed, isNull);
    expect(
      find.text('Routes wait for the controller to report the machine homed.'),
      findsOneWidget,
    );
  });

  /// @spec §spec:state-management — the buttons read the route cubit's
  /// verdict, which follows the jog rule, so they disable with the jog pad
  // A route needs a start point, so a destination the cubit has built no
  // route to is offered and inert (§spec:route-management).
  testWidgets('a destination no route leads to is not armed', (tester) async {
    when(() => routeManagementCubit.state).thenReturn(
      RouteManagementLoaded(
        destinations: [destination],
        settings: const route_state.RouteSettings(),
      ),
    );

    final button = await pumpAndFindButton(tester);

    expect(button.onPressed, isNull);
  });

  testWidgets('the destination buttons are disabled while the jog rule '
      'refuses a jog, on a homed and idle machine', (tester) async {
    when(() => routeManagementCubit.state).thenReturn(
      RouteManagementLoaded(
        routedDestinationIds: const {'home1'},
        destinations: [destination],
        settings: const route_state.RouteSettings(),
        driveRefusal: RouteDriveRefusal.jogUnavailable,
      ),
    );

    final button = await pumpAndFindButton(tester);

    expect(button.onPressed, isNull);
    expect(find.textContaining('Routes wait for'), findsNothing);
  });

  /// @spec §spec:state-management — the bloc's state owns the active
  /// profile, whichever operation the state describes
  group('the route buttons and the work coordinate selector stay', () {
    final profile = MachineProfile(
      id: '1',
      name: 'Test CNC',
      controllerAddress: 'ws://localhost:81',
    );
    final states = <String, ProfileManagementState>{
      'while a profile edit is in progress':
          ProfileManagementOperationInProgress(
            operation: 'Updating profile...',
            profiles: [profile],
            activeProfile: profile,
          ),
      'after a profile edit': ProfileManagementLoaded(
        profiles: [profile],
        activeProfile: profile,
      ),
    };

    for (final MapEntry(key: condition, value: state) in states.entries) {
      testWidgets(condition, (tester) async {
        when(() => profileBloc.state).thenReturn(state);

        final button = await pumpAndFindButton(tester);

        expect(button.onPressed, isNotNull);
        expect(find.textContaining('Create a profile'), findsNothing);
      });
    }
  });

  group('fresh-route-at-execution', () {
    testWidgets(
      'executes the route built at execution time, not stale BlocBuilder state',
      (tester) async {
        await pumpWithProviders(
          tester,
          const WorkpieceSetup(),
          lifecycleCubit: lifecycleCubit,
          profileBloc: profileBloc,
          joggingBloc: joggingBloc,
          routeManagementCubit: routeManagementCubit,
          clearanceRouteExecutionUseCase: mockUseCase,
        );

        // Find the destination button (may be off-screen in the scroll view)
        final buttonFinder = find.text('Machine Home (G28)');
        expect(buttonFinder, findsOneWidget);

        // Scroll until the button is visible
        await tester.ensureVisible(buttonFinder);
        await tester.pumpAndSettle();

        // The destination button is a FilledButton containing 'Machine Home (G28)'
        final elevatedButtonFinder = find.ancestor(
          of: buttonFinder,
          matching: find.byType(FilledButton),
        );
        expect(elevatedButtonFinder, findsOneWidget);

        // Verify the button is enabled (has an onPressed handler)
        final button = tester.widget<FilledButton>(elevatedButtonFinder);
        expect(button.onPressed, isNotNull, reason: 'Button should be enabled');

        await tester.tap(elevatedButtonFinder);
        await tester.pumpAndSettle();

        // Verify the fresh route was executed, not the stale one
        final captured = verify(
          () => mockUseCase.execute(captureAny()),
        ).captured;
        expect(captured, hasLength(1));
        expect(captured.first, equals(freshRoute));
      },
    );

    // One drive at a time: the destinations wait while a route is
    // prepared or sent.
    testWidgets('the destination buttons are disabled while a drive is '
        'pending', (tester) async {
      when(() => routeManagementCubit.state).thenReturn(
        RouteManagementLoaded(
          routedDestinationIds: const {'home1'},
          destinations: [destination],
          settings: const route_state.RouteSettings(),
          driveRefusal: RouteDriveRefusal.driving,
        ),
      );

      final button = await pumpAndFindButton(tester);

      expect(button.onPressed, isNull);
    });

    testWidgets('a refused drive tells the operator why', (tester) async {
      when(() => routeManagementCubit.drive(destination, any())).thenAnswer(
        (_) async => const RouteDriveRefused(
          'The controller did not report where it holds the position.',
        ),
      );
      final notifications = NotificationService();

      final button = await pumpAndFindButton(
        tester,
        notifications: notifications,
      );
      button.onPressed!();
      await tester.pumpAndSettle();

      expect(
        notifications.notifications.map((n) => n.message),
        contains(contains('did not report where it holds the position')),
      );
      verifyNever(() => mockUseCase.execute(any()));
    });
  });
}
