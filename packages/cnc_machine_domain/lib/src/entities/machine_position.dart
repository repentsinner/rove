import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import 'distributor_events.dart';

/// Entity representing the current position state of the machine
/// Encapsulates work coordinates, machine coordinates, and position metadata
@immutable
class MachinePosition extends Equatable {
  const MachinePosition({
    required this.workCoordinates,
    required this.machineCoordinates,
    this.isHomed = false,
    this.activeCoordinateSystem = WorkCoordinateSystem.g54,
  });

  /// Current work coordinates (relative to work coordinate system)
  final Point workCoordinates;

  /// Current machine coordinates (absolute machine position)
  final Point machineCoordinates;

  /// Whether machine has been homed
  final bool isHomed;

  /// Active work coordinate system.
  final WorkCoordinateSystem activeCoordinateSystem;

  /// Create zero position (origin)
  factory MachinePosition.zero() {
    final zeroCoords = Point.zero();

    return MachinePosition(
      workCoordinates: zeroCoords,
      machineCoordinates: zeroCoords,
    );
  }

  /// Check if position is at origin (work coordinates)
  bool get isAtWorkOrigin {
    return workCoordinates.x == 0.0 &&
        workCoordinates.y == 0.0 &&
        workCoordinates.z == 0.0;
  }

  /// Check if position is at machine origin
  bool get isAtMachineOrigin {
    return machineCoordinates.x == 0.0 &&
        machineCoordinates.y == 0.0 &&
        machineCoordinates.z == 0.0;
  }

  /// Calculate distance from work origin
  double get distanceFromWorkOrigin => workCoordinates.magnitude;

  /// Calculate distance from machine origin
  double get distanceFromMachineOrigin => machineCoordinates.magnitude;

  /// Create new position with updated work coordinates
  MachinePosition withWorkCoordinates(Point newWorkCoords) {
    return MachinePosition(
      workCoordinates: newWorkCoords,
      machineCoordinates: machineCoordinates,
      isHomed: isHomed,
      activeCoordinateSystem: activeCoordinateSystem,
    );
  }

  /// Create new position with updated machine coordinates
  MachinePosition withMachineCoordinates(Point newMachineCoords) {
    return MachinePosition(
      workCoordinates: workCoordinates,
      machineCoordinates: newMachineCoords,
      isHomed: isHomed,
      activeCoordinateSystem: activeCoordinateSystem,
    );
  }

  /// Create new position with updated homing status
  MachinePosition withHomingStatus(bool homed) {
    return MachinePosition(
      workCoordinates: workCoordinates,
      machineCoordinates: machineCoordinates,
      isHomed: homed,
      activeCoordinateSystem: activeCoordinateSystem,
    );
  }

  /// Create new position with updated coordinate system
  MachinePosition withCoordinateSystem(WorkCoordinateSystem coordinateSystem) {
    return MachinePosition(
      workCoordinates: workCoordinates,
      machineCoordinates: machineCoordinates,
      isHomed: isHomed,
      activeCoordinateSystem: coordinateSystem,
    );
  }

  @override
  List<Object> get props => [
    workCoordinates,
    machineCoordinates,
    isHomed,
    activeCoordinateSystem,
  ];

  @override
  String toString() =>
      'MachinePosition(work: $workCoordinates, machine: $machineCoordinates, homed: $isHomed, cs: ${activeCoordinateSystem.gCodeName})';
}
