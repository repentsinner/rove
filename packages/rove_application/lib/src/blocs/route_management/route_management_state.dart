import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// Base state for route management
@immutable
sealed class RouteManagementState extends Equatable {
  const RouteManagementState();
}

/// Initial state - no routes calculated yet
final class RouteManagementInitial extends RouteManagementState {
  const RouteManagementInitial();

  @override
  List<Object> get props => [];
}

/// The destinations the routes panel offers, and what a drive to one
/// would meet.
///
/// The state holds no route geometry and no machine position
/// (§spec:route-management). It is emitted when the destinations, the
/// settings, the routed destinations or the drive refusal change, so a
/// route or a position held here would be stale by the next status
/// report. A consumer reads the geometry from
/// [RouteManagementCubit.currentRoutes] when it draws or drives.
final class RouteManagementLoaded extends RouteManagementState {
  final List<Destination> destinations;
  final RouteSettings settings;

  /// Keys ([Destination.routeKey]) of the destinations a route leads to. A route
  /// needs a start point, so a destination is routed once the machine
  /// position is known, and stays routed across a report that carries no
  /// position while it is still offered as given.
  final Set<String> routedDestinationIds;

  /// Why [RouteManagementCubit.drive] refuses a drive now, null when it
  /// would let one go. The destination controls are enabled exactly while
  /// it is null (§spec:state-management).
  final RouteDriveRefusal? driveRefusal;

  RouteManagementLoaded({
    required List<Destination> destinations,
    required this.settings,
    Set<String> routedDestinationIds = const {},
    this.driveRefusal,
  }) : destinations = List.unmodifiable(destinations),
       routedDestinationIds = Set.unmodifiable(routedDestinationIds);

  /// Whether a route leads to [destination].
  bool hasRouteTo(Destination destination) =>
      routedDestinationIds.contains(destination.routeKey);

  RouteManagementLoaded copyWith({
    List<Destination>? destinations,
    RouteSettings? settings,
    Set<String>? routedDestinationIds,
    Object? driveRefusal = _unchanged,
  }) {
    return RouteManagementLoaded(
      destinations: destinations ?? this.destinations,
      settings: settings ?? this.settings,
      routedDestinationIds: routedDestinationIds ?? this.routedDestinationIds,
      // Null is a value of the field, so an argument left out is told
      // apart from one by a marker.
      driveRefusal: identical(driveRefusal, _unchanged)
          ? this.driveRefusal
          : driveRefusal as RouteDriveRefusal?,
    );
  }

  static const Object _unchanged = Object();

  @override
  List<Object?> get props => [
    destinations,
    settings,
    routedDestinationIds,
    driveRefusal,
  ];
}

/// The outcome of [RouteManagementCubit.drive].
sealed class RouteDrive {
  const RouteDrive();
}

/// The drive was not sent. [reason] says why, in words the operator can
/// read.
final class RouteDriveRefused extends RouteDrive {
  const RouteDriveRefused(this.reason);

  final String reason;
}

/// The route's commands were sent; [commandsSent] of them.
final class RouteDriveSent extends RouteDrive {
  const RouteDriveSent(this.commandsSent);

  final int commandsSent;
}

/// The routes are unavailable: the last calculation failed. Why is an event
/// the journal holds (§spec:derived-state).
final class RouteManagementError extends RouteManagementState {
  final List<Destination> destinations;
  final RouteSettings settings;

  RouteManagementError({
    required List<Destination> destinations,
    required this.settings,
  }) : destinations = List.unmodifiable(destinations);

  @override
  List<Object?> get props => [destinations, settings];
}

// `RouteSettings` lives in `cnc_machine_domain` (re-exported via
// `rove_domain`) alongside the `RouteBuilder` service that consumes it.
