import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tool_geometry/tool_geometry.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'callout_stack.dart';

/// A G28/G30 destination in machine coordinates, and the command that
/// names it.
typedef _HomeReturnDestination = ({vm.Vector3 position, String slotLabel});

/// A callout before stacking: its label and anchor, with the program line
/// it comes from, or null for a point that is not in the program.
typedef _CalloutEntry = ({
  String id,
  vm.Vector3 anchor,
  String label,
  LabelType type,
  LineCategory key,
  CalloutQuadrant quadrant,
  double opacity,
  int? line,
});

/// A builder's elements, and its callouts before stacking.
typedef _Annotations = ({
  List<SceneElement> elements,
  List<_CalloutEntry> callouts,
});

/// No elements and no callouts.
const _Annotations _noAnnotations = (elements: [], callouts: []);

/// Handles composition of scene elements based on configuration state.
/// Each method knows when its elements should be included and how to create them.
///
/// All methods return renderer-agnostic [SceneElement] lists in CNC
/// coordinates, the space [cncConvention] declares: machine coordinates,
/// or program coordinates where a method says so. Methods that
/// emit labels set their text through a [LabelTextResolver]. Node creation
/// is handled by the converter layer (e.g., ThermionObjectConverter).
class SceneComposer {
  /// Creates world axes when enabled by configuration
  static List<SceneElement> createWorldAxes(
    SceneConfiguration config,
    LabelTextResolver text,
  ) {
    if (!config.showAxes) return [];
    return _wrap(
      AxesFactory.createWorldAxes(text: text, length: config.axisLength),
      idPrefix: 'world_axis',
    );
  }

  /// What the loaded program's toolpath of [signature] is built from, or
  /// null when no program is loaded.
  ///
  /// The work signature's toolpath is in program coordinates, the frame
  /// the G-code is written in. The renderer places it in machine space with
  /// [programTranslation], and any other signature's with
  /// [signatureTranslation], so a work-offset change or a jog moves it
  /// without a rebuild (§spec:reference-frame-transforms). The renderer
  /// builds its lines on a background isolate (§spec:off-isolate-geometry)
  /// in [style].
  static ToolpathSource? toolpathSource(
    SceneConfiguration config, {
    required ToolpathStyle style,
    FrameSignature signature = FrameSignature.work,
  }) {
    if (!config.hasGCode) return null;

    final program = config.toolpathProgram;
    if (program == null) return null;

    return ToolpathSource(
      // The loaded program draws the work signature, so the work toolpath
      // keeps the program's identity, which a recolor checks.
      program: signature == program.signature
          ? program
          : program.withSignature(signature),
      style: style,
      violatingMotionIndices: config.violatingMotionIndices,
    );
  }

  /// The toolpath's segments with both ends named by `G53`, in machine
  /// coordinates (§spec:reference-frame-transforms), drawn in [style].
  /// [segments] sorts the loaded program's segments by frame. They depend
  /// only on the program, so a work-offset change leaves them in place.
  static List<SceneElement> createMachineFrameToolpath(
    SceneConfiguration config,
    ToolpathFrameSegments segments, {
    required ToolpathStyle style,
  }) => _frameToolpath(
    config,
    segments.machine,
    style: style,
    idPrefix: 'gcode_machine_segment',
  );

  /// The toolpath's segments whose ends are in two frames, placed in
  /// machine coordinates by the work offset and the start position and
  /// drawn in [style]. A change of either rebuilds them, as a work-offset
  /// change does the home-return travel.
  static List<SceneElement> createSpanningToolpath(
    SceneConfiguration config,
    ToolpathFrameSegments segments, {
    required ToolpathStyle style,
  }) => _frameToolpath(
    config,
    segments.spanning,
    style: style,
    idPrefix: 'gcode_span_segment',
  );

  static List<SceneElement> _frameToolpath(
    SceneConfiguration config,
    List<int> commandIndices, {
    required ToolpathStyle style,
    required String idPrefix,
  }) {
    final gcodePath = config.hasGCode ? config.gcodePath : null;
    if (gcodePath == null || commandIndices.isEmpty) return const [];

    return _wrap(
      GCodeVisualizationService.generateFrameLines(
        gcodePath,
        commandIndices,
        style: style,
        workOffset: programTranslation(config),
        startPosition: startTranslation(config),
        violatingMotionIndices: config.violatingMotionIndices,
      ),
      idPrefix: idPrefix,
    );
  }

  /// The translation that places program-coordinate geometry (the toolpath,
  /// job envelope, and points of interest) in machine space: the active
  /// work coordinate offset, or zero when none is known.
  static vm.Vector3 programTranslation(SceneConfiguration config) =>
      config.defaultWorkOffset;

  /// The start position: the run's start while a run holds it, and the
  /// machine position otherwise (§spec:pre-run-validation). Null while the
  /// machine position is unknown.
  static vm.Vector3? startPosition(SceneConfiguration config) =>
      config.runStartPosition ?? config.machinePosition;

  /// The translation that places start-relative geometry in machine space:
  /// the [startPosition], or the [programTranslation] while it is unknown,
  /// so a program loaded without a machine position is drawn from work
  /// zero.
  static vm.Vector3 startTranslation(SceneConfiguration config) =>
      startPosition(config) ?? programTranslation(config);

  /// The translation that places the toolpath of [signature] in machine
  /// space, composed per axis from the work offset and the start position.
  static vm.Vector3 signatureTranslation(
    SceneConfiguration config,
    FrameSignature signature,
  ) => signature.translation(
    workOffset: programTranslation(config),
    start: startTranslation(config),
  );

  /// The job envelope's box, in program coordinates.
  ///
  /// A program that depends on its start is placed from the start, as the
  /// bounds test places it ([placedFromStart]), so the box follows the
  /// toolpath on a jog and holds during a run. Any other program's box is
  /// its bounds.
  static BoundingBox? jobEnvelopeBounds(SceneConfiguration config) {
    final path = config.hasGCode ? config.gcodePath : null;
    if (path == null) return null;
    final start = startPosition(config);
    if (!path.dependsOnStartPosition || start == null) return path.bounds;
    final wco = programTranslation(config);
    final placed = ToolpathEnvelopeClassification.placedBounds(
      path,
      wco: Point.xyz(wco.x, wco.y, wco.z),
      start: Point.xyz(start.x, start.y, start.z),
    );

    return BoundingBox(
      minBounds: placed.minBounds - wco,
      maxBounds: placed.maxBounds - wco,
    );
  }

  /// The toolpath's bounds placed from its start, against the work envelope
  /// (§spec:pre-run-validation). Each frame's bounds are offset by its own
  /// transform and their union is compared with the envelope, in constant
  /// time, so the test runs on every machine position.
  ///
  /// The start is the run's start while a run holds it, and the machine
  /// position otherwise. Null for a program that does not depend on its
  /// start, or while the envelope or the start is unknown.
  static ToolpathEnvelopeClassification? placedFromStart(
    SceneConfiguration config,
  ) {
    final path = config.hasGCode ? config.gcodePath : null;
    final envelope = config.workEnvelope;
    final start = startPosition(config);
    if (path == null ||
        !path.dependsOnStartPosition ||
        envelope == null ||
        start == null) {
      return null;
    }
    final wco = config.defaultWorkOffset;
    return ToolpathEnvelopeClassification.placed(
      path: path,
      machineEnvelope: envelope,
      wco: Point.xyz(wco.x, wco.y, wco.z),
      start: Point.xyz(start.x, start.y, start.z),
    );
  }

  /// Creates job envelope bounding box (only when G-code is available)
  ///
  /// In program coordinates, like [toolpathSource].
  ///
  /// Color reflects WPos state: green when the machine has an active work
  /// coordinate system, muted yellow otherwise.
  static List<SceneElement> createJobEnvelope(SceneConfiguration config) {
    final bounds = jobEnvelopeBounds(config);
    if (bounds == null) return [];

    return _wrap(
      BoundingBoxFactory.createCube(
        bounds: bounds,
        key: _jobEnvelopeCategory(config),
        fillOpacity: 0.0, // Transparent for wireframe effect
        edgeWidth: CncLayoutConstants.jobEnvelopeEdgeWidth,
      ),
      idPrefix: 'toolpath_bbox',
    );
  }

  /// Creates the ground plane under the work envelope, centered on its
  /// bottom face and reaching past its corners, or none when no work
  /// envelope is configured.
  static List<SceneElement> createMachineGround(SceneConfiguration config) {
    final envelope = config.workEnvelope;
    if (envelope == null) return [];
    final ground = groundPlaneUnder(envelope.bounds, id: 'machine_ground');

    return [?ground];
  }

  /// Creates work envelope bounding box (only when work envelope is configured).
  ///
  /// When [SceneConfiguration.clearanceHeightOffset] > 0, the envelope is split
  /// into a clearance volume (blue, top) and a work volume (red, bottom).
  /// When the offset is 0 or the envelope has no room to split, a single red
  /// cube is returned (backward-compatible behavior).
  static List<SceneElement> createWorkEnvelope(SceneConfiguration config) {
    if (!config.hasWorkEnvelope) return [];

    final envelope = config.workEnvelope;
    if (envelope == null) return [];
    final offset = config.clearanceHeightOffset;

    // No split: single red cube (original behavior)
    if (offset <= 0.0) {
      return _createSingleWorkEnvelope(envelope);
    }

    // The clearance zone hangs [offset] below the envelope top, which a
    // controller's soft limits may put on either side of machine Z 0.
    final envelopeMinZ = envelope.bounds.minBounds.z;
    final envelopeMaxZ = envelope.bounds.maxBounds.z;
    final splitZ = envelopeMaxZ - offset;

    // Clamp: if splitZ is at or below the envelope bottom, the entire
    // envelope is clearance volume.

    if (splitZ <= envelopeMinZ) {
      // Entire envelope is clearance volume
      return _wrap(
        BoundingBoxFactory.createCube(
          bounds: BoundingBox(
            minBounds: envelope.bounds.minBounds,
            maxBounds: envelope.bounds.maxBounds,
          ),
          key: LineCategory.clearanceVolume,
          fillOpacity: CncLayoutConstants.clearanceVolumeOpacity,
          edgeWidth: CncLayoutConstants.clearanceVolumeEdgeWidth,
        ),
        idPrefix: 'clearance_volume',
      );
    }

    if (splitZ >= envelopeMaxZ) {
      // Split is at or above the top — entire envelope is work volume
      return _createSingleWorkEnvelope(envelope);
    }

    // Split into two cubes
    final objects = <SceneElement>[];

    // Work volume (red): bottom of envelope up to splitZ
    objects.addAll(
      _wrap(idPrefix: 'work_volume', [
        ...BoundingBoxFactory.createCube(
          bounds: BoundingBox(
            minBounds: envelope.bounds.minBounds,
            maxBounds: vm.Vector3(
              envelope.bounds.maxBounds.x,
              envelope.bounds.maxBounds.y,
              splitZ,
            ),
          ),
          key: LineCategory.workEnvelope,
          fillOpacity: CncLayoutConstants.workEnvelopeOpacity,
          edgeWidth: CncLayoutConstants.workEnvelopeEdgeWidth,
        ),
      ]),
    );

    // Clearance volume (blue): splitZ up to top of envelope
    objects.addAll(
      _wrap(idPrefix: 'clearance_volume', [
        ...BoundingBoxFactory.createCube(
          bounds: BoundingBox(
            minBounds: vm.Vector3(
              envelope.bounds.minBounds.x,
              envelope.bounds.minBounds.y,
              splitZ,
            ),
            maxBounds: envelope.bounds.maxBounds,
          ),
          key: LineCategory.clearanceVolume,
          fillOpacity: CncLayoutConstants.clearanceVolumeOpacity,
          edgeWidth: CncLayoutConstants.clearanceVolumeEdgeWidth,
        ),
      ]),
    );

    return objects;
  }

  /// Creates a single red work envelope cube (no clearance split)
  static List<SceneElement> _createSingleWorkEnvelope(WorkEnvelope envelope) {
    return _wrap(
      BoundingBoxFactory.createCube(
        bounds: BoundingBox(
          minBounds: envelope.bounds.minBounds,
          maxBounds: envelope.bounds.maxBounds,
        ),
        key: LineCategory.workEnvelope,
        fillOpacity: CncLayoutConstants.workEnvelopeOpacity,
        edgeWidth: CncLayoutConstants.workEnvelopeEdgeWidth,
      ),
      idPrefix: 'work_envelope',
    );
  }

  /// Creates effective envelope AABB when WCO-derived envelope is available.
  ///
  /// The effective envelope is WCS-anchored: its Z range spans from
  /// `−availableBelow` to `+availableAbove` in work coordinates, then
  /// translated into machine coordinates via [workCoordinateOffset].
  /// The XY range matches the machine (work) envelope.
  static List<SceneElement> createEffectiveEnvelope(SceneConfiguration config) {
    if (!config.hasEffectiveEnvelope) return [];
    if (!config.hasWorkEnvelope) return [];

    final ee = config.effectiveEnvelope!;
    final we = config.workEnvelope!;
    final wco = config.defaultWorkOffset;

    // Effective envelope in WCS: Z from −availableBelow to +availableAbove.
    // Translate to MPos by adding WCO.
    final minZ = -ee.availableBelow + wco.z;
    final maxZ = ee.availableAbove + wco.z;

    return _wrap(
      BoundingBoxFactory.createCube(
        bounds: BoundingBox(
          minBounds: vm.Vector3(
            we.bounds.minBounds.x,
            we.bounds.minBounds.y,
            minZ,
          ),
          maxBounds: vm.Vector3(
            we.bounds.maxBounds.x,
            we.bounds.maxBounds.y,
            maxZ,
          ),
        ),
        key: LineCategory.effectiveEnvelope,
        fillOpacity: CncLayoutConstants.effectiveEnvelopeOpacity,
        edgeWidth: CncLayoutConstants.effectiveEnvelopeEdgeWidth,
      ),
      idPrefix: 'effective_envelope',
    );
  }

  /// Default spindle nose outer diameter in mm.
  static const _spindleNoseDiameter = 40.0;

  /// Default spindle nose height in mm.
  static const _spindleNoseHeight = 15.0;

  /// Opacity of everything in the spindle assembly but the tool, the
  /// holder and the spindle nose: enough to show the operator the
  /// assembly, while the tool and toolpath behind it stay in view.
  static const _assemblyOpacity = 0.5;

  /// How much of its opacity the tool, its assembly and its position
  /// callout keep while status reports are overdue: faint enough to read
  /// as a last known position beside the solid tool of a live one, and
  /// plain enough to find.
  static const _overdueOpacity = 0.4;

  /// Creates machine position indicator when available.
  ///
  /// Returns the tool, keyed [LineCategory.machinePosition]; its holder,
  /// keyed [LineCategory.toolHolder]; the spindle nose, keyed
  /// [LineCategory.spindleNose]; and, when the holder's collet size is
  /// known, its collet, keyed [LineCategory.toolHolder]. All are built about the tool tip at the
  /// origin, in tool coordinates; the tool category's transform places
  /// them at MPos.
  ///
  /// The holder base sits at the tool's stickout above the tip, and the
  /// spindle nose on the holder's gauge line (§spec:z-axis-reference-chain).
  /// The holder is the catalog's default nut, drawn whole because its
  /// body wraps the spindle nose, with the collet it takes inside it.
  /// Everything but the tool draws translucent.
  ///
  /// When [spinning], the tool's fluted length is a ray-cast bound, the
  /// first element; the body above it is the tool mesh, the second; and
  /// the solid core every rotation fills is an opaque mesh, the third
  /// (§spec:tool-activity-glyphs "Spinning tool"). A tool without flutes
  /// draws still.
  ///
  /// When [overdue], every mesh draws fainter but the spinning bound and
  /// its core. Those two draw at full strength, because the core writes
  /// depth for what is behind it, and a tool last known to turn must not
  /// read as stopped.
  static List<SceneElement> createMachinePositionIndicator(
    SceneConfiguration config, {
    bool spinning = false,
    bool overdue = false,
  }) {
    if (!config.hasMachinePosition) return [];

    final strength = overdue ? _overdueOpacity : 1.0;
    final assembly = _assemblyElements(strength);
    final spun = spinning
        ? ToolMeshGenerator().generateSpinningTool(_tool)
        : null;
    if (spun == null) return assembly;
    return [
      ShadedMeshElement(
        id: 'spinning_tool_model',
        mesh: _triangleMesh(spun.bound),
        shading: SpinningToolShading(
          section: spun.section,
          sectionSlope: spun.sectionSlope,
          envelope: spun.envelope,
          fluteCount: spun.fluteCount,
          twistPerMm: spun.twistPerMm,
          twistTop: spun.twistTop,
          runoutStart: spun.runoutStart,
          runoutEnd: spun.runoutEnd,
          castHeight: spun.castHeight,
          boundRadius: spun.boundRadius,
        ),
      ),
      _meshElement(
        spun.body,
        key: LineCategory.machinePosition,
        id: 'machine_position_indicator_model',
        opacity: strength,
      ),
      // Opaque, so it writes depth before anything translucent draws, and
      // nothing behind the tool shows through its core from any side.
      _meshElement(
        spun.core,
        key: LineCategory.machinePosition,
        id: 'spinning_tool_core_model',
      ),
      ...assembly.skip(1),
    ];
  }

  static TriangleMesh _triangleMesh(ToolMesh mesh) => TriangleMesh(
    positions: mesh.positions,
    normals: mesh.normals,
    indices: mesh.indices,
  );

  /// The tool, holder, spindle nose and collet, built about the tool tip at
  /// the origin, as [createMachinePositionIndicator] returns them, each at
  /// [strength] of its own opacity.
  static List<PrimitiveElement> _assemblyElements(double strength) {
    final gen = ToolMeshGenerator();

    // Tool mesh, its tip at the origin.
    final toolDef = _tool;
    final toolMesh = gen.generateTool(toolDef);

    final holder = _holder;
    final stickout = _stickout(toolDef);
    final holderMesh = gen.generateHolder(holder, baseHeight: stickout)!;

    final noseMesh = gen.generateSpindleNose(
      outerDiameter: _noseDiameter(holder),
      height: _spindleNoseHeight,
    );

    return [
      _meshElement(
        toolMesh,
        key: LineCategory.machinePosition,
        id: 'machine_position_indicator_model',
        opacity: strength,
      ),
      _meshElement(
        holderMesh,
        key: LineCategory.toolHolder,
        id: 'tool_holder_model',
        opacity: _assemblyOpacity * strength,
      ),
      _meshElement(
        noseMesh,
        key: LineCategory.spindleNose,
        id: 'spindle_nose_model',
        opacity: _assemblyOpacity * strength,
        dz: stickout + holder.gaugeLength,
      ),
      if (holder.colletSize case final size?)
        _colletElement(size, stickout, strength),
    ];
  }

  /// The spindle nose diameter under [holder]: its nut's thread, when
  /// the holder sets it.
  static double _noseDiameter(HolderDefinition holder) =>
      holder.noseDiameter ?? _spindleNoseDiameter;

  /// The tool the assembly draws.
  static ToolDefinition get _tool => DefaultTools.definitions.first;

  /// The visible part of the holder the assembly draws.
  static HolderDefinition get _holder =>
      DefaultHolders.defaultEntry.holder.visiblePart();

  /// The lowest a rotation streak orbits, as a share of the cutting length
  /// above the tip, so the tip stays clear as it follows the toolpath.
  static const _spindleStreakToolFloor = 0.35;

  /// Gap between the assembly's outline and the rotation streaks, as a
  /// fraction of the outline's radius at the streak's height, and at least
  /// [_minSpindleArcClearance] mm.
  static const _spindleArcClearanceFraction = 0.1;
  static const _minSpindleArcClearance = 0.5;

  /// The most a streak's gap may widen beyond the clearance, as a multiple
  /// of the clearance, so streaks at one height do not share one circle.
  static const _spindleStreakRadiusSpread = 1.0;

  /// The sweep of the longest streak, in radians: a quarter turn.
  static const _maxSpindleArcSweep = math.pi / 2;

  /// The sweep of one straight piece of a streak, in radians.
  static const _spindleArcStep = math.pi / 24;

  /// Opacity of a streak's tail relative to its head.
  static const _spindleArcTailOpacity = 0.1;

  /// Opacity steps the streaks quantize to, so the renderer packs them
  /// into a few line batches.
  static const _spindleArcOpacitySteps = 10;

  /// The outline of everything the assembly draws, measured from its
  /// meshes: the tool, the holder, the collet and the spindle nose, and any
  /// part a holder adds.
  static final TurnedProfile _assemblyProfile = TurnedProfile.of([
    for (final element in _assemblyElements(1))
      if (element.primitive case MeshPrimitive(:final mesh))
        (positions: mesh.positions, indices: mesh.indices),
  ]);

  /// The heights above the tool tip the rotation streaks orbit between:
  /// from partway up the cutting length, leaving the tip clear, to the top
  /// of the highest part the assembly draws (§spec:tool-activity-glyphs).
  static ({double low, double high}) get spindleStreakSpan => (
    low: _tool.fluteLength * _spindleStreakToolFloor,
    high: _assemblyProfile.high,
  );

  /// The radius of the assembly's outline at [z] above the tool tip: the
  /// farthest any part it draws reaches from the axis there.
  static double spindleOutlineRadiusAt(double z) =>
      _assemblyProfile.radiusAt(z);

  /// The radius a rotation streak orbits at [z]: the outline's radius
  /// there, the clearance beyond it, and a [spread] from 0 to 1 of the
  /// extra gap a streak may take.
  static double spindleStreakRadiusAt(double z, {double spread = 0}) {
    final outline = spindleOutlineRadiusAt(z);
    final clearance = math.max(
      outline * _spindleArcClearanceFraction,
      _minSpindleArcClearance,
    );
    return outline +
        clearance * (1 + _spindleStreakRadiusSpread * spread.clamp(0.0, 1.0));
  }

  /// Returns one rotation streak at [radius], [sweep] long as a share of
  /// the longest, its head at [opacity] of the translucency the holder
  /// draws at, so the streaks read as part of the assembly
  /// (§spec:tool-activity-glyphs).
  ///
  /// The streak is built in tool coordinates at height zero, its head on
  /// the X axis. Its category's transform lifts it into
  /// [spindleStreakSpan] and turns it about the tool axis. It tapers from
  /// its head to a tail that trails a [clockwise] rotation, seen from
  /// above. A caller takes [radius] from [spindleStreakRadiusAt], outside
  /// the outline at the streak's height, so no streak covers the tool's
  /// extent.
  static List<SceneElement> createSpindleStreak({
    required double radius,
    required double sweep,
    required double opacity,
    required bool clockwise,
  }) {
    final angle = _maxSpindleArcSweep * sweep.clamp(0.0, 1.0);
    final pieces = math.max(1, (angle / _spindleArcStep).ceil());
    // The tail trails the rotation: behind the head, against its sense.
    final trail = clockwise ? 1.0 : -1.0;

    vm.Vector3 at(double piece) => vm.Vector3(
      radius * math.cos(trail * angle * piece / pieces),
      radius * math.sin(trail * angle * piece / pieces),
      0,
    );

    return [
      for (var piece = 0; piece < pieces; piece++)
        PrimitiveElement(
          LinePrimitive(
            start: at(piece.toDouble()),
            end: at(piece + 1.0),
            widthPixels: CncLayoutConstants.spindleArcThickness,
            key: LineCategory.spindleArc,
            opacity: _quantizedOpacity(
              _assemblyOpacity *
                  opacity *
                  (1 - (1 - _spindleArcTailOpacity) * piece / pieces),
            ),
          ),
          id: 'spindle_streak_$piece',
        ),
    ];
  }

  /// [opacity] rounded to one of the arcs' opacity steps.
  static double _quantizedOpacity(double opacity) =>
      (opacity * _spindleArcOpacitySteps).round() / _spindleArcOpacitySteps;

  /// The ER [size] collet in a holder whose base sits [stickout] above the
  /// tool tip, its face recessed into the nut's front bore.
  ///
  /// The collet is interior detail: it shows where the shank is gripped,
  /// and leaves the holder's outline and gauge line as they are.
  static PrimitiveElement _colletElement(
    int size,
    double stickout,
    double strength,
  ) {
    final collet = ErCollet.forSize(size);
    final mesh = ToolMeshGenerator().generateHolder(
      collet.shape,
      baseHeight: stickout + collet.recess,
    )!;
    return _meshElement(
      mesh,
      key: LineCategory.toolHolder,
      id: 'collet_model',
      opacity: _assemblyOpacity * strength,
    );
  }

  /// The tool's length below its holder base: the tool library's `LB`, or
  /// when it has none, enough to clear the flutes and their runout of half
  /// a diameter, plus a gap of another half diameter so plain shank shows
  /// between the flutes and the nut.
  static double _stickout(ToolDefinition tool) =>
      tool.lengthBelowHolder ?? tool.fluteLength + tool.diameter;

  /// [mesh] as a scene element keyed [key] at [opacity], moved [dz]
  /// along Z.
  static PrimitiveElement _meshElement(
    ToolMesh mesh, {
    required LineCategory key,
    required String id,
    double dz = 0,
    double opacity = 1.0,
  }) => PrimitiveElement(
    MeshPrimitive(
      mesh: TriangleMesh(
        positions: dz == 0 ? mesh.positions : _translatedZ(mesh.positions, dz),
        normals: mesh.normals,
        indices: mesh.indices,
      ),
      key: key,
      opacity: opacity,
    ),
    id: id,
  );

  /// Interleaved XYZ [positions] moved [dz] along Z.
  static Float32List _translatedZ(Float32List positions, double dz) {
    final moved = Float32List.fromList(positions);
    for (var i = 2; i < moved.length; i += 3) {
      moved[i] += dz;
    }
    return moved;
  }

  /// Creates a callout for the current machine position, for the tool
  /// category.
  ///
  /// Displays the coordinates [machinePositionCalloutText] formats as a
  /// viewer-facing label, connected to the tool tip by a leader line. The
  /// callout is anchored at the origin, in tool coordinates, so the tool
  /// category's transform moves it with the tool. Later reports redraw its
  /// text in place through the renderer's callout text update. When
  /// [overdue], it draws as faint as the tool.
  static List<SceneElement> createMachinePositionCallout(
    SceneConfiguration config,
    LabelTextResolver text, {
    String? wcsLabel,
    bool overdue = false,
  }) {
    final mPos = config.machinePosition;
    if (mPos == null) return [];

    final wco = config.workCoordinateOffset;
    final label = machinePositionCalloutText(
      mPos,
      workPosition: wco == null ? null : mPos - wco,
      wcsLabel: wcsLabel,
    );

    return [
      CalloutElement(
        id: machinePositionCalloutId,
        anchor: vm.Vector3.zero(),
        label: text.label(label, LabelType.calloutLabel),
        key: LineCategory.machinePosition,
        chromeKey: LineCategory.machinePositionCallout,
        leaderStyle: CncLayoutConstants.calloutLeaderStyle,
        opacity: overdue ? _overdueOpacity : 1.0,
      ),
    ];
  }

  /// Returns the machine position callout's text for [machinePosition].
  ///
  /// The DRO's rows ([PositionReadout]): the work position, tagged with
  /// [wcsLabel] when known, over the machine position. Without a
  /// [workPosition], the machine position alone.
  ///
  /// The callout leaves out the DRO's axis legend to stay compact; its
  /// columns are the DRO's, so a reader carries the axes over.
  static String machinePositionCalloutText(
    vm.Vector3 machinePosition, {
    vm.Vector3? workPosition,
    String? wcsLabel,
  }) {
    String row(String label, vm.Vector3 position) =>
        PositionReadout.row(label, position.x, position.y, position.z);

    return [
      if (workPosition != null)
        row(PositionReadout.workLabel(wcsLabel), workPosition),
      row(PositionReadout.machineLabel, machinePosition),
    ].join('\n');
  }

  /// Id of the machine position callout, whose text the renderer redraws
  /// in place.
  static const machinePositionCalloutId = 'machine_position_callout';

  /// Creates the route lines of [segments] as movable segments, drawn at
  /// the dimmed route opacity when [dimmed]. Each is named
  /// `route_<destination>_seg_<slot>`.
  ///
  /// The renderer places each segment separately, so a move of the machine
  /// position updates their endpoints in place, and a change of jog
  /// availability updates their opacity in place.
  static MovableSegmentsElement routeSegments(
    List<RouteSegmentData> segments, {
    required bool dimmed,
  }) => MovableSegmentsElement(
    segments: [
      for (final segment in segments)
        MovableSegment(
          id: 'route_${segment.destinationId}_seg_${segment.segmentIndex}',
          start: segment.start,
          end: segment.end,
        ),
    ],
    key: LineCategory.routeSegment,
    opacity: CncLayoutConstants.routeOpacity(dimmed: dimmed),
  );

  /// Creates a marker and a name callout for each of [destinations].
  ///
  /// Markers take the `tech_vis` default diameter in screen pixels.
  ///
  /// Route lines are [routeSegments], which the renderer places one by one
  /// each frame. Each destination emits a marker plus a callout with its
  /// name.
  ///
  /// When [SceneConfiguration.routesDimmed] is true, markers and labels
  /// render at reduced opacity to indicate routes are not actionable.
  static List<SceneElement> createRoutePaths(
    SceneConfiguration config,
    LabelTextResolver text, {
    required List<Destination> destinations,
  }) {
    if (destinations.isEmpty) return const [];
    if (!config.hasMachinePosition) return const [];

    final opacity = CncLayoutConstants.routeOpacity(
      dimmed: config.routesDimmed,
    );
    final elements = <SceneElement>[];
    final callouts = <_CalloutEntry>[];
    for (final destination in destinations) {
      final coords = destination.coordinates;
      if (coords == null) continue;

      final destId = destination.routeKey;
      const category = LineCategory.destinationFavorite;
      final pos = vm.Vector3(coords.x, coords.y, coords.z);

      elements.add(
        PrimitiveElement(
          MarkerFactory.create(
            position: pos,
            convention: cncConvention,
            key: category,
            opacity: opacity,
          ),
          id: 'destination_sphere_$destId',
        ),
      );

      callouts.add((
        id: 'destination_callout_$destId',
        anchor: pos,
        label: destination.label,
        type: LabelType.destinationLabel,
        key: category,
        quadrant: CalloutQuadrant.topRight,
        opacity: opacity,
        line: null,
      ));
    }

    return [...elements, ..._stackedCallouts(callouts, text)];
  }

  /// Creates a work origin marker at the active WCS origin position.
  ///
  /// [wcoPosition] is the work coordinate offset in machine coordinates —
  /// the WCS origin expressed in MPos. [wcsLabel] is the display label
  /// (e.g., "G54" or a user-defined fixture name).
  static List<SceneElement> createWorkOriginMarker({
    required vm.Vector3 wcoPosition,
    required String wcsLabel,
    required LabelTextResolver text,
  }) {
    return [
      PrimitiveElement(
        MarkerFactory.create(
          position: wcoPosition,
          convention: cncConvention,
          key: LineCategory.workOriginActive,
        ),
        id: 'work_origin_active',
      ),
      _destinationCallout(
        id: 'work_origin_callout',
        anchor: wcoPosition,
        label: wcsLabel,
        type: LabelType.destinationLabel,
        key: LineCategory.workOriginActive,
        quadrant: CalloutQuadrant.topLeft,
        text: text,
      ),
    ];
  }

  /// A callout in the destination leader style, labelled [label] in the
  /// style of [type]. A callout with [liveTexts] redraws in place to any
  /// of them.
  static CalloutElement _destinationCallout({
    required String id,
    required vm.Vector3 anchor,
    required String label,
    required LabelType type,
    required LineCategory key,
    required CalloutQuadrant quadrant,
    required LabelTextResolver text,
    double opacity = 1.0,
    Iterable<String> liveTexts = const [],
  }) => CalloutElement(
    id: id,
    anchor: anchor,
    label: text.label(label, type, liveTexts: liveTexts),
    key: key,
    chromeKey: LineCategory.destinationCallout,
    quadrant: quadrant,
    leaderStyle: CncLayoutConstants.destinationLeaderStyle,
    opacity: opacity,
  );

  /// One callout for each point among [callouts], listing every entry at
  /// that point (§spec:coincident-callouts).
  ///
  /// A point is the anchors that display the same coordinates. A stack
  /// takes the identity, style and placement of its first entry.
  static Iterable<CalloutElement> _stackedCallouts(
    List<_CalloutEntry> callouts,
    LabelTextResolver text,
  ) sync* {
    for (final entries in _coincident(callouts)) {
      final first = entries.first;
      final texts = _stackOf(entries).texts;
      yield _destinationCallout(
        id: first.id,
        anchor: first.anchor,
        label: texts.first,
        liveTexts: texts.skip(1),
        type: first.type,
        key: first.key,
        quadrant: first.quadrant,
        text: text,
        opacity: first.opacity,
      );
    }
  }

  /// The stack of [entries] at one point, drawn by its first entry's
  /// callout.
  static CalloutStack _stackOf(List<_CalloutEntry> entries) => CalloutStack(
    id: entries.first.id,
    fixed: [
      for (final entry in entries)
        if (entry.line == null) entry.label,
    ],
    program: _inLineOrder(entries),
  );

  /// The callout stacks whose text follows the execution cursor, among
  /// the program's points of interest and its home-return travel to
  /// [destinations] (§spec:coincident-callouts).
  ///
  /// They are the stacks the categories composed from [config] draw, so
  /// the scene can redraw their text as the cursor moves.
  static List<CalloutStack> liveCalloutStacks(
    SceneConfiguration config, {
    required List<Destination> destinations,
  }) {
    final pois = config.gcodePath?.pointsOfInterest ?? const [];
    final signatures = {
      for (final poi in pois) ...[
        FrameSignature.placing(poi.frames),
        if (poi.type == .homeReturn)
          FrameSignature.placing(poi.intermediateFrames),
      ],
    };
    final groups = [
      for (final signature in signatures)
        _pointsOfInterestOf(config, signature).callouts,
      _homeReturnTravelOf(config, destinations).callouts,
    ];

    return [
      for (final callouts in groups)
        for (final entries in _coincident(callouts))
          if (_stackOf(entries) case final stack when stack.isLive) stack,
    ];
  }

  /// [callouts] grouped by the point they label, each group and its
  /// entries in the order listed.
  static List<List<_CalloutEntry>> _coincident(List<_CalloutEntry> callouts) {
    final stacks = <List<_CalloutEntry>>[];
    for (final entry in callouts) {
      final stack = stacks
          .where((s) => _sameDisplayedPoint(s.first.anchor, entry.anchor))
          .firstOrNull;
      if (stack == null) {
        stacks.add([entry]);
      } else {
        stack.add(entry);
      }
    }

    return stacks;
  }

  /// Least difference in a coordinate that the coordinate display shows.
  static final _displayResolution = math
      .pow(10, -CncLayoutConstants.coordinatePrecision)
      .toDouble();

  /// Whether [a] and [b] differ on every axis by less than the coordinate
  /// display shows, so the operator reads them as one point.
  static bool _sameDisplayedPoint(vm.Vector3 a, vm.Vector3 b) {
    final d = a - b;

    return d.x.abs() < _displayResolution &&
        d.y.abs() < _displayResolution &&
        d.z.abs() < _displayResolution;
  }

  /// [stack]'s program entries in program-line order, ties
  /// in the order listed.
  static List<({int line, String label})> _inLineOrder(
    List<_CalloutEntry> stack,
  ) {
    final program =
        [
          for (final (i, entry) in stack.indexed)
            if (entry.line case final line?)
              (line: line, index: i, entry: entry),
        ]..sort((a, b) {
          final byLine = a.line.compareTo(b.line);
          return byLine != 0 ? byLine : a.index.compareTo(b.index);
        });

    return [for (final p in program) (line: p.line, label: p.entry.label)];
  }

  /// A marker with [id] at [position] keyed [key], [diameterPixels] across
  /// on screen.
  static PrimitiveElement _marker(
    String id,
    vm.Vector3 position,
    LineCategory key,
    double diameterPixels,
  ) => PrimitiveElement(
    MarkerFactory.create(
      position: position,
      convention: cncConvention,
      key: key,
      diameterPixels: diameterPixels,
    ),
    id: id,
  );

  /// Creates a label for the work (machine) envelope showing the machine name.
  ///
  /// The label appears as a colored tab on the front-left edge of the bottom
  /// face (the top face is reserved for the rapid-move safety zone).
  /// Returns empty when there is no work envelope or no machine name.
  ///
  /// Uses the line category for the label background so the infrastructure
  /// resolves the color via the theme.
  static List<SceneElement> createWorkEnvelopeLabel(
    SceneConfiguration config,
    LabelTextResolver text,
  ) {
    if (!config.hasWorkEnvelope || !config.hasMachineName) return [];

    final workEnvelope = config.workEnvelope;
    if (workEnvelope == null) return [];

    final bounds = workEnvelope.bounds;
    final bottomFaceBounds = BoundingBox(
      minBounds: bounds.minBounds,
      maxBounds: vm.Vector3(
        bounds.maxBounds.x,
        bounds.maxBounds.y,
        bounds.minBounds.z,
      ),
    );

    return [
      PrimitiveElement(
        EnvelopeLabelFactory.createEdgeTabLabel(
          text: config.machineName ?? '',
          bounds: bottomFaceBounds,
          edge: .front,
          alignment: .left,
          convention: cncConvention,
          resolveText: text.forLabel(LabelType.envelopeLabel),
          key: LineCategory.workEnvelope,
        ),
        id: 'work_envelope_label',
      ),
    ];
  }

  /// Creates a label for the job envelope showing the loaded filename.
  ///
  /// The label appears as a colored tab on the front-left edge of the top
  /// face, visually distinct from the work envelope label. In program
  /// coordinates, like [createJobEnvelope]. Color reflects WPos state.
  static List<SceneElement> createJobEnvelopeLabel(
    SceneConfiguration config,
    LabelTextResolver text,
  ) {
    if (!config.hasGCode) return [];

    final name = config.jobFileName ?? config.jobEnvelope?.jobName ?? 'Job';
    final overage = _overageText(placedFromStart(config));
    final labelText = overage.isEmpty ? name : '$name  $overage';

    final bounds = jobEnvelopeBounds(config);
    if (bounds == null) return [];

    return [
      PrimitiveElement(
        EnvelopeLabelFactory.createEdgeTabLabel(
          text: labelText,
          bounds: bounds,
          edge: .front,
          alignment: .left,
          convention: cncConvention,
          resolveText: text.forLabel(LabelType.envelopeLabel),
          key: _jobEnvelopeCategory(config),
        ),
        id: 'job_envelope_label',
      ),
    ];
  }

  /// Creates point-of-interest markers from parsed G-code non-motion events.
  ///
  /// Each POI (M0/M1 pause, M6 tool change, G28/G30 home return) emits a
  /// marker and a callout where the event occurs in the program, in program
  /// coordinates like [toolpathSource]. Markers use POI-specific
  /// [LineCategory] keys for theme differentiation. None depends on the
  /// machine's destinations. The travel of a home return does, and leaves
  /// the program frame; see [createHomeReturnTravel].
  ///
  /// Only the points whose position has [signature] are emitted, so each
  /// point sits in the category of its signature and moves with it
  /// (§spec:reference-frame-transforms).
  static List<SceneElement> createPointsOfInterest(
    SceneConfiguration config,
    LabelTextResolver text, {
    FrameSignature signature = FrameSignature.work,
  }) {
    final (:elements, :callouts) = _pointsOfInterestOf(config, signature);

    return [...elements, ..._stackedCallouts(callouts, text)];
  }

  /// The markers and the callouts, before stacking, of the points of
  /// interest whose position has [signature].
  static _Annotations _pointsOfInterestOf(
    SceneConfiguration config,
    FrameSignature signature,
  ) {
    if (!config.hasGCode) return _noAnnotations;

    final gcodePath = config.gcodePath;
    if (gcodePath == null) return _noAnnotations;

    final pois = gcodePath.pointsOfInterest;
    if (pois.isEmpty) return _noAnnotations;

    final elements = <SceneElement>[];
    final callouts = <_CalloutEntry>[];

    for (var i = 0; i < pois.length; i++) {
      final poi = pois[i];
      final category = _poiCategory(poi.type);
      final pos = vm.Vector3(poi.position.x, poi.position.y, poi.position.z);
      final idSuffix = _poiIdSuffix(i, poi);

      // G28/G30: emit the intermediate marker.
      if (poi.type == .homeReturn &&
          FrameSignature.placing(poi.intermediateFrames) == signature) {
        _addHomeReturnIntermediate(elements, callouts, poi, idSuffix, category);
      }
      if (FrameSignature.placing(poi.frames) != signature) continue;

      elements.add(
        _marker(
          'poi_marker_${poi.type.name}_$idSuffix',
          pos,
          category,
          CncLayoutConstants.poiMarkerDiameterPixels,
        ),
      );
      callouts.add(
        _poiCallout(
          'poi_callout_${poi.type.name}_$idSuffix',
          pos,
          _poiLabel(poi),
          poi,
          category,
        ),
      );
    }

    return (elements: elements, callouts: callouts);
  }

  /// The callout of [poi] with [id] at [anchor], labelled [label].
  static _CalloutEntry _poiCallout(
    String id,
    vm.Vector3 anchor,
    String label,
    PointOfInterest poi,
    LineCategory key,
  ) => (
    id: id,
    anchor: anchor,
    label: label,
    type: LabelType.poiLabel,
    key: key,
    quadrant: CalloutQuadrant.topLeft,
    opacity: 1.0,
    line: poi.lineIndex,
  );

  /// Creates the travel of each G28/G30 home return whose destination
  /// resolves, in machine coordinates: the rapids through the intermediate
  /// point to the destination, and the destination marker and callout.
  ///
  /// The destination comes from the controller in machine coordinates, so
  /// it stays put when the work offset changes, while the points the travel
  /// leaves from are in the program and move with the work offset. The
  /// travel spans both frames and depends on the destinations, so it is
  /// rebuilt when either changes, at most two lines per home return.
  static List<SceneElement> createHomeReturnTravel(
    SceneConfiguration config,
    LabelTextResolver text, {
    required List<Destination> destinations,
  }) {
    final (:elements, :callouts) = _homeReturnTravelOf(config, destinations);

    return [...elements, ..._stackedCallouts(callouts, text)];
  }

  /// The travel and destination markers, and the callouts before stacking,
  /// of each home return whose destination resolves among [destinations].
  static _Annotations _homeReturnTravelOf(
    SceneConfiguration config,
    List<Destination> destinations,
  ) {
    if (!config.hasGCode) return _noAnnotations;

    final gcodePath = config.gcodePath;
    if (gcodePath == null) return _noAnnotations;

    vm.Vector3 placed(Point point, Map<Axis, AxisFrame> frames) =>
        vm.Vector3(point.x, point.y, point.z) +
        signatureTranslation(config, FrameSignature.placing(frames));
    final elements = <SceneElement>[];
    final callouts = <_CalloutEntry>[];
    final pois = gcodePath.pointsOfInterest;
    for (var i = 0; i < pois.length; i++) {
      final poi = pois[i];
      if (poi.type != .homeReturn) continue;
      final destination = _homeReturnDestination(poi, destinations);
      if (destination == null) continue;
      _addHomeReturnDestination(
        elements,
        callouts,
        poi,
        _poiIdSuffix(i, poi),
        placed,
        _poiCategory(poi.type),
        destination,
      );
    }

    return (elements: elements, callouts: callouts);
  }

  /// Map [PointOfInterestType] to its semantic [LineCategory].
  static LineCategory _poiCategory(PointOfInterestType type) {
    return switch (type) {
      .toolChange => .poiToolChange,
      .pause || .optionalPause => .poiPause,
      .homeReturn => .poiHomeReturn,
    };
  }

  /// The part of a POI's element IDs that tells it from other POIs: its
  /// position in the program's POI list and its source line.
  static String _poiIdSuffix(int index, PointOfInterest poi) =>
      '${index}_L${poi.lineIndex}';

  /// Build a short display label for a POI marker callout.
  static String _poiLabel(PointOfInterest poi) {
    final lineRef = 'L${poi.lineIndex}';
    return switch (poi.type) {
      .toolChange => 'Tool Change ($lineRef)',
      .pause => 'Pause ($lineRef)',
      .optionalPause => 'Optional Stop ($lineRef)',
      .homeReturn => 'Home Return ($lineRef)',
    };
  }

  /// Emit the intermediate point of a G28/G30 home return, in program
  /// coordinates: its marker and callout.
  ///
  /// G28/G30 execute a two-phase rapid move:
  /// 1. Current position → intermediate point (from G-code axis words)
  /// 2. Intermediate point → EEPROM destination (from the controller)
  ///
  /// The intermediate point lies in the program. The travel through it
  /// comes from [createHomeReturnTravel].
  static void _addHomeReturnIntermediate(
    List<SceneElement> elements,
    List<_CalloutEntry> callouts,
    PointOfInterest poi,
    String idSuffix,
    LineCategory category,
  ) {
    final intermediate = poi.intermediatePoint;
    if (intermediate == null) return;

    final iPos = vm.Vector3(intermediate.x, intermediate.y, intermediate.z);
    elements.add(
      _marker(
        'poi_intermediate_homeReturn_$idSuffix',
        iPos,
        category,
        CncLayoutConstants.poiWaypointMarkerDiameterPixels,
      ),
    );
    callouts.add(
      _poiCallout(
        'poi_intermediate_callout_homeReturn_$idSuffix',
        iPos,
        'Intermediate (L${poi.lineIndex})',
        poi,
        category,
      ),
    );
  }

  /// The G28/G30 destination for [poi] in machine coordinates, resolved
  /// from the machine destinations among [destinations], or null.
  static _HomeReturnDestination? _homeReturnDestination(
    PointOfInterest poi,
    List<Destination> destinations,
  ) {
    final cmd = poi.homeReturnCommand;
    if (cmd == null) return null;

    final targetKind = cmd == HomeReturnCommand.g28
        ? MachineDestinationKind.machineHome
        : MachineDestinationKind.toolChange;
    final destination = destinations
        .whereType<MachineDestination>()
        .where((d) => d.kind == targetKind)
        .firstOrNull;
    final coords = destination?.coordinates;
    if (coords == null) return null;

    return (
      position: vm.Vector3(coords.x, coords.y, coords.z),
      slotLabel: cmd == HomeReturnCommand.g28 ? 'G28' : 'G30',
    );
  }

  /// Emit the travel of a G28/G30 home return in machine coordinates: the
  /// destination marker and callout, and the rapids from the program
  /// ([placed] into machine space by each point's frames) to the
  /// destination. Travel
  /// segments use [LineCategory.rapidMove] so the visualizer renders them
  /// identically to G0 rapids.
  static void _addHomeReturnDestination(
    List<SceneElement> elements,
    List<_CalloutEntry> callouts,
    PointOfInterest poi,
    String idSuffix,
    vm.Vector3 Function(Point point, Map<Axis, AxisFrame> frames) placed,
    LineCategory category,
    _HomeReturnDestination destination,
  ) {
    final dPos = destination.position;
    final current = placed(poi.position, poi.frames);
    final intermediate = poi.intermediatePoint;
    final placedIntermediate = intermediate == null
        ? null
        : placed(intermediate, poi.intermediateFrames);
    if (placedIntermediate != null) {
      // Phase 1: current → intermediate
      elements.add(_travel('phase1', idSuffix, current, placedIntermediate));
    }

    // Phase 2 leaves from the intermediate point, or from the current
    // position when the G28/G30 names none.
    final from = placedIntermediate ?? current;
    elements
      ..add(
        _marker(
          'poi_destination_homeReturn_$idSuffix',
          dPos,
          category,
          CncLayoutConstants.poiWaypointMarkerDiameterPixels,
        ),
      )
      ..add(_travel('phase2', idSuffix, from, dPos));
    callouts.add(
      _poiCallout(
        'poi_destination_callout_homeReturn_$idSuffix',
        dPos,
        '${destination.slotLabel} Dest (L${poi.lineIndex})',
        poi,
        category,
      ),
    );
  }

  /// A home-return rapid for [phase] from [from] to [to], drawn like a G0.
  static PrimitiveElement _travel(
    String phase,
    String idSuffix,
    vm.Vector3 from,
    vm.Vector3 to,
  ) => PrimitiveElement(
    LinePrimitive(
      start: from,
      end: to,
      widthPixels: CncLayoutConstants.defaultRapidMoveThickness,
      key: LineCategory.rapidMove,
    ),
    id: 'poi_travel_${phase}_homeReturn_$idSuffix',
  );

  /// Creates default background model when no G-code file is loaded.
  ///
  /// The bonsai model serves as the idle placeholder while no machine is
  /// operational and no G-code is loaded. A connected machine has its own
  /// envelope and ground to frame, so the model would only hide them.
  ///
  /// The model's glTF origin is trusted as-is (no ground offset). Its
  /// annotations come from the bounds its file records, through
  /// [createModelAnnotations].
  static List<SceneElement> createDefaultBackgroundModel(
    SceneConfiguration config,
  ) {
    if (config.hasGCode || config.isOperational) return [];

    return [
      ModelElement(
        id: 'default_background_model',
        assetPath: 'assets/models/bonsai.glb',
        position: vm.Vector3.zero(),
        key: LineCategory.jobEnvelope,
        front: config.machineFront.axis,
      ),
    ];
  }

  /// The box, filename label, ground plane and dimensions of [model], in
  /// CNC coordinates, composed from its placed [bounds]
  /// (§spec:model-measurements), or none when its bounds are unreadable.
  ///
  /// The box outlines the bounds with a coplanar edge-tab filename label on
  /// the top face, matching the envelope label style used elsewhere.
  static List<SceneElement> createModelAnnotations(
    ModelElement model,
    BoundingBox? bounds,
    LabelTextResolver text,
  ) {
    if (bounds == null) return const [];

    return [
      ..._wrap(
        modelAnnotations(model, bounds, text),
        idPrefix: '${model.id}_annotation',
      ),
      ...modelMeasurements(bounds, id: model.id, front: model.front),
    ];
  }

  /// Creates the complete list of scene elements for [config], with the
  /// toolpath drawn in [style].
  static List<SceneElement> createAllElements(
    SceneConfiguration config,
    LabelTextResolver text, {
    required ToolpathStyle style,
    List<Destination> destinations = const [],
  }) {
    final gcodePath = config.gcodePath;
    final frames = gcodePath == null
        ? ToolpathFrameSegments.none
        : GCodeVisualizationService.frameSegments(gcodePath);

    return [
      ...createWorldAxes(config, text),
      ..._wrap([
        if (gcodePath != null)
          for (final signature in [
            FrameSignature.work,
            ...frames.signatures.keys,
          ])
            ...ToolpathSource.segmentsOf(
              gcodePath,
              style: style,
              violatingMotionIndices: config.violatingMotionIndices,
              signature: signature,
            ),
      ], idPrefix: 'gcode_segment'),
      ...createMachineFrameToolpath(config, frames, style: style),
      ...createSpanningToolpath(config, frames, style: style),
      ...createPointsOfInterest(config, text),
      ...createHomeReturnTravel(config, text, destinations: destinations),
      ...createJobEnvelope(config),
      ...createJobEnvelopeLabel(config, text),
      ...createWorkEnvelope(config),
      ...createMachineGround(config),
      ...createWorkEnvelopeLabel(config, text),
      ...createEffectiveEnvelope(config),
      ...createMachinePositionIndicator(config),
      ...createMachinePositionCallout(config, text),
      ...createRoutePaths(config, text, destinations: destinations),
      ...createDefaultBackgroundModel(config),
    ];
  }

  // Private helper methods

  /// Digits after the point in the job envelope label's overage.
  static const _overageDecimals = 1;

  /// How far [placed] leaves the envelope on each axis it leaves, or an
  /// empty string when it fits or is null.
  static String _overageText(ToolpathEnvelopeClassification? placed) {
    if (placed == null) return '';
    return [
      for (final (axis, overage) in [
        ('X', placed.xOverage),
        ('Y', placed.yOverage),
        ('Z', placed.zOverage),
      ])
        if (overage > 0)
          '$axis ${overage.toStringAsFixed(_overageDecimals)} mm out',
    ].join('  ');
  }

  /// Resolves the [LineCategory] for job envelope wireframe and label.
  ///
  /// Envelope status (violation/warning) takes priority over WCS state
  /// so the AABB visually matches the per-segment tinting. For a program
  /// that depends on its start, the status is the bounds test from the
  /// start ([placedFromStart]), which follows the machine as it moves.
  static LineCategory _jobEnvelopeCategory(SceneConfiguration config) {
    final status = placedFromStart(config)?.status ?? config.envelopeStatus;
    return switch (status) {
      EnvelopeStatus.violation => LineCategory.jobEnvelopeViolation,
      EnvelopeStatus.warning => LineCategory.jobEnvelopeWarning,
      _ =>
        config.hasWorkCoordinateOffset
            ? LineCategory.jobEnvelopeActive
            : LineCategory.jobEnvelope,
    };
  }

  /// Wraps each primitive as a [PrimitiveElement] with id
  /// `<idPrefix>_<index>`.
  static List<SceneElement> _wrap(
    Iterable<Primitive> primitives, {
    required String idPrefix,
  }) => [
    for (final (i, primitive) in primitives.indexed)
      PrimitiveElement(primitive, id: '${idPrefix}_$i'),
  ];
}
