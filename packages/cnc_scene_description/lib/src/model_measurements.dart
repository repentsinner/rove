import 'dart:math' as math;

import 'package:cnc_machine_domain/cnc_machine_domain.dart' show MachineFront;
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'label_text.dart';
import 'scene_layout_constants.dart';
import 'semantic_types.dart';

/// Radius of a ground patch, as a multiple of the half diagonal of the
/// footprint it lies under.
///
/// At twice the half diagonal the grid reaches one footprint beyond the
/// bounds on every side before it fades out, so what stands on it reads as
/// sitting on a floor.
const double modelGroundPatchScale = 2;

/// The ground plane under [bounds], in CNC machine coordinates, with the
/// id [id], or null when the bounds have no footprint.
///
/// The ground plane is a disc under the bounds' lowest face, centered on
/// its footprint. A disc fades radially, the same in every direction, so a
/// long thin footprint still sits on a round floor.
GroundPlaneElement? groundPlaneUnder(BoundingBox bounds, {required String id}) {
  final lo = bounds.minBounds;
  final hi = bounds.maxBounds;
  final halfX = (hi.x - lo.x) / 2;
  final halfY = (hi.y - lo.y) / 2;
  final radius =
      modelGroundPatchScale * math.sqrt(halfX * halfX + halfY * halfY);
  if (radius <= 0) return null;

  return cncGroundPlane(
    id: id,
    origin: vm.Vector3(lo.x + halfX, lo.y + halfY, lo.z),
    patch: CircularGroundPatch(radius: radius),
  );
}

/// A ground plane on [patch] centered on [origin], in the CNC scene's
/// convention, units and display format.
///
/// Its lines are keyed [LineCategory.groundMinor] and
/// [LineCategory.groundMajor], its labels [LineCategory.groundLabel], and
/// its fill [LineCategory.groundFill].
/// The renderer sets the labels in the [LabelType.groundLabel] style.
GroundPlaneElement cncGroundPlane({
  required String id,
  required vm.Vector3 origin,
  required GroundPatch patch,
}) => GroundPlaneElement(
  id: id,
  origin: origin,
  patch: patch,
  convention: cncConvention,
  format: cncDisplayFormat,
  worldUnits: cncWorldUnits,
  minorKey: LineCategory.groundMinor,
  majorKey: LineCategory.groundMajor,
  labelKey: LineCategory.groundLabel,
  fillKey: LineCategory.groundFill,
);

/// A dimension from [from] to [to] under [cncDrafting], read in
/// millimeters and keyed [LineCategory.dimension], its line offset toward
/// [offsetDirection].
///
/// The renderer sets the value in the [LabelType.dimensionLabel] style.
DimensionElement cncDimension({
  required String id,
  required vm.Vector3 from,
  required vm.Vector3 to,
  vm.Vector3? offsetDirection,
}) => DimensionElement(
  id: id,
  from: from,
  to: to,
  drafting: cncDrafting,
  format: cncDisplayFormat,
  worldUnits: cncWorldUnits,
  key: LineCategory.dimension,
  offsetDirection: offsetDirection,
);

/// The scene's front for an operator on this side of the machine.
extension MachineFrontAxis on MachineFront {
  /// The horizontal axis pointing from the work area toward the operator.
  SignedAxis get axis => switch (this) {
    MachineFront.positiveX => const SignedAxis(SpatialAxis.x),
    MachineFront.negativeX => const SignedAxis(SpatialAxis.x, negative: true),
    MachineFront.positiveY => const SignedAxis(SpatialAxis.y),
    MachineFront.negativeY => const SignedAxis(SpatialAxis.y, negative: true),
  };
}

/// The ground plane and dimensions that frame a model whose bounds are
/// [bounds], in CNC machine coordinates, for an operator on the [front]
/// side. Element ids start with [id].
///
/// The ground plane is [groundPlaneUnder] the bounds.
///
/// Three dimensions run along the bounds' outer edges, each offset away
/// from the box, read from where the operator stands. The operator's right
/// is up × [front]. The width runs along the front-bottom edge, from left
/// to right, offset to the front. The depth runs along the right-bottom
/// edge, front to back, offset to the right. The height runs up the
/// front-left edge, offset to the left. The front edges face the camera in
/// most views, since the default views look from the operator's side, and
/// the three values land on three sides of the box.
///
/// An axis along which the bounds have no extent gets no dimension, and
/// bounds with no footprint get no ground plane. Throws an [ArgumentError]
/// when [front] runs along the up axis.
List<SceneElement> modelMeasurements(
  BoundingBox bounds, {
  required String id,
  required SignedAxis front,
}) {
  final up = cncConvention.up;
  if (front.axis == up) {
    throw ArgumentError.value(front, 'front', 'runs along the up axis');
  }
  final lo = bounds.minBounds;
  final hi = bounds.maxBounds;
  final ground = groundPlaneUnder(bounds, id: '${id}_ground');

  final toFront = front.unitVector;
  final toRight = cncConvention.cross(up.unitVector, toFront);

  /// The bottom corner on the front or back and the right or left side.
  vm.Vector3 corner({required bool atFront, required bool atRight}) {
    final side =
        (atFront ? toFront : -toFront) + (atRight ? toRight : -toRight);
    double pick(int i) => side[i] > 0 ? hi[i] : lo[i];
    return vm.Vector3(pick(0), pick(1), lo.z);
  }

  final frontLeft = corner(atFront: true, atRight: false);
  final frontRight = corner(atFront: true, atRight: true);
  final backRight = corner(atFront: false, atRight: true);
  return [
    ?ground,
    if (frontRight != frontLeft)
      cncDimension(
        id: '${id}_width',
        from: frontLeft,
        to: frontRight,
        offsetDirection: toFront,
      ),
    if (backRight != frontRight)
      cncDimension(
        id: '${id}_depth',
        from: frontRight.clone(),
        to: backRight,
        offsetDirection: toRight,
      ),
    if (hi.z > lo.z)
      cncDimension(
        id: '${id}_height',
        from: frontLeft.clone(),
        to: vm.Vector3(frontLeft.x, frontLeft.y, hi.z),
        offsetDirection: -toRight,
      ),
  ];
}

/// The box around a loaded [model]'s [bounds], in CNC coordinates, and
/// the coplanar edge-tab label on the top face naming the model's file.
///
/// The label lies flat on the top face at its front edge, left-aligned,
/// and keeps its pixel height when viewed along the face normal. [text]
/// sets it in the [LabelType.modelLabel] style.
List<Primitive> modelAnnotations(
  ModelElement model,
  BoundingBox bounds,
  LabelTextResolver text,
) => [
  ...BoundingBoxFactory.createCube(
    bounds: bounds,
    key: model.key,
    fillOpacity: 0.0,
    edgeWidth: CncLayoutConstants.jobEnvelopeEdgeWidth,
  ),
  EnvelopeLabelFactory.createEdgeTabLabel(
    text: model.assetPath.split('/').last,
    bounds: bounds,
    edge: .front,
    alignment: .left,
    convention: cncConvention,
    resolveText: text.forLabel(LabelType.modelLabel),
    key: model.key,
  ),
];
