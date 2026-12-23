import 'package:gcode_core/gcode_core.dart';

import '../entities/machine_configuration.dart';
import '../value_objects/route_settings.dart';

/// Domain service that constructs a [ClearanceRoute] between two points.
///
/// Stateless, pure geometry — no I/O, no subscriptions. A single
/// [build] call is self-contained.
///
/// The open edition binds [DefaultRouteBuilder], which produces sharp
/// routes and ignores [MachineConfiguration]. A pro edition can extend
/// this by binding its own builder. See SPEC §spec:route-construction-service.
abstract class RouteBuilder {
  /// Construct a clearance route from [start] to [end].
  ///
  /// [start] and [end] must be in machine coordinates (MPos).
  /// [settings] carries the traverse plane, clearance floor, and
  /// default feed rate. [machineConfiguration] is consulted by
  /// optimizing implementations; the default builder ignores it.
  ClearanceRoute build({
    required Point start,
    required Point end,
    required RouteSettings settings,
    MachineConfiguration? machineConfiguration,
  });
}

/// Default [RouteBuilder] that produces sharp clearance routes via
/// [ClearanceRoute.withClearance]. Ignores [MachineConfiguration].
class DefaultRouteBuilder implements RouteBuilder {
  const DefaultRouteBuilder();

  @override
  ClearanceRoute build({
    required Point start,
    required Point end,
    required RouteSettings settings,
    MachineConfiguration? machineConfiguration,
  }) {
    return ClearanceRoute.withClearance(start, end, settings.traversalZ);
  }
}
