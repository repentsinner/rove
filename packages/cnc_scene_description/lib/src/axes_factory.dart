/*
 * AxesFactory: the CNC preset for the world coordinate axes.
 *
 * CoordinateFrameDescriptor and CoordinateFrameFactory (tech_vis) build
 * the lines and labels. This factory holds the CNC preset and keys each
 * axis with its semantic LineCategory for theme resolution.
 */

import 'package:tech_vis/tech_vis.dart';

import 'label_text.dart';
import 'scene_layout_constants.dart';
import 'semantic_types.dart';

/// Maps a [SpatialAxis] to its semantic [LineCategory] key.
LineCategory axisCategory(SpatialAxis axis) => switch (axis) {
  SpatialAxis.x => LineCategory.xAxis,
  SpatialAxis.y => LineCategory.yAxis,
  SpatialAxis.z => LineCategory.zAxis,
};

class AxesFactory {
  /// Primitives of the coordinate axes at the machine origin.
  ///
  /// Each axis line and label carries its axis's [LineCategory] key. The
  /// labels are set in the [LabelType.axisLabel] style by [text]. Line
  /// thickness and label height default to [CncLayoutConstants] and
  /// [SceneLayoutConstants].
  static List<Primitive> createWorldAxes({
    required LabelTextResolver text,
    double? length,
    double? lineThickness,
    bool showLabels = true,
  }) {
    final frame = CoordinateFrameDescriptor(
      length: length ?? SceneLayoutConstants.axisLength,
      lineThickness:
          lineThickness ?? CncLayoutConstants.defaultAxisLineThickness,
      showLabels: showLabels,
    );

    return CoordinateFrameFactory.create(
      frame,
      keyFor: axisCategory,
      resolveText: text.forLabel(LabelType.axisLabel),
    );
  }
}
