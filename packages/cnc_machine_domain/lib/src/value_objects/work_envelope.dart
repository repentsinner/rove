import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../entities/machine_configuration.dart';

/// Work envelope representing machine soft limits and travel boundaries
///
/// Based on grblHAL's limits_set_work_envelope() logic:
/// - Represents the safe operating boundaries within the machine's physical limits
/// - Calculated as: hard limits minus homing pulloff distance
/// - This is the boundary that MACHINE POSITION (MPos) should stay within
/// - Different from work position (WPos) which is workpiece coordinates
///
/// Usage in soft limits checking:
/// - Check: Machine Position + Jog Vector vs Work Envelope
/// - NOT: Work Position vs Work Envelope (that's for different use cases)
@immutable
class WorkEnvelope extends Equatable {
  /// The distance, in millimetres, within which a position counts as on a
  /// limit. A controller reports positions in floating point, so a machine
  /// on an edge can read a rounding residue past it.
  static const double limitTolerance = 1e-9;

  /// The geometric bounding box representing machine soft limits
  final BoundingBox bounds;

  /// Safe clearance height for tool path planning (in mm)
  /// Defaults to 0.0 (typically the home/max Z position)
  final double clearanceHeight;

  // Note: Units are always mm internally as per BOUNDING_BOX.md

  const WorkEnvelope({required this.bounds, this.clearanceHeight = 0.0});

  @override
  List<Object?> get props => [bounds, clearanceHeight];

  /// Get work envelope dimensions
  vm.Vector3 get dimensions => bounds.size;

  /// Get work envelope center point
  vm.Vector3 get center => bounds.center;

  WorkEnvelope copyWith({BoundingBox? bounds, double? clearanceHeight}) {
    return WorkEnvelope(
      bounds: bounds ?? this.bounds,
      clearanceHeight: clearanceHeight ?? this.clearanceHeight,
    );
  }

  /// Check if a point is within the envelope
  bool contains(vm.Vector3 point) {
    return point.x >= bounds.minBounds.x &&
        point.x <= bounds.maxBounds.x &&
        point.y >= bounds.minBounds.y &&
        point.y <= bounds.maxBounds.y &&
        point.z >= bounds.minBounds.z &&
        point.z <= bounds.maxBounds.z;
  }

  /// Check if a movement from current position would exceed bounds
  bool wouldExceedBounds(vm.Vector3 currentPosition, vm.Vector3 movement) {
    final targetPosition = currentPosition + movement;

    return !contains(targetPosition);
  }

  @override
  String toString() =>
      'WorkEnvelope(${bounds.minBounds} to ${bounds.maxBounds}, clearance: ${clearanceHeight}mm)';

  /// Returns the MPos range the controller's soft limits allow, or null
  /// until the three axis travels (`$130`–`$132`) are known.
  ///
  /// Follows grblHAL's `limits_set_work_envelope` (`machine_limits.c`).
  /// Without force-origin (`$22` bit 3), every axis runs from -travel to
  /// 0 whichever way it homes: homing sets MPos to 0 at the top for an
  /// axis homing positive, and to -travel at the bottom for one whose
  /// `$23` bit is set. With force-origin, homing sets 0 where the axis
  /// homed, so an axis whose `$23` bit is set runs from 0 to +travel.
  /// While hard limits are on (`$21` bit 0), the pull-off (`$27`) comes
  /// off the far end, and off the homed end too without force-origin, for
  /// an axis in the homing cycle. A setting the controller has not
  /// reported counts as off.
  ///
  /// The range places machine positions only once the controller
  /// reports the machine homed (§spec:work-envelope-protection).
  static WorkEnvelope? fromConfiguration(MachineConfiguration config) {
    final x = axisRange(config, Axis.x);
    final y = axisRange(config, Axis.y);
    final z = axisRange(config, Axis.z);
    if (x == null || y == null || z == null) return null;

    final (xMin, xMax) = x;
    final (yMin, yMax) = y;
    final (zMin, zMax) = z;
    return WorkEnvelope(
      bounds: BoundingBox(
        minBounds: vm.Vector3(xMin, yMin, zMin),
        maxBounds: vm.Vector3(xMax, yMax, zMax),
      ),
    );
  }

  /// Returns the MPos range of one linear [axis], as
  /// [fromConfiguration] derives it, or null until its travel is known.
  ///
  /// grblHAL bounds only the axes its homing cycles (`$44`–`$49`) home,
  /// and leaves any other axis without a soft-limit range
  /// (`machine_limits.c`, `limits_set_homing_axes`), so such an axis has
  /// none here. A controller that reports no homing cycle, as the
  /// LinuxCNC adapter does not, counts every axis as homed by it.
  ///
  /// A range the controller reports itself
  /// ([MachineConfiguration.softLimits]) is the range, because the
  /// controller enforces exactly that range. A reported range that is not
  /// a real bound (non-finite, inverted, zero-span, or past
  /// [_maxPlausibleLimit]) leaves the axis without one, as does an axis
  /// missing from a controller that reports the others.
  static (double, double)? axisRange(MachineConfiguration config, Axis axis) {
    if (config.softLimits.isNotEmpty) {
      return switch (config.softLimits[axis]) {
        (final min, final max)
            when min.isFinite &&
                max.isFinite &&
                min < max &&
                min.abs() <= _maxPlausibleLimit &&
                max.abs() <= _maxPlausibleLimit =>
          (min, max),
        _ => null,
      };
    }
    final (travelSetting, axisBit) = switch (axis) {
      Axis.x => (config.xMaxTravel, _xAxisBit),
      Axis.y => (config.yMaxTravel, _yAxisBit),
      Axis.z => (config.zMaxTravel, _zAxisBit),
      _ => (null, 0),
    };
    if (travelSetting == null) return null;
    final cycles = [
      for (
        var setting = _firstHomingCycleSetting;
        setting <= _lastHomingCycleSetting;
        setting++
      )
        ?config.getNumeric(setting)?.toInt(),
    ];
    final cycleAxes = cycles.fold(0, (mask, cycle) => mask | cycle);
    if (cycles.isNotEmpty && cycleAxes & axisBit == 0) return null;

    final homingFlags = config.getNumeric(_homingFlagsSetting)?.toInt() ?? 0;
    final forceOrigin = homingFlags & _forceOriginBit != 0;
    final directionInvert =
        config.getNumeric(_homingDirectionInvertSetting)?.toInt() ?? 0;
    final hardLimits =
        (config.getNumeric(_hardLimitsSetting)?.toInt() ?? 0) &
            _hardLimitsEnableBit !=
        0;
    final pullOff = hardLimits ? (config.homingPullOff ?? 0.0) : 0.0;

    // grblHAL stores max_travel negated; the travel is its magnitude.
    final travel = travelSetting.abs();
    if (!forceOrigin) return (-travel + pullOff, -pullOff);
    return directionInvert & axisBit != 0
        ? (0.0, travel - pullOff)
        : (-travel + pullOff, 0.0);
  }

  /// The largest soft-limit magnitude (mm) taken as a real bound: 100 m,
  /// far past any machine a sender drives. LinuxCNC reports ±1e99 for an
  /// axis its INI leaves unbounded, and a clamp at that range clamps
  /// nothing.
  static const double _maxPlausibleLimit = 100000.0;

  static const int _firstHomingCycleSetting = 44;
  static const int _lastHomingCycleSetting = 49;
  static const int _hardLimitsSetting = 21;
  static const int _homingFlagsSetting = 22;
  static const int _homingDirectionInvertSetting = 23;
  static const int _hardLimitsEnableBit = 1;
  static const int _forceOriginBit = 8;
  static const int _xAxisBit = 1;
  static const int _yAxisBit = 2;
  static const int _zAxisBit = 4;
}
