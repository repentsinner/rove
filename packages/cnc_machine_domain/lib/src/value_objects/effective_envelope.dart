import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart' show Axis;
import 'package:meta/meta.dart';

import '../entities/machine_configuration.dart';
import 'work_envelope.dart';

/// Available WCS Z travel derived from WCO and the machine Z range.
///
/// The effective envelope describes how much Z travel is available
/// relative to the workpiece. It is computable from WCO and the machine
/// Z range alone — no absolute tool length required.
///
/// - Available Z above WCS Z=0: `machine Z max − WCO_Z`
/// - Available Z below WCS Z=0: `WCO_Z − machine Z min`
///
/// WCO encodes the combined effect of spindle-nose position, tool
/// length, and workpiece position into a single coordinate transform.
@immutable
class EffectiveEnvelope extends Equatable {
  /// Work Coordinate Offset Z component (MPos_Z − WPos_Z).
  final double wcoZ;

  /// The lowest machine Z position the soft limits allow.
  final double machineZMin;

  /// The highest machine Z position the soft limits allow.
  final double machineZMax;

  const EffectiveEnvelope._({
    required this.wcoZ,
    required this.machineZMin,
    required this.machineZMax,
  });

  /// Compute the effective envelope from WCO Z and the machine Z range
  /// the controller's settings give ([WorkEnvelope.axisRange]).
  factory EffectiveEnvelope.fromWcoAndMachineZ({
    required double wcoZ,
    required double machineZMin,
    required double machineZMax,
  }) => EffectiveEnvelope._(
    wcoZ: wcoZ,
    machineZMin: machineZMin,
    machineZMax: machineZMax,
  );

  /// Derives the effective envelope from the work offset Z and the
  /// machine configuration, or returns null when either is unknown or the
  /// configuration gives no Z range (§spec:z-axis-reference-chain).
  static EffectiveEnvelope? derive({
    required double? wcoZ,
    required MachineConfiguration? configuration,
  }) {
    if (wcoZ == null || configuration == null) return null;
    final zRange = WorkEnvelope.axisRange(configuration, Axis.z);
    if (zRange == null) return null;
    final (zMin, zMax) = zRange;
    return EffectiveEnvelope.fromWcoAndMachineZ(
      wcoZ: wcoZ,
      machineZMin: zMin,
      machineZMax: zMax,
    );
  }

  /// The machine Z travel the soft limits allow (mm).
  double get zMaxTravel => machineZMax - machineZMin;

  /// Available Z travel above WCS Z=0 (mm).
  double get availableAbove => machineZMax - wcoZ;

  /// Available Z travel below WCS Z=0 (mm).
  double get availableBelow => wcoZ - machineZMin;

  @override
  List<Object?> get props => [wcoZ, machineZMin, machineZMax];

  @override
  String toString() =>
      'EffectiveEnvelope(above: $availableAbove, below: $availableBelow)';
}
