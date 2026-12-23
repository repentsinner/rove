import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  group('RouteManagementCubit transition table audit', () {
    /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
    test('valid transitions from Initial', () {
      const initial = RouteManagementInitial();
      final loaded = RouteManagementLoaded(
        destinations: const [],
        settings: const RouteSettings(),
      );
      final error = RouteManagementError(
        destinations: const [],
        settings: const RouteSettings(),
      );

      expect(RouteManagementCubit.isValidTransition(initial, loaded), isTrue);
      expect(RouteManagementCubit.isValidTransition(initial, error), isTrue);
      // Initial -> Initial (clearRoutes idempotent)
      expect(RouteManagementCubit.isValidTransition(initial, initial), isTrue);
    });

    test('valid transitions from Loaded', () {
      const initial = RouteManagementInitial();
      final loaded = RouteManagementLoaded(
        destinations: const [],
        settings: const RouteSettings(),
      );
      final loaded2 = RouteManagementLoaded(
        routedDestinationIds: const {'dest1'},
        destinations: const [],
        settings: const RouteSettings(),
      );
      final error = RouteManagementError(
        destinations: const [],
        settings: const RouteSettings(),
      );

      // Loaded -> Loaded (self-transition for updated data)
      expect(RouteManagementCubit.isValidTransition(loaded, loaded2), isTrue);
      expect(RouteManagementCubit.isValidTransition(loaded, error), isTrue);
      expect(RouteManagementCubit.isValidTransition(loaded, initial), isTrue);
    });

    test('valid transitions from Error', () {
      const initial = RouteManagementInitial();
      final loaded = RouteManagementLoaded(
        destinations: const [],
        settings: const RouteSettings(),
      );
      final error = RouteManagementError(
        destinations: const [],
        settings: const RouteSettings(),
      );
      final error2 = RouteManagementError(
        destinations: const [],
        settings: const RouteSettings(),
      );

      expect(RouteManagementCubit.isValidTransition(error, loaded), isTrue);
      expect(RouteManagementCubit.isValidTransition(error, initial), isTrue);
      expect(RouteManagementCubit.isValidTransition(error, error2), isTrue);
    });

    test('exhaustive source-state mapping — every state is a source', () {
      const initial = RouteManagementInitial();
      final loaded = RouteManagementLoaded(
        destinations: const [],
        settings: const RouteSettings(),
      );
      final error = RouteManagementError(
        destinations: const [],
        settings: const RouteSettings(),
      );

      final allStates = <RouteManagementState>[initial, loaded, error];

      for (final source in allStates) {
        final hasValidTarget = allStates.any(
          (target) => RouteManagementCubit.isValidTransition(source, target),
        );
        expect(
          hasValidTarget,
          isTrue,
          reason: '${source.runtimeType} must have at least one valid target',
        );
      }
    });
  });

  group('RouteSettings', () {
    test('creates instance with default values', () {
      const settings = RouteSettings();

      expect(settings.traversalZ, equals(0.0));
      expect(settings.clearanceFloor, equals(-5.0));
      expect(settings.defaultFeedRate, equals(1000.0));
    });

    test('creates instance with custom values', () {
      const settings = RouteSettings(
        traversalZ: -2.0,
        clearanceFloor: -7.0,
        defaultFeedRate: 2000.0,
      );

      expect(settings.traversalZ, equals(-2.0));
      expect(settings.clearanceFloor, equals(-7.0));
      expect(settings.defaultFeedRate, equals(2000.0));
    });

    test('copyWith works correctly', () {
      const settings = RouteSettings();
      final updated = settings.copyWith(traversalZ: -10.0);

      expect(updated.traversalZ, equals(-10.0));
      expect(updated.clearanceFloor, equals(-5.0)); // unchanged
      expect(updated.defaultFeedRate, equals(1000.0)); // unchanged
    });

    test('equality works correctly', () {
      const settings1 = RouteSettings();
      const settings2 = RouteSettings();
      const settings3 = RouteSettings(traversalZ: -10.0);

      expect(settings1, equals(settings2));
      expect(settings1, isNot(equals(settings3)));
    });

    /// @spec §spec:clearance-route-optimization — clearanceFloor = traversalZ - offset
    test('clearanceFloor is independent from traversalZ', () {
      const settings = RouteSettings(clearanceFloor: -15.0);

      expect(settings.traversalZ, equals(0.0));
      expect(settings.clearanceFloor, equals(-15.0));
    });
  });

  group('RouteManagementInitial', () {
    test('creates initial state', () {
      const state = RouteManagementInitial();
      expect(state.props, isEmpty);
    });

    test('equality works correctly', () {
      const state1 = RouteManagementInitial();
      const state2 = RouteManagementInitial();

      expect(state1, equals(state2));
    });
  });

  group('RouteManagementLoaded', () {
    final vise = NamedDestination(
      id: 'dest1',
      label: 'Destination 1',
      coordinates: Point.xyz(20.0, 20.0, 5.0),
    );
    final plate = NamedDestination(
      id: 'dest2',
      label: 'Destination 2',
      coordinates: Point.xyz(30.0, 30.0, 5.0),
    );
    final testDestinations = [vise, plate];
    const testSettings = RouteSettings();

    test('names the destinations a route leads to', () {
      final state = RouteManagementLoaded(
        destinations: testDestinations,
        settings: testSettings,
        routedDestinationIds: {vise.routeKey},
      );

      expect(state.destinations, equals(testDestinations));
      expect(state.settings, equals(testSettings));
      expect(state.hasRouteTo(vise), isTrue);
      expect(state.hasRouteTo(plate), isFalse);
    });

    test('routes no destination unless told one', () {
      final state = RouteManagementLoaded(
        destinations: testDestinations,
        settings: testSettings,
      );

      expect(state.routedDestinationIds, isEmpty);
    });

    test('a route id tells the kinds of destination apart', () {
      const g28 = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'G28',
      );
      const g30 = MachineDestination(
        kind: MachineDestinationKind.toolChange,
        label: 'G30',
      );

      expect(vise.routeKey, vise.id);
      expect(g28.routeKey, isNot(g30.routeKey));
    });

    test('copyWith keeps what it is not given', () {
      final original = RouteManagementLoaded(
        destinations: testDestinations,
        settings: testSettings,
        routedDestinationIds: const {'dest1'},
        driveRefusal: RouteDriveRefusal.notHomed,
      );

      const newSettings = RouteSettings(traversalZ: -10.0);
      final updated = original.copyWith(settings: newSettings);

      expect(updated.settings, equals(newSettings));
      expect(updated.destinations, equals(testDestinations));
      expect(updated.routedDestinationIds, {'dest1'});
      expect(updated.driveRefusal, RouteDriveRefusal.notHomed);
      expect(original.copyWith(driveRefusal: null).driveRefusal, isNull);
    });

    test('equality covers every field', () {
      RouteManagementLoaded state({
        RouteSettings settings = testSettings,
        Set<String> routed = const {'dest1'},
        RouteDriveRefusal? refusal,
      }) => RouteManagementLoaded(
        destinations: testDestinations,
        settings: settings,
        routedDestinationIds: routed,
        driveRefusal: refusal,
      );

      expect(state(), equals(state()));
      expect(
        state(),
        isNot(state(settings: const RouteSettings(traversalZ: -10.0))),
      );
      expect(state(), isNot(state(routed: const {'dest1', 'dest2'})));
      expect(state(), isNot(state(refusal: RouteDriveRefusal.driving)));
    });
  });

  group('RouteManagementError', () {
    final testDestinations = [
      NamedDestination(
        id: 'dest1',
        label: 'Destination 1',
        coordinates: Point.xyz(20.0, 20.0, 5.0),
      ),
    ];
    const testSettings = RouteSettings();
    test('creates error state', () {
      final state = RouteManagementError(
        destinations: testDestinations,
        settings: testSettings,
      );

      expect(state.destinations, equals(testDestinations));
      expect(state.settings, equals(testSettings));
    });

    test('equality works over what the state holds', () {
      final error = RouteManagementError(
        destinations: testDestinations,
        settings: testSettings,
      );

      expect(
        error,
        equals(
          RouteManagementError(
            destinations: testDestinations,
            settings: testSettings,
          ),
        ),
      );
      expect(
        error,
        isNot(RouteManagementError(destinations: [], settings: testSettings)),
      );
    });
  });
}
