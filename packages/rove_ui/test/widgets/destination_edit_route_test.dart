import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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
import 'package:rove_ui/src/widgets/destinations/destination_card.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

class _MockAppPreferencesCubit extends MockCubit<AppPreferences>
    implements AppPreferencesCubit {}

class _MockClearanceRouteExecutionUseCase extends Mock
    implements ClearanceRouteExecutionUseCase {}

/// @spec §spec:route-management — a drive goes to the destination the
/// profile holds, and an edit the operator did not submit is no part of it
void main() {
  final vise = NamedDestination(
    id: 'vise',
    label: 'Vise',
    coordinates: cnc.Point.xyz(-55.2, -10, -3),
  );
  final profile = MachineProfile(
    id: 'p',
    name: 'Shop',
    controllerAddress: 'ws://machine.test:81',
    namedDestinations: [vise],
  );
  final route = cnc.ClearanceRoute.between(
    cnc.Point.xyz(0, 0, 0),
    vise.coordinates,
  );

  setUpAll(() {
    registerFallbackValue(const ProfileManagementLoadRequested());
    registerFallbackValue(route);
    registerFallbackValue(vise);
    registerFallbackValue(
      (cnc.ClearanceRoute _) async =>
          const Result<MotionPlanResult, MotionPlanError>.success(
            MotionPlanResult(commandsSent: 0),
          ),
    );
  });

  testWidgets(
    'a partial coordinate left for a route button writes nothing to the '
    'profile, and the drive goes to the destination the profile holds',
    (tester) async {
      final profileBloc = MockProfileManagementBloc();
      when(() => profileBloc.state).thenReturn(
        ProfileManagementLoaded(profiles: [profile], activeProfile: profile),
      );
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());
      final lifecycleCubit = MockSystemLifecycleCubit();
      when(
        () => lifecycleCubit.state,
      ).thenReturn(operationalIdle(isHomed: true));
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      final routes = MockRouteManagementCubit();
      when(() => routes.state).thenReturn(
        RouteManagementLoaded(
          routedDestinationIds: {vise.id},
          destinations: [vise],
          settings: const route_state.RouteSettings(),
        ),
      );
      when(() => routes.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => routes.drive(any(), any()),
      ).thenAnswer((_) async => const RouteDriveSent(3));
      final prefs = _MockAppPreferencesCubit();
      when(() => prefs.state).thenReturn(const AppPreferences());
      when(() => prefs.stream).thenAnswer((_) => const Stream.empty());

      // Settings beside Manual Control, as with both side bars open.
      tester.view.physicalSize = const Size(1600, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pumpWithProviders(
        tester,
        BlocProvider<AppPreferencesCubit>.value(
          value: prefs,
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: AppSettings()),
              Expanded(child: WorkpieceSetup()),
            ],
          ),
        ),
        profileBloc: profileBloc,
        lifecycleCubit: lifecycleCubit,
        routeManagementCubit: routes,
        clearanceRouteExecutionUseCase: _MockClearanceRouteExecutionUseCase(),
      );
      await tester.pump();

      final card = find.widgetWithText(DestinationCard, 'Operator Destination');
      final x = find.descendant(
        of: card,
        matching: find.widgetWithText(TextField, 'X'),
      );
      // On the way to typing another coordinate.
      await tester.enterText(x, '-5');

      // The operator leaves the field for the route button. The field
      // gives up its focus here, as it does to Tab or to a press that takes
      // focus: inside the view container this harness mounts, the press on
      // the button alone leaves the focus where it was.
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Vise');
      await tester.tap(button);
      await tester.pumpAndSettle();

      verifyNever(() => profileBloc.add(any()));
      expect(verify(() => routes.drive(captureAny(), any())).captured, [vise]);
      expect(tester.widget<TextField>(x).controller!.text, '-55.200');
    },
  );
}
