import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/controller_fact_refresh.dart';
import '../../use_cases/motion_plan_error.dart';
import '../event_journal/event_journal.dart';
import '../fixture_table_cubit.dart';
import '../jogging/jogging_bloc.dart';
import '../machine_configuration_cubit.dart';
import '../machine_coordinates_cubit.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'route_management_state.dart';

/// Cubit for managing routes from machine position to destinations
/// Provides reactive route calculation and state management
final _log = Logger('RouteManagementCubit');

class RouteManagementCubit extends Cubit<RouteManagementState> {
  final MachineCoordinatesCubit _machineCoordinatesCubit;
  final MachineConfigurationCubit _machineConfigurationCubit;
  final ProfileRepository _profileRepository;
  final EventJournal _journal;
  final FixtureTableCubit _fixtureTableCubit;
  final SystemLifecycleCubit _systemLifecycleCubit;
  final JoggingBloc _joggingBloc;
  final RouteBuilder _routeBuilder;

  /// How long a route to a controller destination waits for the
  /// controller to report where it holds the position.
  final Duration _offsetsAnswerTimeout;

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [RouteManagementState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    RouteManagementState current,
    RouteManagementState next,
  ) => switch (current) {
    RouteManagementInitial() =>
      next is RouteManagementLoaded ||
          next is RouteManagementError ||
          next is RouteManagementInitial,
    RouteManagementLoaded() =>
      next is RouteManagementLoaded ||
          next is RouteManagementError ||
          next is RouteManagementInitial,
    RouteManagementError() =>
      next is RouteManagementLoaded ||
          next is RouteManagementInitial ||
          next is RouteManagementError,
  };

  void _emitValidated(RouteManagementState nextState) {
    if (isValidTransition(state, nextState)) {
      emit(nextState);
      return;
    }
    assert(
      false,
      'Invalid RouteManagementCubit transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid RouteManagementCubit transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  StreamSubscription<MachineConfigurationState>?
  _machineConfigurationSubscription;
  StreamSubscription<MachineProfile?>? _profileSubscription;
  StreamSubscription<FixtureTableState>? _fixtureTableSubscription;
  StreamSubscription<SystemLifecycleState>? _lifecycleSubscription;
  StreamSubscription<bool>? _jogAvailabilitySubscription;

  /// The destination list [_currentDestinations] last built, with the
  /// controller destinations and the profile it was built from.
  ({
    Map<MachineDestinationKind, MachineDestination> controller,
    MachineProfile? profile,
    List<Destination> list,
  })?
  _destinations;

  /// Merged destination list: controller-sourced first (G28/G30, read from
  /// the fixture table), then the active profile's, read from the profile
  /// repository. No profile offers no profile destinations
  /// (§spec:derived-state).
  ///
  /// Both owners hold immutable values, so the list is built again only
  /// when either value is another instance, and a status report reads the
  /// held list (§spec:memoized-derivations).
  List<Destination> get _currentDestinations {
    final controller = _fixtureTableCubit.state.homePositions;
    final profile = _profileRepository.activeProfile;
    final held = _destinations;
    if (held != null &&
        identical(held.controller, controller) &&
        identical(held.profile, profile)) {
      return held.list;
    }
    final list = List<Destination>.unmodifiable([
      ...controller.values,
      ...?profile?.allDestinations(),
    ]);
    _destinations = (controller: controller, profile: profile, list: list);
    return list;
  }

  /// The inputs [_routes] was computed from.
  _RouteKey? _routesKey;

  /// Routes from the machine position to every destination, as of
  /// [_routesKey].
  Map<String, ClearanceRoute> _routes = const {};

  /// Returns the routes from the machine position to every destination,
  /// computed from the facts as their owners hold them now
  /// (§spec:memoized-derivations).
  ///
  /// The [state] names the destinations a route leads to and holds no
  /// geometry, so the scene and a drive read the routes here. The routes
  /// follow every position change, and are recomputed when the machine
  /// position, the controller destinations, the active profile or the
  /// machine configuration differs from what they were built from.
  // ignore: prefer_void_public_cubit_methods
  Map<String, ClearanceRoute> get currentRoutes {
    final key = _currentRouteKey();
    if (_routesKey != key) {
      _routes = _calculateRoutes(
        key.position,
        _currentDestinations,
        _getCurrentSettings(),
        key.configuration,
      );
      _routesKey = key;
    }

    return _routes;
  }

  _RouteKey _currentRouteKey() => _RouteKey(
    position: switch (_machineCoordinatesCubit.state) {
      MachineCoordinatesUpdated(:final machinePosition?) => Point.xyz(
        machinePosition.x,
        machinePosition.y,
        machinePosition.z,
      ),
      MachineCoordinatesUpdated() || MachineCoordinatesInitial() => null,
    },
    controllerDestinations: _fixtureTableCubit.state.homePositions,
    profile: _profileRepository.activeProfile,
    configuration: switch (_machineConfigurationCubit.state) {
      MachineConfigurationUpdated(:final configuration) => configuration,
      MachineConfigurationInitial() => null,
    },
    routeBuilder: _routeBuilder,
  );

  RouteManagementCubit({
    required MachineCoordinatesCubit machineCoordinatesCubit,
    required MachineConfigurationCubit machineConfigurationCubit,
    required ProfileRepository profileRepository,
    required FixtureTableCubit fixtureTableCubit,
    required SystemLifecycleCubit systemLifecycleCubit,
    required JoggingBloc joggingBloc,
    required RouteBuilder routeBuilder,
    required EventJournal eventJournal,
    Duration offsetsAnswerTimeout = ControllerFactRefresh.defaultAnswerTimeout,
  }) : _offsetsAnswerTimeout = offsetsAnswerTimeout,
       _machineCoordinatesCubit = machineCoordinatesCubit,
       _journal = eventJournal,
       _machineConfigurationCubit = machineConfigurationCubit,
       _profileRepository = profileRepository,
       _fixtureTableCubit = fixtureTableCubit,
       _systemLifecycleCubit = systemLifecycleCubit,
       _joggingBloc = joggingBloc,
       _routeBuilder = routeBuilder,
       super(const RouteManagementInitial()) {
    _subscribeToInputStreams();
  }

  StreamSubscription<MachineCoordinatesState>? _machineCoordinatesSubscription;

  /// The routes [routesRebuilt] last announced.
  Map<String, ClearanceRoute>? _announcedRoutes;

  late final StreamController<void> _routesRebuilt =
      StreamController<void>.broadcast(sync: true);

  /// Emits each time [currentRoutes] is built again from inputs that
  /// changed: the machine position, the controller destinations, the
  /// active profile, the configuration or the route builder.
  ///
  /// The memo is read when any input owner reports a change, and a result
  /// built again is announced. A reader that follows this stream sees each
  /// new result once, with no list of the inputs to keep.
  // ignore: prefer_void_public_cubit_methods
  Stream<void> get routesRebuilt => _routesRebuilt.stream;

  /// Announces [routes] when they were built after the last announcement.
  void _announce(Map<String, ClearanceRoute> routes) {
    if (identical(routes, _announcedRoutes)) return;
    _announcedRoutes = routes;
    _routesRebuilt.add(null);
  }

  /// Subscribe to input streams for reactive updates.
  void _subscribeToInputStreams() {
    // Subscribe to machine coordinates. A position-only change rebuilds
    // the routes and emits no state: the state holds no geometry.
    _machineCoordinatesSubscription = _machineCoordinatesCubit.stream.listen(
      (coordinatesState) {
        _followInputs();
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Coordinates transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Coordinates protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Coordinates command rejected: ${error.message}');
          default:
            _log.severe('Coordinates stream error: $error');
        }
      },
    );

    // The stream says when the active profile changed; the recompute reads
    // the profile from the repository.
    _profileSubscription = _profileRepository.activeProfileStream.listen(
      (_) => _followInputs(),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Profile stream transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Profile stream protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Profile stream command rejected: ${error.message}');
          default:
            _log.severe('Profile stream error: $error');
        }
      },
    );

    // Subscribe to fixture table for G28/G30 home positions
    _fixtureTableSubscription = _fixtureTableCubit.stream.listen(
      (_) => _followInputs(),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Fixture table transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Fixture table protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Fixture table command rejected: ${error.message}');
          default:
            _log.severe('Fixture table stream error: $error');
        }
      },
    );

    // Subscribe to machine configuration updates
    _machineConfigurationSubscription = _machineConfigurationCubit.stream
        .listen(
          _onMachineConfigurationChanged,
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Machine config transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Machine config protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Machine config command rejected: ${error.message}',
                );
              default:
                _log.severe('Machine config stream error: $error');
            }
          },
        );

    // Subscribe to lifecycle: routes clear on disconnect and appear on
    // entry to operational.
    _lifecycleSubscription = _systemLifecycleCubit.stream.listen(
      _onLifecycleChanged,
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Lifecycle transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Lifecycle protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Lifecycle command rejected: ${error.message}');
          default:
            _log.severe('Lifecycle stream error: $error');
        }
      },
    );

    // The drive rule reads the jog rule's verdict, which changes with a
    // run's phase as well as the machine state (§spec:jogging).
    _jogAvailabilitySubscription = _joggingBloc.jogAvailableChanges.listen(
      (_) => _followDriveRefusal(),
    );

    // Process initial states if available
    _followInputs();
  }

  /// Handle lifecycle phase transitions. The state follows the lifecycle
  /// level: withdrawn when the link leaves operational, and emitted again
  /// on entry.
  void _onLifecycleChanged(SystemLifecycleState _) => _followInputs();

  /// Handle machine configuration changes.
  ///
  /// Gate: all three travel limit settings ($130/$131/$132) must be present
  /// before the inputs are read again. During the connection handshake,
  /// dozens of $N=value settings arrive individually; without this gate
  /// each one would build the routes again and announce them, and the
  /// scene would redraw its routes per setting. Mirrors the axis-rate
  /// gating pattern in SceneManager.
  void _onMachineConfigurationChanged(MachineConfigurationState configState) {
    final travelsIncomplete = switch (configState) {
      MachineConfigurationUpdated(:final configuration) =>
        configuration.xMaxTravel == null ||
            configuration.yMaxTravel == null ||
            configuration.zMaxTravel == null,
      MachineConfigurationInitial() => false,
    };
    if (travelsIncomplete) return;
    _followInputs();
  }

  /// Reads every input after an owner reported a change: announces routes
  /// built again ([routesRebuilt]), and emits the state when the offered
  /// destinations, the settings, the routed destinations or the drive
  /// refusal changed.
  ///
  /// It runs on every status report, so it compares the held state with
  /// the inputs before it builds one, and a report that changes nothing
  /// the state holds builds nothing.
  void _followInputs() {
    try {
      final routes = currentRoutes;

      // No routes are offered while the session is not operational: the
      // position is not valid, and partial state during the connection
      // handshake would flicker.
      if (!_systemLifecycleCubit.state.lifecycle.isOperational) {
        if (state is! RouteManagementInitial) {
          _emitValidated(const RouteManagementInitial());
        }
        _announce(routes);
        return;
      }

      final held = state;
      // The first state waits for a machine position, so a link that has
      // reported none yet offers nothing to correct.
      if (held is! RouteManagementLoaded && _routesKey?.position == null) {
        _announce(routes);
        return;
      }

      final destinations = _currentDestinations;
      final settings = _getCurrentSettings();
      final refusal = driveRefusal;
      if (held is! RouteManagementLoaded ||
          held.driveRefusal != refusal ||
          held.settings != settings ||
          !_destinationsEqual(held.destinations, destinations) ||
          !_routesTo(held.routedDestinationIds, routes)) {
        // A destination is routed exactly while a route to it is built, so
        // a destination control arms only on a route a drive would send.
        _emitValidated(
          RouteManagementLoaded(
            destinations: destinations,
            settings: settings,
            routedDestinationIds: routes.keys.toSet(),
            driveRefusal: refusal,
          ),
        );
      }
      _announce(routes);
    } on Exception catch (error, stackTrace) {
      _log.severe('Failed to calculate routes: $error', stackTrace);

      _journal.publish(
        OperatorEvent(
          subject: const EventSubject(EventKind.routeCalculation),
          source: .routes,
          summary: 'Failed to calculate routes: $error',
        ),
      );
      _emitValidated(
        RouteManagementError(destinations: [], settings: _getCurrentSettings()),
      );
    }
  }

  /// Whether [ids] names exactly the destinations [routes] lead to.
  static bool _routesTo(Set<String> ids, Map<String, ClearanceRoute> routes) {
    if (ids.length != routes.length) return false;
    for (final key in routes.keys) {
      if (!ids.contains(key)) return false;
    }
    return true;
  }

  /// Calculate routes from machine position to destinations
  Map<String, ClearanceRoute> _calculateRoutes(
    Point? machinePosition,
    List<Destination> destinations,
    RouteSettings settings,
    MachineConfiguration? machineConfiguration,
  ) {
    final routes = <String, ClearanceRoute>{};

    if (machinePosition == null || destinations.isEmpty) {
      return routes;
    }

    // Guard against NaN coordinates — ClearanceRoute asserts valid inputs.
    if (machinePosition.x.isNaN ||
        machinePosition.y.isNaN ||
        machinePosition.z.isNaN) {
      return routes;
    }

    for (final destination in destinations) {
      final coords = destination.coordinates;
      if (coords == null) continue;

      final destId = destination.routeKey;

      try {
        // Route construction is delegated to the injected builder. The
        // default produces sharp routes.
        final route = _routeBuilder.build(
          start: machinePosition,
          end: coords,
          settings: settings,
          machineConfiguration: machineConfiguration,
        );
        routes[destId] = route;
      } on Exception catch (error) {
        _log.warning(
          'Failed to calculate route to destination '
          '${destination.label}: $error',
        );
      }
    }

    return routes;
  }

  /// Check if destination lists are equal
  bool _destinationsEqual(List<Destination> a, List<Destination> b) {
    if (a.length != b.length) return false;

    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }

    return true;
  }

  /// Get current route settings from the active MachineProfile and machine
  /// configuration.
  ///
  /// [traversalZ] derives from [WorkEnvelope.bounds] maxBounds.z when machine
  /// config is available. Falls back to 0.0 (standard Z=0 home).
  /// [clearanceFloor] = traversalZ - profile.clearanceHeightOffset.
  RouteSettings _getCurrentSettings() {
    final profile = _profileRepository.activeProfile;
    final configState = _machineConfigurationCubit.state;
    final held = _settings;
    if (held != null &&
        identical(held.profile, profile) &&
        identical(held.configuration, configState)) {
      return held.settings;
    }

    // Derive traversalZ from work envelope top surface
    final envelope = switch (configState) {
      MachineConfigurationUpdated(:final configuration) =>
        WorkEnvelope.fromConfiguration(configuration),
      MachineConfigurationInitial() => null,
    };
    final traversalZ = envelope?.bounds.maxBounds.z ?? 0.0;

    // Derive clearanceFloor from profile offset
    final offset = (profile != null && profile.clearanceHeightOffset > 0)
        ? profile.clearanceHeightOffset
        : 5.0;
    final clearanceFloor = traversalZ - offset;

    final settings = RouteSettings(
      traversalZ: traversalZ,
      clearanceFloor: clearanceFloor,
    );
    _settings = (
      profile: profile,
      configuration: configState,
      settings: settings,
    );
    return settings;
  }

  /// The settings [_getCurrentSettings] last derived, with the profile and
  /// configuration state they were derived from. Both are immutable, so a
  /// status report reads the held settings.
  ({
    MachineProfile? profile,
    MachineConfigurationState configuration,
    RouteSettings settings,
  })?
  _settings;

  /// Whether a drive is being prepared or sent.
  bool _driving = false;

  /// Why a drive is refused now, null when one may go
  /// ([RouteDrivePolicy.refuseDrive]). The loaded state carries it for the
  /// destination controls, and [drive] refuses by it.
  // ignore: prefer_void_public_cubit_methods
  RouteDriveRefusal? get driveRefusal => _refuseDrive(driving: _driving);

  RouteDriveRefusal? _refuseDrive({required bool driving}) =>
      RouteDrivePolicy.refuseDrive(
        driving: driving,
        jogAvailable: _joggingBloc.jogAvailable,
        homed: _systemLifecycleCubit.state.isHomed,
      );

  /// Shows the current [driveRefusal] in the loaded state.
  void _followDriveRefusal() {
    if (isClosed) return;
    final refusal = driveRefusal;
    if (state case final RouteManagementLoaded loaded
        when loaded.driveRefusal != refusal) {
      _emitValidated(loaded.copyWith(driveRefusal: refusal));
    }
  }

  static String _refusalMessage(RouteDriveRefusal refusal) => switch (refusal) {
    RouteDriveRefusal.driving => 'Another route is being driven.',
    RouteDriveRefusal.jogUnavailable =>
      'The machine is busy or not ready to move.',
    RouteDriveRefusal.notHomed => 'The machine is not homed.',
  };

  /// Drives to [destination] along a route built now, sent by [send].
  ///
  /// A drive is refused while [driveRefusal] names a reason: another drive
  /// is prepared or sent, the jog rule refuses motion, or the machine is
  /// not homed. The loaded state carries the same verdict
  /// ([RouteManagementLoaded.driveRefusal]), so the destination controls
  /// disable exactly when a drive would be refused. A route that cannot be
  /// built is refused with the reason.
  ///
  /// A profile destination the active profile no longer offers as given,
  /// because the profile was deleted, unset, switched, or the destination
  /// moved, is refused before anything is sent. The route is built from
  /// the profile as its repository holds it and handed to [send] in the
  /// same turn, so no profile change falls between the two. Once [send]
  /// has the route, the motion is the controller's, and the stop controls
  /// govern it.
  // ignore: prefer_void_public_cubit_methods
  Future<RouteDrive> drive(
    Destination destination,
    Future<Result<MotionPlanResult, MotionPlanError>> Function(
      ClearanceRoute route,
    )
    send,
  ) async {
    final refusal = driveRefusal;
    if (refusal != null) return RouteDriveRefused(_refusalMessage(refusal));
    _setDriving(true);
    try {
      if (destination is MachineDestination) {
        if (!await _refreshControllerDestinations()) {
          return const RouteDriveRefused(
            'The controller did not report where it holds the position.',
          );
        }
        // The wait for the controller's answer is long enough for a run to
        // start, so the rule is asked again before anything is sent.
        final afterWait = _refuseDrive(driving: false);
        if (afterWait != null) {
          return RouteDriveRefused(_refusalMessage(afterWait));
        }
      }
      if (!_isOffered(destination)) {
        return const RouteDriveRefused(
          'The active profile no longer has this destination.',
        );
      }
      final route = _routeTo(destination);
      if (route == null) {
        return const RouteDriveRefused(
          'There is no route from the current position.',
        );
      }
      final result = await send(route);
      if (result.isFailure) return RouteDriveRefused(result.error.message);

      return RouteDriveSent(result.value.commandsSent);
    } finally {
      _setDriving(false);
    }
  }

  void _setDriving(bool driving) {
    _driving = driving;
    _followDriveRefusal();
  }

  /// Returns the route from the current position to [destination], for an
  /// action about to drive it, or null when there is none.
  ///
  /// A controller destination (G28, G30) is a position the controller
  /// holds, which another client or a console line may have moved since
  /// it was last reported. The route asks the controller for it and waits
  /// for the answer, so it drives to where the controller holds it
  /// (§spec:derived-state). It returns null when the controller does not
  /// answer, and for a profile destination the active profile no longer
  /// offers as given.
  ///
  /// Tests read the route a drive would send. Production code drives
  /// through [drive], which builds and sends the route in one step.
  @visibleForTesting
  // ignore: prefer_void_public_cubit_methods
  Future<ClearanceRoute?> freshRouteTo(Destination destination) async {
    if (destination is MachineDestination &&
        !await _refreshControllerDestinations()) {
      return null;
    }
    if (!_isOffered(destination)) return null;

    return _routeTo(destination);
  }

  /// Asks the controller where it holds G28 and G30, and reports whether
  /// it answered.
  Future<bool> _refreshControllerDestinations() async {
    final fresh = await _systemLifecycleCubit.factRefresh.refreshOffsets(
      timeout: _offsetsAnswerTimeout,
    );

    return fresh && !isClosed;
  }

  /// Whether [destination] is still offered as given. A controller
  /// destination is matched by kind, because the refresh may have moved
  /// it. A profile destination matches only what its profile holds now.
  bool _isOffered(Destination destination) => switch (destination) {
    MachineDestination() => true,
    WellKnownDestination() ||
    NamedDestination() => _currentDestinations.contains(destination),
  };

  /// The route from the current position to [destination], recomputed
  /// from the facts as their owners hold them now.
  ClearanceRoute? _routeTo(Destination destination) =>
      currentRoutes[destination.routeKey];

  @override
  Future<void> close() {
    _machineCoordinatesSubscription?.cancel();
    _machineConfigurationSubscription?.cancel();
    _profileSubscription?.cancel();
    _fixtureTableSubscription?.cancel();
    _lifecycleSubscription?.cancel();
    _jogAvailabilitySubscription?.cancel();
    unawaited(_routesRebuilt.close());

    return super.close();
  }
}

/// The inputs the current routes read. Immutable values compare by
/// identity and the machine position by value (§spec:memoized-derivations).
@immutable
final class _RouteKey {
  const _RouteKey({
    required this.position,
    required this.controllerDestinations,
    required this.profile,
    required this.configuration,
    required this.routeBuilder,
  });

  final Point? position;
  final Map<MachineDestinationKind, MachineDestination> controllerDestinations;
  final MachineProfile? profile;
  final MachineConfiguration? configuration;
  final RouteBuilder routeBuilder;

  @override
  bool operator ==(Object other) =>
      other is _RouteKey &&
      other.position == position &&
      identical(other.controllerDestinations, controllerDestinations) &&
      identical(other.profile, profile) &&
      identical(other.configuration, configuration) &&
      identical(other.routeBuilder, routeBuilder);

  @override
  int get hashCode => Object.hash(
    position,
    identityHashCode(controllerDestinations),
    identityHashCode(profile),
    identityHashCode(configuration),
    identityHashCode(routeBuilder),
  );
}
