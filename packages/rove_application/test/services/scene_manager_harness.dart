import 'dart:math' as math;

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Builds a [SceneManager] from its input sources.
///
/// The one place the tests construct it, so they hold to its behaviour
/// and not to how its inputs are wired.
SceneManager buildSceneManager({
  required RouteManagementCubit routes,
  required MachineConfigurationCubit configuration,
  required MachineCoordinatesCubit coordinates,
  required SystemLifecycleCubit lifecycle,
  required CameraDirectorService camera,
  required GCodeProcessingService gcode,
  required ProgramExecutionBloc execution,
}) => SceneManager(
  cubitSceneContributors(
    routes: routes,
    configuration: configuration,
    coordinates: coordinates,
    lifecycle: lifecycle,
    execution: execution,
  ),
  CubitSceneSnapshots(
    coordinates: coordinates,
    routes: routes,
    lifecycle: lifecycle,
    execution: execution,
    performance: MockScenePerformanceCubit(),
  ),
  camera,
  gcode,
  const FakeLabelTextResolver(),
);

/// Sets text in a stand-in typeface whose characters are half as wide as
/// the text is tall, as the `tech_vis` reference fixtures do.
class FakeLabelTextResolver implements LabelTextResolver {
  const FakeLabelTextResolver();

  /// Width of one character as a fraction of the text height.
  static const characterAspect = 0.5;

  @override
  BillboardContent resolve(TextRequest request, LabelType type) =>
      BillboardContent(
        value: LabelText(request.text, type),
        widthPixels:
            request.text.length * characterAspect * request.heightPixels,
        heightPixels: request.heightPixels,
      );

  /// Height of one line of text set by [label], in pixels.
  static const lineHeight = 10.0;

  @override
  BillboardContent label(
    String text,
    LabelType type, {
    Iterable<String> liveTexts = const [],
  }) {
    final texts = [text, ...liveTexts].map((t) => t.split('\n'));
    final longest = texts.expand((lines) => lines).map((l) => l.length);

    return BillboardContent(
      value: LabelText(text, type, live: liveTexts.isNotEmpty),
      widthPixels: longest.reduce(math.max) * characterAspect * lineHeight,
      heightPixels:
          texts.map((lines) => lines.length).reduce(math.max) * lineHeight,
    );
  }
}

/// Kind of a scene element, as a test reads it.
enum ElementKind {
  line,
  quad,
  billboard,
  marker,
  mesh,
  shadedMesh,
  callout,
  model,
  groundPlane,
  dimension,
  programLines,
  movableSegments,
}

/// What a test reads off a scene element, across element kinds.
///
/// A field that an element kind does not carry reads null.
class ElementView {
  ElementView(this.element);

  final SceneElement element;

  Primitive? get _primitive => switch (element) {
    PrimitiveElement(:final primitive) => primitive,
    _ => null,
  };

  ElementKind get kind => switch (element) {
    PrimitiveElement(:final primitive) => switch (primitive) {
      LinePrimitive() => ElementKind.line,
      QuadPrimitive() => ElementKind.quad,
      BillboardPrimitive() => ElementKind.billboard,
      MarkerPrimitive() => ElementKind.marker,
      MeshPrimitive() => ElementKind.mesh,
    },
    ShadedMeshElement() => ElementKind.shadedMesh,
    CalloutElement() => ElementKind.callout,
    ModelElement() => ElementKind.model,
    GroundPlaneElement() => ElementKind.groundPlane,
    DimensionElement() => ElementKind.dimension,
    ProgramLinesElement() => ElementKind.programLines,
    MovableSegmentsElement() => ElementKind.movableSegments,
  };

  String get id => switch (element) {
    PrimitiveElement(:final id) => id ?? '',
    ShadedMeshElement(:final id) => id,
    CalloutElement(:final id) => id,
    ModelElement(:final id) => id,
    GroundPlaneElement(:final id) => id,
    DimensionElement(:final id) => id,
    ProgramLinesElement() => '',
    MovableSegmentsElement() => '',
  };

  /// The element's key category; a toolpath line's comes from its
  /// [ToolpathSegmentKey].
  LineCategory? get lineCategory {
    final key = switch (element) {
      PrimitiveElement(:final primitive) => primitive.key,
      ShadedMeshElement() => null,
      CalloutElement(:final key) => key,
      ModelElement(:final key) => key,
      GroundPlaneElement() => LineCategory.groundMajor,
      DimensionElement() => LineCategory.dimension,
      ProgramLinesElement() => null,
      MovableSegmentsElement(:final key) => key,
    };
    return switch (key) {
      LineCategory() => key,
      ToolpathSegmentKey(:final category) => category,
      _ => null,
    };
  }

  LabelText? get _label => switch (element) {
    PrimitiveElement(primitive: BillboardPrimitive(:final content)) =>
      content.value as LabelText?,
    CalloutElement(:final label) => label.value as LabelText?,
    _ => null,
  };

  String? get text => _label?.text;
  LabelType? get labelType => _label?.type;

  /// Pixel height a label was set at.
  double? get labelPixelSize => switch (element) {
    PrimitiveElement(primitive: BillboardPrimitive(:final content)) =>
      content.heightPixels,
    CalloutElement(:final label) => label.heightPixels,
    _ => null,
  };

  /// Marker center, model origin, callout anchor, or billboard anchor.
  vm.Vector3? get position => switch (element) {
    PrimitiveElement(:final primitive) => switch (primitive) {
      MarkerPrimitive(:final position) => position,
      BillboardPrimitive(:final anchor) => anchor,
      _ => null,
    },
    CalloutElement(:final anchor) => anchor,
    ModelElement(:final position) => position,
    GroundPlaneElement(:final origin) => origin,
    DimensionElement() || ProgramLinesElement() => null,
    MovableSegmentsElement() || ShadedMeshElement() => null,
  };

  /// Same as [position].
  vm.Vector3? get center => position;

  vm.Vector3? get startPoint => switch (_primitive) {
    LinePrimitive(:final start) => start,
    _ => null,
  };

  vm.Vector3? get endPoint => switch (_primitive) {
    LinePrimitive(:final end) => end,
    _ => null,
  };

  double? get thickness => switch (_primitive) {
    LinePrimitive(:final widthPixels) => widthPixels,
    _ => null,
  };

  double? get diameterPixels => switch (_primitive) {
    MarkerPrimitive(:final diameterPixels) => diameterPixels,
    _ => null,
  };

  double get opacity => switch (element) {
    PrimitiveElement(:final primitive) => primitive.opacity,
    CalloutElement(:final opacity) => opacity,
    MovableSegmentsElement(:final opacity) => opacity,
    ModelElement() ||
    GroundPlaneElement() ||
    DimensionElement() ||
    ProgramLinesElement() ||
    ShadedMeshElement() => 1.0,
  };

  CalloutQuadrant? get calloutQuadrant => switch (element) {
    CalloutElement(:final quadrant) => quadrant,
    _ => null,
  };

  BillboardOrientation? get orientation => switch (_primitive) {
    BillboardPrimitive(:final orientation) => orientation,
    _ => null,
  };

  TriangleMesh? get mesh => switch (element) {
    ShadedMeshElement(:final mesh) => mesh,
    _ => switch (_primitive) {
      MeshPrimitive(:final mesh) => mesh,
      MarkerPrimitive(:final mesh) => mesh,
      _ => null,
    },
  };

  String? get modelAssetPath => switch (element) {
    ModelElement(:final assetPath) => assetPath,
    _ => null,
  };
}

/// Views of scene elements, for tests.
extension SceneElementViews on Iterable<SceneElement> {
  List<ElementView> get views => [for (final e in this) ElementView(e)];
}

/// A performance cubit the scene's snapshots hold. The scene reads its
/// overrides only for a run whose time profile is known, which these
/// tests do not give, so it answers nothing.
class MockScenePerformanceCubit extends Mock
    implements MachinePerformanceCubit {}
