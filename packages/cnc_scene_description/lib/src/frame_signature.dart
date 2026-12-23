import 'package:gcode_core/gcode_core.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_description.dart';

/// The frame each axis of a toolpath position is in: X, Y and Z
/// (§spec:reference-frame-transforms).
///
/// The segments whose two ends share a signature are drawn in one
/// category, which [translation] places. A translation acts on each axis on
/// its own, so a signature that mixes frames still places its category with
/// one rigid transform.
final class FrameSignature {
  const FrameSignature(this.x, this.y, this.z);

  /// Returns the signature of where [command] ends.
  factory FrameSignature.of(GCodeParserCommand command) => FrameSignature(
    command.frameOf(Axis.x),
    command.frameOf(Axis.y),
    command.frameOf(Axis.z),
  );

  /// Returns the signature that places a point whose axes are in
  /// [frames], as a point of interest holds them: an axis [frames] does not
  /// name is in work coordinates. A point with an unknown axis takes the
  /// work signature, so it is drawn in program coordinates.
  factory FrameSignature.placing(Map<Axis, AxisFrame> frames) {
    final signature = FrameSignature(
      frames[Axis.x] ?? .work,
      frames[Axis.y] ?? .work,
      frames[Axis.z] ?? .work,
    );

    return signature.isKnown ? signature : work;
  }

  /// Every axis in work coordinates.
  static const work = FrameSignature(.work, .work, .work);

  /// Every axis in machine coordinates, named by `G53`.
  static const machine = FrameSignature(.machine, .machine, .machine);

  final AxisFrame x;
  final AxisFrame y;
  final AxisFrame z;

  List<AxisFrame> get _frames => [x, y, z];

  /// Whether no axis is at an unknown position.
  bool get isKnown => !_frames.contains(AxisFrame.unknown);

  /// Whether an axis is an offset from the start position, so a move of
  /// the start moves the category.
  bool get hasStartRelative => _frames.contains(AxisFrame.startRelative);

  /// Whether where [command] ends has this signature.
  bool matches(GCodeParserCommand command) =>
      command.frameOf(Axis.x) == x &&
      command.frameOf(Axis.y) == y &&
      command.frameOf(Axis.z) == z;

  /// Returns the translation that places this signature's category in
  /// machine space: per axis, the [workOffset] for a work axis, the [start]
  /// for a start-relative one, and zero for a machine one.
  vm.Vector3 translation({
    required vm.Vector3 workOffset,
    required vm.Vector3 start,
  }) {
    double offset(AxisFrame frame, int index) => switch (frame) {
      .work => workOffset[index],
      .startRelative => start[index],
      .machine || .unknown => 0,
    };

    return vm.Vector3(offset(x, 0), offset(y, 1), offset(z, 2));
  }

  /// The name of this signature's category. The work and machine
  /// signatures keep the toolpath's own category names; every other name
  /// spells the signature, so it stays the same across programs.
  String get categoryName {
    if (this == work) return CncSceneDescription.gcodeCategoryName;
    if (this == machine) return CncSceneDescription.gcodeMachineCategoryName;

    return '${CncSceneDescription.signatureCategoryPrefix}'
        '${_frames.map(_letter).join(',')}';
  }

  static String _letter(AxisFrame frame) => switch (frame) {
    .work => 'w',
    .startRelative => 's',
    .machine => 'm',
    .unknown => 'u',
  };

  @override
  bool operator ==(Object other) =>
      other is FrameSignature && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => 'FrameSignature(${_frames.map(_letter).join(',')})';
}
